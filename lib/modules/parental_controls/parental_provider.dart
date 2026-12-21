// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/utils/error_words.dart';

import 'parental_models.dart';
import 'parental_parse.dart';
import 'parental_plan.dart';
import 'parental_writer.dart';

const parentalQuery = ModuleQuery('parental', polls: false);

String storeKey(String? routerId) => routerId == null
    ? 'parental_controls_store_v1'
    : 'parental_controls_store_v1:$routerId';

class ParentalState {
  const ParentalState({
    this.people = const [],
    this.used = const {},
    this.pending = const {},
    this.activity = const [],
    this.loading = true,
    this.configs = const RouterConfigs(),
  });

  final List<KidProfile> people;
  final Map<String, int> used;
  final Set<String> pending;
  final List<ProfileEvent> activity;
  final bool loading;
  final RouterConfigs configs;

  int usedBy(KidProfile p) => used[p.id] ?? 0;

  KidProfile? byId(String id) => people.where((p) => p.id == id).firstOrNull;

  Set<String> get heldMacs => {
    for (final p in people)
      if (p.blockedNow(usedBy(p)))
        for (final m in p.macs) ?checkedMac(m),
  };
}

String? checkedMac(String m) {
  try {
    return checkedMacs([m]).single;
  } on FormatException {
    return null;
  }
}

Map<String, Object?> _raw(ModuleData? d, String config) => {
  for (final e in (d?.configs[config] ?? const <String, UciSection>{}).entries)
    e.key: e.value.raw,
};

String failText(String line, Object e) {
  if (e is CoreError && e.kind == CoreErrorKind.denied) {
    return "This router login can't change the firewall.";
  }
  return '$line: ${errorWords(e)}';
}

const busyText = 'Still saving the last change. Try again in a moment.';
const rolledBackText =
    'The router undid the change because the phone lost contact.';

class ParentalNotifier
    extends AutoDisposeFamilyNotifier<ParentalState, String?> {
  Set<String> _pending = {};
  List<ProfileEvent>? _activity;
  Map<String, Object?>? _extraParental;
  Map<String, int> _used = {};
  List<KidProfile>? _demo;
  bool _migrated = false;
  bool _askedExtra = false;
  ParentalWriter Function()? writerFor;
  Ubus Function()? busFor;

  bool get _reviewer => ref.read(reviewerProvider);

  @override
  ParentalState build(String? routerId) {
    final async = ref.watch(moduleProvider((routerId, parentalQuery)));
    final data = async.valueOrNull?.data;
    if (_activity == null) unawaited(_loadActivity());
    final hasParental = data?.configs.containsKey('parental') ?? false;
    if (data != null && !hasParental && !_askedExtra && !_reviewer) {
      _askedExtra = true;
      unawaited(_readParentalDirect());
    }
    final configs = RouterConfigs(
      parental: hasParental ? _raw(data, 'parental') : (_extraParental ?? {}),
      firewall: _raw(data, 'firewall'),
      dhcp: _raw(data, 'dhcp'),
    );
    final people = _demo ?? parseProfiles(configs.parental);
    if (data != null && !_reviewer) {
      unawaited(_readUsed(people));
      if (!_migrated) {
        _migrated = true;
        unawaited(_migrate(people, configs));
      }
    }
    return ParentalState(
      people: people,
      used: _used,
      pending: _pending,
      activity: _activity ?? const [],
      loading: data == null && !async.hasError,
      configs: configs,
    );
  }

  Ubus? get _bus {
    final inject = busFor;
    if (inject != null) return inject();
    final s = ref.read(activeSessionProvider);
    return s == null ? null : SessionUbus(s);
  }

  Future<void> _readParentalDirect() async {
    try {
      final reply = await _bus?.call('uci', 'get', {'config': 'parental'});
      _extraParental = readMap(reply?['values']) ?? {};
      ref.invalidateSelf();
    } catch (_) {}
  }

  Future<void> _readUsed(List<KidProfile> people) async {
    final bus = _bus;
    if (bus == null) return;
    final files = <String, String>{};
    Object? localtime;
    final limited = [
      for (final p in people)
        if (p.hasLimit) p,
    ];
    if (limited.isEmpty) return;
    Future<void> readUsage(String id) async {
      for (final dir in ['/tmp', '/etc']) {
        try {
          final reply = await bus.call('file', 'read', {
            'path': '$dir/parental_used_$id',
          });
          final data = reply['data'];
          if (data is String && usedEntry(data) != null) {
            files[id] = data;
            return;
          }
        } catch (_) {}
      }
    }

    await Future.wait([
      bus
          .call('system', 'info', const {})
          .then((r) => localtime = r['localtime'], onError: (Object _) {}),
      for (final p in limited) readUsage(p.id),
    ]);
    final next = usedToday(files, routerDay(localtime));
    if (!_sameMap(next, _used)) {
      _used = next;
      state = _with(used: next);
    }
  }

  static bool _sameMap(Map<String, int> a, Map<String, int> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  ParentalState _with({
    Map<String, int>? used,
    List<ProfileEvent>? activity,
    List<KidProfile>? people,
  }) => ParentalState(
    people: people ?? state.people,
    used: used ?? state.used,
    pending: _pending,
    activity: activity ?? state.activity,
    loading: state.loading,
    configs: state.configs,
  );

  Future<String?> _readStore() async {
    if (_reviewer) return null;
    try {
      final store = ref.read(keyValueStoreProvider);
      return await store.read(storeKey(arg)) ??
          await store.read(storeKey(null));
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadActivity() async {
    _activity = const [];
    final log = readActivity(await _readStore());
    _activity = log;
    state = _with(activity: log);
  }

  Future<void> _migrate(List<KidProfile> live, RouterConfigs configs) async {
    if (live.isNotEmpty) return;
    final raw = await _readStore();
    final old = oldLocalProfiles(raw);
    if (old.isEmpty) return;
    final w = _writer();
    for (final p in old) {
      try {
        await w.save(p, configs);
      } catch (_) {}
    }
    await _saveActivity();
    await refresh();
  }

  Future<bool> _saveActivity() async {
    if (_reviewer) return true;
    try {
      await ref
          .read(keyValueStoreProvider)
          .write(storeKey(arg), writeActivity(_activity ?? const []));
      return true;
    } catch (_) {
      return false;
    }
  }

  ParentalWriter _writer() =>
      writerFor?.call() ??
      ParentalWriter(
        ref.read(activeSessionProvider),
        ref.read(writeQueueProvider),
        _reviewer,
        ref.read(sourceProvider),
      );

  Future<void> refresh() async {
    _askedExtra = false;
    try {
      await ref.read(moduleProvider((arg, parentalQuery)).notifier).refresh();
    } catch (_) {}
  }

  void _log(KidProfile p, ProfileEventKind t, {String? note}) {
    _activity = [
      ProfileEvent(
        ownerId: p.id,
        ownerName: p.name,
        kind: t,
        at: DateTime.now().toUtc(),
        note: note,
      ),
      ...?_activity,
    ].take(100).toList();
  }

  Future<String?> _write(
    KidProfile p,
    String line,
    Future<ApplyResult> Function(ParentalWriter w) job,
    void Function() onDone,
  ) async {
    if (_pending.contains(p.id)) return busyText;
    _pending = {..._pending, p.id};
    state = _with();
    try {
      final result = await job(_writer());
      if (result == ApplyResult.rolledBack || result == ApplyResult.undone) {
        return rolledBackText;
      }
      onDone();
      await _saveActivity();
      return null;
    } catch (e) {
      return failText(line, e);
    } finally {
      _pending = {..._pending}..remove(p.id);
      if (_reviewer) {
        state = _with(people: _demo, activity: _activity);
      } else {
        state = _with(activity: _activity);
        await refresh();
      }
    }
  }

  void _demoPut(KidProfile p, {bool drop = false}) {
    if (!_reviewer) return;
    final list = [...(_demo ?? state.people)]..removeWhere((x) => x.id == p.id);
    _demo = drop ? list : [...list, p];
  }

  Future<String?> add(KidProfile p) => _write(
    p,
    "Couldn't add ${p.name}",
    (w) => w.save(p, state.configs, filterChanged: p.hasContentFilter),
    () {
      _demoPut(p);
      _log(p, ProfileEventKind.profileCreated);
    },
  );

  Future<String?> update(KidProfile p, KidProfile old) {
    final filter =
        p.contentFilter != old.contentFilter ||
        p.ownDns.join() != old.ownDns.join();
    return _write(
      p,
      "Couldn't save ${p.name}",
      (w) => w.save(p, state.configs, filterChanged: filter),
      () {
        _demoPut(p);
        _log(p, ProfileEventKind.profileUpdated);
        if (filter) _log(p, ProfileEventKind.contentFilterApplied);
      },
    );
  }

  Future<String?> remove(KidProfile p) => _write(
    p,
    "Couldn't remove ${p.name}",
    (w) => w.remove(p.id, state.configs),
    () {
      _demoPut(p, drop: true);
      _log(p, ProfileEventKind.profileDeleted);
    },
  );

  Future<String?> pause(KidProfile p, PauseDuration d) {
    final until = pauseEnd(d, DateTime.now().toUtc())?.toUtc();
    final next = p.copyWith(
      paused: true,
      pausedUntil: until,
      clearExpiry: until == null,
    );
    return _write(
      next,
      "Couldn't pause ${p.name}",
      (w) => w.save(next, state.configs),
      () {
        _demoPut(next);
        _log(next, ProfileEventKind.paused);
      },
    );
  }

  Future<String?> resume(KidProfile p) {
    final next = p.copyWith(paused: false, clearExpiry: true);
    return _write(
      next,
      "Couldn't turn ${p.name}'s internet back on",
      (w) => w.save(next, state.configs),
      () {
        _demoPut(next);
        _log(next, ProfileEventKind.resumed);
      },
    );
  }

  Future<String?> setEnabled(KidProfile p, bool on) {
    if (state.byId(p.id) == null) {
      return Future.value('${p.name} is gone. Pull down to refresh.');
    }
    final next = p.copyWith(active: on);
    return _write(
      next,
      "Couldn't turn ${p.name}'s rules on or off",
      (w) => w.save(next, state.configs),
      () {
        _demoPut(next);
        _log(next, ProfileEventKind.profileUpdated);
      },
    );
  }

  Future<String?> clearActivity() async {
    final before = _activity;
    _activity = const [];
    if (await _saveActivity()) {
      state = _with(activity: const []);
      return null;
    }
    _activity = before;
    return "Couldn't clear the activity.";
  }
}

final parentalProvider = NotifierProvider.autoDispose
    .family<ParentalNotifier, ParentalState, String?>(ParentalNotifier.new);

final parentalHeldProvider = Provider.autoDispose.family<Set<String>, String?>(
  (ref, id) => ref.watch(parentalProvider(id)).heldMacs,
);

const heldText = 'Paused by Parental Controls. Change it there.';

bool parentalHolds(WidgetRef ref, String? mac) {
  final m = mac == null ? null : checkedMac(mac);
  return m != null &&
      ref
          .read(parentalHeldProvider(ref.read(activeRouterIdProvider)))
          .contains(m);
}
