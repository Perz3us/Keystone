// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/modules/package_install.dart';
import 'package:keystone/utils/error_words.dart';

import 'services_models.dart';
import 'services_parse.dart';
import 'services_writer.dart';

const servicesQuery = ModuleQuery('services', polls: false);

const notTaken = "The router didn't take that. Nothing was changed.";
const notDone = "The router didn't do that.";

class ServicesState {
  const ServicesState({
    this.services = const [],
    this.cron = const [],
    this.ddns = const DdnsState(),
    this.pending = const {},
    this.cronBusy = false,
    this.ddnsBusy = false,
    this.loading = false,
    this.error,
    this.synced = const {},
  });

  final Map<String, NameSync> synced;
  final List<RouterService> services;
  final List<CronLine> cron;
  final DdnsState ddns;
  final Set<String> pending;
  final bool cronBusy;
  final bool ddnsBusy;
  final bool loading;
  final String? error;

  List<CronLine> get tasks => [
    for (final l in cron)
      if (l.isTask) l,
  ];
}

typedef NameSync = ({String? ip, int? at});

String agoWords(int seconds) {
  if (seconds < 60) return 'just now';
  if (seconds < 3600) return '${seconds ~/ 60} min ago';
  if (seconds < 86400) return '${seconds ~/ 3600} h ago';
  return '${seconds ~/ 86400} d ago';
}

String nameLine(DdnsName n, NameSync? sync, int now) => [
  n.service.isEmpty ? n.name : n.service,
  !n.enabled
      ? 'Off'
      : sync?.ip != null
      ? 'Synced (${sync!.ip})'
      : 'On',
  if (n.enabled && sync?.at != null) 'updated ${agoWords(now - sync!.at!)}',
].join(' · ');

class ServicesNotifier
    extends AutoDisposeFamilyNotifier<ServicesState, String?> {
  Set<String> _pending = {};
  bool _cronBusy = false;
  bool _ddnsBusy = false;
  List<CronLine>? _demoCron;
  DdnsState? _demoDdns;
  Map<String, RouterService>? _demoServices;
  ServicesWriter Function()? writerFor;
  Ubus Function()? busFor;
  Map<String, NameSync> _synced = const {};
  String? _cronBase;
  String _syncedFor = '';
  Duration settle = const Duration(seconds: 3);

  bool get _reviewer => ref.read(reviewerProvider);

  @override
  ServicesState build(String? routerId) {
    final async = ref.watch(moduleProvider((routerId, servicesQuery)));
    final data = async.valueOrNull?.data;
    _cronBase = readString(data?.status['cron']);
    final listed = parseServices(data);
    final ddns0 = _demoDdns ?? parseDdns(data, listed);
    if (_reviewer) {
      _synced = {
        'myddns_ipv4': (
          ip: '192.0.2.45',
          at: DateTime.now().millisecondsSinceEpoch ~/ 1000 - 600,
        ),
      };
    } else if (data != null) {
      final want = [
        for (final n in ddns0.names)
          if (n.enabled) n.name,
      ];
      final key = want.join(',');
      if (key != _syncedFor) {
        _syncedFor = key;
        unawaited(_readSync(want));
      }
    }
    final services = _demoServices == null
        ? listed
        : [for (final s in listed) _demoServices![s.name] ?? s];
    return ServicesState(
      services: services,
      cron: _demoCron ?? parseCron(data),
      ddns: ddns0,
      pending: _pending,
      cronBusy: _cronBusy,
      ddnsBusy: _ddnsBusy,
      loading: data == null && async.isLoading,
      error: data == null && async.hasError ? errorWords(async.error) : null,
      synced: _synced,
    );
  }

  Ubus? get _bus {
    final inject = busFor;
    if (inject != null) return inject();
    final s = ref.read(activeSessionProvider);
    return s == null ? null : SessionUbus(s);
  }

  Future<void> _readSync(List<String> names) async {
    final bus = _bus;
    if (bus == null || names.isEmpty) return;
    Future<String?> read(String path) => bus
        .call('file', 'read', {'path': path})
        .then(
          (r) => readString(r['data'])?.trim(),
          onError: (Object _) => null,
        );
    final link = ref.keepAlive();
    final out = <String, NameSync>{};
    await Future.wait([
      for (final n in names)
        Future.wait([
          read('/var/run/ddns/$n.ip'),
          read('/var/run/ddns/$n.update'),
        ]).then((v) {
          final ip = (v[0] ?? '').isEmpty ? null : v[0];
          final at = int.tryParse(v[1] ?? '');
          if (ip != null || at != null) out[n] = (ip: ip, at: at);
        }),
    ]);
    _synced = out;
    _push();
    link.close();
  }

  ServicesWriter _writer() => writerFor?.call() ?? _of();

  ServicesWriter _of() => ServicesWriter(
    ref.read(activeSessionProvider),
    ref.read(writeQueueProvider),
    _reviewer,
  );

  void _push() => state = ServicesState(
    services: _demoServices == null
        ? state.services
        : [for (final s in state.services) _demoServices![s.name] ?? s],
    cron: _demoCron ?? state.cron,
    ddns: _demoDdns ?? state.ddns,
    pending: _pending,
    cronBusy: _cronBusy,
    ddnsBusy: _ddnsBusy,
    loading: state.loading,
    error: state.error,
    synced: _synced,
  );

  Future<void> refresh() async {
    try {
      await ref.read(moduleProvider((arg, servicesQuery)).notifier).refresh();
    } catch (_) {}
  }

  Future<bool> act(RouterService s, String action) async {
    if (_pending.contains(s.name)) return false;
    final link = ref.keepAlive();
    _pending = {..._pending, s.name};
    _push();
    var good = true;
    try {
      await _writer().service(
        s.name,
        action,
        state.services.map((x) => x.name),
      );
      if (_reviewer) {
        _demoServices = {
          ...?_demoServices,
          s.name: RouterService(
            name: s.name,
            enabled: switch (action) {
              'enable' => true,
              'disable' => false,
              _ => s.enabled,
            },
            running: switch (action) {
              'start' || 'restart' || 'reload' => true,
              'stop' => false,
              _ => s.running,
            },
          ),
        };
      }
    } catch (_) {
      good = false;
    }
    if (good && !_reviewer) {
      await Future<void>.delayed(settle);
      await refresh();
    }
    _pending = {..._pending}..remove(s.name);
    _push();
    link.close();
    return good;
  }

  Future<bool> saveCron(List<CronLine> lines) async {
    if (_cronBusy) return false;
    final link = ref.keepAlive();
    _cronBusy = true;
    _push();
    var good = true;
    try {
      await _writer().saveCron(lines, base: _cronBase);
      if (_reviewer) _demoCron = lines;
    } catch (_) {
      good = false;
    }
    if (!_reviewer) await refresh();
    _cronBusy = false;
    _push();
    link.close();
    return good;
  }

  Future<String?> _ddns(
    Future<void> Function(ServicesWriter w) job, {
    DdnsState Function(DdnsState d)? demo,
    String Function(Object e)? words,
  }) async {
    if (_ddnsBusy) return notTaken;
    final link = ref.keepAlive();
    _ddnsBusy = true;
    _push();
    String? fail;
    try {
      await job(_writer());
      if (_reviewer && demo != null) _demoDdns = demo(state.ddns);
    } catch (e) {
      fail = words?.call(e) ?? notTaken;
    }
    if (!_reviewer) await refresh();
    _ddnsBusy = false;
    _push();
    link.close();
    return fail;
  }

  Future<String?> switchDdns(bool on) => _ddns(
    (w) => w.switchDdns(on, hasGlobal: state.ddns.hasGlobal),
    demo: (d) =>
        DdnsState(installed: true, on: on, hasGlobal: true, names: d.names),
  );

  Future<String?> removeName(DdnsName n) => _ddns(
    (w) => w.removeName(n.name),
    demo: (d) => DdnsState(
      installed: true,
      on: d.on,
      hasGlobal: d.hasGlobal,
      names: [
        for (final x in d.names)
          if (x.name != n.name) x,
      ],
    ),
  );

  Future<bool> saveName(DdnsName n, {required bool keepPassword}) async {
    final exists = state.ddns.names.any((x) => x.name == n.name);
    final fail = await _ddns(
      (w) => w.saveName(n, exists: exists, keepPassword: keepPassword),
      demo: (d) => DdnsState(
        installed: true,
        on: d.on,
        hasGlobal: d.hasGlobal,
        names: [
          for (final x in d.names)
            if (x.name != n.name) x,
          n,
        ],
      ),
    );
    return fail == null;
  }

  Future<String?> install() async {
    final caps = await ref
        .read(capsProvider.future)
        .then(
          (c) => c.info.data?.pkg ?? PkgEngine.opkg,
          onError: (Object _) => PkgEngine.opkg,
        );
    return _ddns(
      (w) => w.install(caps),
      demo: (_) => const DdnsState(installed: true, hasGlobal: true),
      words: (e) => e is InstallFailed ? e.words : "It didn't install.",
    );
  }

  Future<bool> exists(String path) => _writer().exists(path);

  Future<String?> password(String name) async {
    try {
      return await _writer().readPassword(name);
    } catch (_) {
      return null;
    }
  }

  Future<DdnsTest> test(DdnsName n) async {
    if (_reviewer) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final host = n.lookupHost.isNotEmpty ? n.lookupHost : n.domain;
      if (host.isEmpty) {
        return const DdnsTest(
          good: false,
          words: 'Enter the web address first.',
        );
      }
      return DdnsTest(
        good: true,
        words:
            'The name is found. The service will update it when your address changes.',
        output: 'Name:\t$host\nAddress: 192.0.2.45',
      );
    }
    return testName(ref.read(sourceProvider), n);
  }
}

final servicesProvider = NotifierProvider.autoDispose
    .family<ServicesNotifier, ServicesState, String?>(ServicesNotifier.new);
