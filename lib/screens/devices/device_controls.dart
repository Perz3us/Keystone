// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/source/agent_source.dart';
import 'package:keystone/core/source/picker.dart';
import 'package:keystone/core/source/rpcd/rpcd_source.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/screens/devices/rate_cap.dart';
import 'package:keystone/screens/devices/device_access.dart';
import 'package:keystone/screens/devices/device_writer.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/utils/self_device_guard.dart';

const _reviewerDelay = Duration(milliseconds: 300);
const _schedulePrefix = 'keystone_policy_schedule_';
const _oldSchedulePrefix = 'yala_policy_schedule_';

String _mac(String mac) => canonicalMac(mac);

String limitsKey(String? routerId) =>
    'router_${routerId ?? 'default'}_speed_limits';

class DeviceControls {
  const DeviceControls({
    this.limits = const {},
    this.paused = const {},
    this.banned = const {},
    this.until = const {},
    this.policies = const {},
  });

  final Map<String, RateCap> limits;
  final Set<String> paused;
  final Set<String> banned;
  final Map<String, DateTime> until;
  final Map<String, DeviceAccess> policies;

  RateCap? limitOf(String mac) => limits[_mac(mac)];

  Iterable<RateCap> get active => limits.values.where((l) => l.throttles);

  bool isPaused(String mac) => paused.contains(_mac(mac));

  bool isBanned(String mac) => banned.contains(_mac(mac));

  DeviceAccess policyFor(String mac, {bool listedPaused = false}) {
    final m = _mac(mac);
    final end = until[m];
    if (end != null && DateTime.now().isAfter(end)) {
      return DeviceAccess.open(m);
    }
    final known = policies[m];
    if (known != null && known.level != CutLevel.none) {
      return known.endingAt(end);
    }
    if (paused.contains(m) || (known == null && listedPaused)) {
      return DeviceAccess.denied(m, endsAt: end);
    }
    return DeviceAccess.open(m);
  }

  DeviceControls copyWith({
    Map<String, RateCap>? limits,
    Set<String>? paused,
    Set<String>? banned,
    Map<String, DateTime>? until,
    Map<String, DeviceAccess>? policies,
  }) => DeviceControls(
    limits: limits ?? this.limits,
    paused: paused ?? this.paused,
    banned: banned ?? this.banned,
    until: until ?? this.until,
    policies: policies ?? this.policies,
  );
}

final Expando<SafeApply> _safes = Expando<SafeApply>();
final Expando<Future<bool>> _times = Expando<Future<bool>>();

class DeviceControlsNotifier extends FamilyNotifier<DeviceControls, String?> {
  @override
  DeviceControls build(String? routerId) {
    unawaited(_load());
    return const DeviceControls();
  }

  bool get _reviewer => ref.read(reviewerProvider);

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = _savedCaps(prefs);
      await _migrateSchedules(prefs);
      final ends = await _savedEnds(prefs);
      state = state.copyWith(
        limits: {...saved, ...state.limits},
        until: {...ends, ...state.until},
      );
    } catch (_) {}
  }

  Map<String, RateCap> _savedCaps(SharedPreferences prefs) {
    final raw = prefs.getString(limitsKey(arg));
    if (raw == null || raw.isEmpty) return {};
    final out = <String, RateCap>{};
    for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries) {
      final v = e.value;
      if (v is Map<String, dynamic>) out[_mac(e.key)] = RateCap.fromJson(v);
    }
    return out;
  }

  Future<void> _migrateSchedules(SharedPreferences prefs) async {
    for (final key in prefs.getKeys().toList()) {
      if (!key.startsWith(_oldSchedulePrefix)) continue;
      final value = prefs.getString(key);
      final renamed =
          _schedulePrefix + key.substring(_oldSchedulePrefix.length);
      if (value != null && !prefs.containsKey(renamed)) {
        await prefs.setString(renamed, value);
      }
      await prefs.remove(key);
    }
  }

  Future<Map<String, DateTime>> _savedEnds(SharedPreferences prefs) async {
    final out = <String, DateTime>{};
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith(_schedulePrefix),
    )) {
      try {
        final json = jsonDecode(prefs.getString(key) ?? '');
        final end = DateTime.tryParse('${json['scheduleExpiry']}');
        if (end != null) out[_mac('${json['targetMac']}')] = end;
      } catch (_) {
        await prefs.remove(key);
      }
    }
    return out;
  }

  DeviceWriter? _writer() {
    final session = ref.read(activeSessionProvider);
    if (session == null) return null;
    final bus = SessionUbus(session);
    return DeviceWriter(
      bus,
      () => _safes[session] ??= SafeApply.forSession(session),
      canTime: () => _times[session] ??= firewallCanTime(bus),
    );
  }

  Future<bool> _run(Future<bool> Function(DeviceWriter w) job) async {
    if (_reviewer) {
      await Future<void>.delayed(_reviewerDelay);
      return true;
    }
    final writer = _writer();
    if (writer == null) return false;
    try {
      return await ref.read(writeQueueProvider).run(() => job(writer));
    } catch (_) {
      return false;
    }
  }

  Future<DeviceAccess> loadPolicy(String mac) async {
    final m = _mac(mac);
    if (_reviewer) return state.policyFor(m);
    final writer = _writer();
    if (writer == null) return state.policyFor(m);
    try {
      final rules = await ref.read(writeQueueProvider).run(writer.pruned);
      final found = policyOf(m, rules);
      final paused = {...state.paused};
      found.blocked ? paused.add(m) : paused.remove(m);
      state = state.copyWith(
        paused: paused,
        policies: {...state.policies, m: found},
      );
    } catch (_) {}
    return state.policyFor(m);
  }

  Future<bool> pause(String mac, {required bool pause}) =>
      setPolicy(pause ? DeviceAccess.denied(mac) : DeviceAccess.open(mac));

  Future<bool> setPolicy(DeviceAccess policy) async {
    final m = _mac(policy.mac);
    final p = policy.forDevice(m);
    if (p.blocked && await isThisPhone(mac: m)) {
      return false;
    }
    final ok = await _run((w) => w.setPolicy(p, ipv6: false));
    if (!ok) return false;
    final end = p.blocked ? p.endsAt : null;
    await _saveSchedule(p, end);
    final paused = {...state.paused};
    p.blocked ? paused.add(m) : paused.remove(m);
    state = state.copyWith(
      paused: paused,
      until: {...state.until}..remove(m),
      policies: {...state.policies, m: p.endingAt(null)},
    );
    if (end != null) state = state.copyWith(until: {...state.until, m: end});
    return true;
  }

  Future<void> _saveSchedule(DeviceAccess p, DateTime? end) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_schedulePrefix${p.mac}';
      if (end == null) {
        await prefs.remove(key);
        return;
      }
      await prefs.setString(
        key,
        jsonEncode({
          'targetMac': p.mac,
          'scheduleExpiry': end.toIso8601String(),
          'createdAt': DateTime.now().toIso8601String(),
          'policy': p.toJson(),
        }),
      );
    } catch (_) {}
  }

  Future<bool> ban(String mac, {String? iface, int seconds = 300}) async {
    final m = _mac(mac);
    if (await isThisPhone(mac: m)) return false;
    final ok = await _run((w) => w.ban(m, iface: iface, seconds: seconds));
    if (ok && seconds > 0) {
      state = state.copyWith(banned: {...state.banned, m});
    }
    return ok;
  }

  Future<bool> unban(String mac) async {
    final m = _mac(mac);
    final ok = await _run((w) => w.unban(m));
    if (ok) {
      state = state.copyWith(
        banned: {...state.banned}..remove(m),
        paused: {...state.paused}..remove(m),
      );
    }
    return ok;
  }

  Future<bool> setLimit(RateCap limit) async {
    final m = _mac(limit.mac);
    final next = {...state.limits};
    limit.throttles
        ? next[m] = RateCap.fromJson({...limit.toJson(), 'targetMac': m})
        : next.remove(m);
    return _saveLimits(next);
  }

  Future<bool> clearLimit(String mac) async {
    final m = _mac(mac);
    if (!state.limits.containsKey(m)) return true;
    return _saveLimits({...state.limits}..remove(m));
  }

  Future<bool> _saveLimits(Map<String, RateCap> next) async {
    if (!await _run((w) => w.setLimits(next.values.toList()))) return false;
    state = state.copyWith(limits: next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        limitsKey(arg),
        jsonEncode({for (final e in next.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {}
    return true;
  }

  Future<bool> refreshLease(String mac) => _run((w) => w.refreshLease(mac));
}

final deviceControlsProvider =
    NotifierProvider.family<DeviceControlsNotifier, DeviceControls, String?>(
      DeviceControlsNotifier.new,
    );

String? apOf(Device d) => readString(d.raw['ap']);

Device _marked(Device d, String ap) =>
    Device.fromJson(<String, Object?>{...d.raw, 'ap': ap});

String _apName(RouterTarget r) {
  for (final v in [r.name, r.hostname]) {
    if (v != null && v.trim().isNotEmpty) return v.trim();
  }
  return r.host;
}

({Map<String, String> ap, List<Device> extra}) mergeAps(
  List<Device> main,
  List<Device> fromAps,
) {
  final byMac = {for (final d in main) _mac(d.mac ?? ''): d};
  final ap = <String, String>{};
  final extra = <String, Device>{};
  for (final c in fromAps) {
    final m = _mac(c.mac ?? '');
    final name = apOf(c);
    if (m.isEmpty || name == null) continue;
    final e = byMac[m];
    if (e == null) {
      extra.putIfAbsent(m, () => c);
      continue;
    }
    final mainOnline = e.online == true && !ap.containsKey(m);
    if (c.online == true && e.conn != ConnKind.wifi) {
      ap[m] = name;
    } else if (!mainOnline) {
      ap[m] = name;
    }
  }
  return (ap: ap, extra: extra.values.toList());
}

final _apSessionsProvider = Provider<Map<String, Session>>((ref) {
  ref.watch(activeRouterIdProvider);
  final open = <String, Session>{};
  ref.onDispose(() {
    for (final s in open.values) {
      s.close();
    }
  });
  return open;
});

final apDevicesProvider = FutureProvider.autoDispose
    .family<List<Device>, String?>((ref, routerId) async {
      if (ref.watch(reviewerProvider)) {
        return const [];
      }
      final routers = ref.watch(routersProvider).valueOrNull?.routers ?? [];
      final others = [
        for (final r in routers)
          if (r.id != routerId) r,
      ];
      if (others.isEmpty) return const [];
      final store = ref.read(routerStoreProvider);
      final open = ref.read(_apSessionsProvider);
      final lists = await Future.wait(
        others.map((r) async {
          try {
            var s = open[r.id];
            if (s == null) {
              final guard = TlsGuard(store.pins);
              s = Session(
                target: r,
                login: Login(guard: guard),
                guard: guard,
              );
              await s.signIn();
              open[r.id] = s;
            }
            final session = s;
            final source = SourcePicker(
              AgentSource(session),
              () => RpcdSource(SessionUbus(session)),
            );
            final reply = await source.devices();
            final name = _apName(r);
            return [
              for (final d in reply.data?.devices ?? const <Device>[])
                if ((d.mac ?? '').isNotEmpty) _marked(d, name),
            ];
          } on CoreError {
            open.remove(r.id)?.close();
            return const <Device>[];
          } catch (_) {
            return const <Device>[];
          }
        }),
      );
      return [for (final l in lists) ...l];
    });
