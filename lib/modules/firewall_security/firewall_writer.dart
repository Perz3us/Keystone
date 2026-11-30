// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/access.dart';
import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart' show applyText;
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/utils/error_words.dart';
import 'package:keystone/utils/self_device_guard.dart';

const _query = ModuleQuery('firewall', polls: false);

AutoDisposeFamilyAsyncNotifierProvider<
  ModuleNotifier,
  Reply<ModuleData>,
  PollArg<ModuleQuery>
>
firewallProvider(String? routerId) => moduleProvider((routerId, _query));

const _reviewerDelay = Duration(milliseconds: 300);

const Set<int> _basePorts = <int>{22, 80, 443};

final Expando<Future<Set<int>>> _discovered = Expando<Future<Set<int>>>();

List<String> _texts(Object? v) => v is String ? <String>[v] : readStrings(v);

final Expando<SafeApply> _sessionSafes = Expando<SafeApply>();

class FirewallWriter {
  FirewallWriter(
    this.session,
    this.queue,
    this.reviewer,
    this.routerId,
    this.host, {
    Ubus? ubus,
    SafeApply Function()? safe,
  }) : _ubus = ubus,
       _safe = safe;

  factory FirewallWriter.of(WidgetRef ref) {
    final id = ref.read(activeRouterIdProvider);
    var host = '';
    for (final r in ref.read(routersProvider).valueOrNull?.routers ?? []) {
      if (r.id == id) host = r.host;
    }
    return FirewallWriter(
      ref.read(activeSessionProvider),
      ref.read(writeQueueProvider),
      ref.read(reviewerProvider),
      id,
      host,
    );
  }

  final Session? session;
  final WriteQueue queue;
  final bool reviewer;
  final String? routerId;
  final String host;
  final Ubus? _ubus;
  final SafeApply Function()? _safe;

  String get routerHost {
    final h = host.trim();
    if (h.startsWith('[')) {
      final end = h.indexOf(']');
      return end < 0 ? h : h.substring(1, end);
    }
    final colon = h.indexOf(':');
    return colon >= 0 && colon == h.lastIndexOf(':')
        ? h.substring(0, colon)
        : h;
  }

  Ubus get _bus {
    final bus = _ubus;
    if (bus != null) return bus;
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return SessionUbus(s);
  }

  SafeApply _newSafe() {
    final make = _safe;
    if (make != null) return make();
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return _sessionSafes[s] ??= SafeApply.forSession(s);
  }

  static int? _portIn(String listen) {
    final text = listen.trim();
    final String tail;
    if (text.contains(']')) {
      tail = text.substring(text.indexOf(']') + 1).replaceFirst(':', '');
    } else if (':'.allMatches(text).length > 1) {
      return null;
    } else {
      tail = text.substring(text.indexOf(':') + 1);
    }
    return int.tryParse(tail);
  }

  Future<Set<int>> managementPorts() {
    if (reviewer) return Future<Set<int>>.value(_basePorts);
    final key = session ?? _ubus;
    if (key == null) return Future<Set<int>>.value(_basePorts);
    return _discovered[key] ??= _discover();
  }

  Future<Set<int>> _discover() async {
    final ports = <int>{..._basePorts};
    final colon = host.lastIndexOf(':');
    if (colon > 0 && !host.endsWith(']') && ':'.allMatches(host).length == 1) {
      final own = int.tryParse(host.substring(colon + 1));
      if (own != null) ports.add(own);
    }
    final uci = Uci(_bus);
    Future<List<Map<String, Object?>>> sections(String config) async {
      try {
        final values = readMap((await uci.get(config))['values']);
        return <Map<String, Object?>>[
          for (final v in values?.values ?? const <Object?>[]) ?readMap(v),
        ];
      } on CoreError {
        return <Map<String, Object?>>[];
      }
    }

    for (final s in await sections('uhttpd')) {
      for (final key in const ['listen_http', 'listen_https']) {
        for (final entry in _texts(s[key])) {
          final port = _portIn(entry);
          if (port != null) ports.add(port);
        }
      }
    }
    for (final s in await sections('dropbear')) {
      for (final key in const ['Port', 'port']) {
        for (final entry in _texts(s[key])) {
          final port = int.tryParse(entry.trim());
          if (port != null) ports.add(port);
        }
      }
    }
    final id = routerId;
    if (id != null) rememberAdminPorts(id, ports);
    return ports;
  }

  Future<ApplyResult> _commit(Future<void> Function(Uci uci) stage) async {
    if (reviewer) {
      await Future<void>.delayed(_reviewerDelay);
      return ApplyResult.done;
    }
    final bus = _bus;
    return queue.run(() async {
      final uci = Uci(bus);
      try {
        await stage(uci);
      } catch (_) {
        await uci.revert('firewall').then((_) {}, onError: (Object _) {});
        rethrow;
      }
      final result = await _newSafe().run(
        const ['firewall'],
        mode: ApplyMode.rollback,
        confirm: ConfirmStyle.auto,
      );
      if (result == ApplyResult.done || result == ApplyResult.unprotected) {
        await bus
            .call('rc', 'init', const {'name': 'firewall', 'action': 'reload'})
            .then((_) {}, onError: (Object _) {});
      }
      return result;
    });
  }

  Future<void> _drop(Uci uci, String section, List<String> options) async {
    if (options.isEmpty) return;
    try {
      await uci.delete('firewall', section, options: options);
    } on CoreError catch (e) {
      if (e.kind != CoreErrorKind.notFound && e.kind != CoreErrorKind.ubus) {
        rethrow;
      }
    }
  }

  Future<ApplyResult> addForward(Map<String, Object?> values) =>
      _commit((uci) => uci.add('firewall', 'redirect', values: values));

  Future<ApplyResult> addRule(Map<String, Object?> values) =>
      _commit((uci) => uci.add('firewall', 'rule', values: values));

  Future<ApplyResult> saveForward(
    String section,
    Map<String, Object?> values,
    List<String> dropped,
  ) => _save(section, values, dropped);

  Future<ApplyResult> saveRule(
    String section,
    Map<String, Object?> values,
    List<String> dropped,
  ) => _save(section, values, dropped);

  Future<ApplyResult> _save(
    String section,
    Map<String, Object?> values,
    List<String> dropped,
  ) => _commit((uci) async {
    await uci.set('firewall', section, values);
    await _drop(uci, section, dropped);
  });

  Future<ApplyResult> removeSection(String section) =>
      _commit((uci) => uci.delete('firewall', section));

  Future<ApplyResult> setRuleOn(String section, bool on) => _commit(
    (uci) => uci.set('firewall', section, {'enabled': on ? '1' : '0'}),
  );

  Future<ApplyResult> setOffload(
    String section,
    bool software,
    bool hardware,
  ) => _commit(
    (uci) => uci.set('firewall', section, {
      'flow_offloading': software ? '1' : '0',
      'flow_offloading_hw': software && hardware ? '1' : '0',
    }),
  );

  Future<ApplyResult> moveRule(
    String section,
    String sibling,
    List<String> expected,
  ) => _commit((uci) async {
    final values = readMap((await uci.get('firewall'))['values']);
    final all = uciSections(values);
    final names = <String>[for (final s in all) ?readString(s['.name'])];
    final fresh = <String>[
      for (final s in all)
        if (s['.type'] == 'rule') ?readString(s['.name']),
    ];
    final a = fresh.indexOf(section);
    final b = fresh.indexOf(sibling);
    if (!listEquals(fresh, expected) || a < 0 || b < 0 || (a - b).abs() != 1) {
      throw CoreError.notFound();
    }
    final order = <String>[
      for (final n in names)
        n == section
            ? sibling
            : n == sibling
            ? section
            : n,
    ];
    await uci.ubus.call('uci', 'order', {
      'config': 'firewall',
      'sections': order,
    });
  });
}

class DeviceChoice {
  const DeviceChoice(this.ip, this.label);

  final String ip;
  final String label;
}

List<DeviceChoice> deviceChoices(DevicesData? data) {
  String pick(Device d) {
    for (final v in [d.name, d.hostname, d.mac]) {
      if (v != null && v.trim().isNotEmpty) return v.trim();
    }
    return d.ipv4 ?? '';
  }

  return [
    for (final d in data?.devices ?? const <Device>[])
      if (d.ipv4 != null && d.ipv4!.trim().isNotEmpty)
        DeviceChoice(d.ipv4!.trim(), pick(d)),
  ];
}

AppLocalizations? firewallText(BuildContext context) =>
    Localizations.of<AppLocalizations>(context, AppLocalizations);

mixin FirewallFormState<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  String? banner;
  late final FirewallWriter writer = FirewallWriter.of(ref);

  bool get canEdit =>
      ref.read(accessProvider).valueOrNull?.canWriteFirewall ?? true;

  List<DeviceChoice> watchDevices() {
    final id = ref.read(activeRouterIdProvider);
    return deviceChoices(ref.watch(devicesProvider(id)).valueOrNull?.data);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final id = ref.read(activeRouterIdProvider);
      if (ref.read(devicesProvider(id)).valueOrNull?.data != null) return;
      try {
        await ref.read(devicesProvider(id).notifier).refresh();
      } catch (_) {}
    });
  }

  void refuse(String text) => setState(() => banner = text);

  Future<void> save(
    Future<ApplyResult> Function() work, {
    required String done,
    required String failed,
  }) async {
    setState(() {
      busy = true;
      banner = null;
    });
    ApplyResult? result;
    String? problem;
    try {
      result = await work();
    } on CoreError {
      problem = failed;
    } catch (e) {
      problem = errorWords(e);
    }
    try {
      await ref
          .read(firewallProvider(ref.read(activeRouterIdProvider)).notifier)
          .refresh();
    } catch (_) {}
    if (!mounted) return;
    if (result == ApplyResult.done || result == ApplyResult.unprotected) {
      ksSay(context, result == ApplyResult.done ? done : applyText(result!)!);
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      busy = false;
      banner = problem ?? applyText(result!) ?? failed;
    });
  }
}
