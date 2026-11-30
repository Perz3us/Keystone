// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart' show Origin;
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/package_install.dart';
import 'package:keystone/modules/firewall_security/firewall_writer.dart';
import 'package:keystone/modules/sqm/sqm_models.dart';
import 'package:keystone/modules/sqm/sqm_tc.dart';

const sqmScreenKey = 'sqm';

const sqmFailed = "The router didn't take that. Nothing was changed.";
const sqmNotRestarted =
    "Saved, but smoothing didn't restart. Try again in a moment.";
const sqmNoCake =
    'This router can\'t do the full smoothing. Pick "Lighter on the router" '
    'instead.';
const sqmNoAdding =
    "This router can't add software, so smoothing can't be set up here.";

const _sqmQuery = ModuleQuery('sqm', polls: false);
const _firewallQuery = ModuleQuery('firewall', polls: false);
const _tcEvery = Duration(seconds: 5);
const _reviewerDelay = Duration(milliseconds: 300);
const _initScript = '/etc/init.d/sqm';
const _tunnels = {'wireguard', 'openvpn', 'tailscale'};
const _demoReading = SqmReading('cake', 0, 14);

class SqmRestartFailed implements Exception {
  const SqmRestartFailed();
}

String? sqmPrimary(List<NetInterface> interfaces) {
  for (final net in interfaces) {
    final device = net.device ?? net.name;
    if (net.wan == true &&
        net.up == true &&
        (net.gateway ?? '').isNotEmpty &&
        !_tunnels.contains(net.proto) &&
        device != null) {
      return device;
    }
  }
  return null;
}

class SqmWriter {
  SqmWriter({
    required this.queue,
    this.ubus,
    this.safe,
    this.reviewer = false,
    this.wait = Future<void>.delayed,
  });

  factory SqmWriter.of(Ref ref) {
    final session = ref.read(activeSessionProvider);
    return SqmWriter(
      queue: ref.read(writeQueueProvider),
      ubus: session == null ? null : SessionUbus(session),
      safe: session == null ? null : () => SafeApply.forSession(session),
      reviewer: ref.read(reviewerProvider),
    );
  }

  final WriteQueue queue;
  final Ubus? ubus;
  final SafeApply Function()? safe;
  final bool reviewer;
  final Future<void> Function(Duration) wait;

  Ubus get _bus => ubus ?? (throw CoreError.sessionLost());

  Future<void> _init(Ubus bus, String action) async {
    try {
      await bus.call('rc', 'init', {'name': 'sqm', 'action': action});
    } on CoreError catch (e) {
      if (e.kind != CoreErrorKind.methodMissing &&
          e.kind != CoreErrorKind.notFound) {
        rethrow;
      }
      final reply = await bus.call('file', 'exec', {
        'command': _initScript,
        'params': [action],
      });
      if (readInt(reply['code']) != 0) throw CoreError.badReply();
    }
  }

  Future<ApplyResult> save(
    String name, {
    required bool create,
    required Map<String, Object?> values,
    required bool anyEnabled,
  }) async {
    if (reviewer) {
      await wait(_reviewerDelay);
      return ApplyResult.done;
    }
    final bus = _bus;
    final make = safe ?? (throw CoreError.sessionLost());
    return queue.run(() async {
      final uci = Uci(bus);
      try {
        if (create) await uci.add('sqm', 'queue', name: name);
        await uci.set('sqm', name, values);
      } catch (_) {
        await uci.revert('sqm').then((_) {}, onError: (Object _) {});
        rethrow;
      }
      final result = await make().run(const ['sqm']);
      if (result == ApplyResult.rolledBack) {
        await _init(bus, 'restart').then((_) {}, onError: (Object _) {});
      } else if (result != ApplyResult.undone) {
        try {
          for (final action
              in anyEnabled
                  ? const ['enable', 'restart']
                  : const ['stop', 'disable']) {
            await _init(bus, action);
          }
        } catch (_) {
          throw const SqmRestartFailed();
        }
      }
      return result;
    });
  }

  Future<void> install(PkgEngine engine) async {
    if (reviewer) {
      await wait(_reviewerDelay);
      return;
    }
    final bus = _bus;
    await queue.run(
      () => installPackages(
        bus,
        engine,
        'sqm-scripts',
        optional: 'kmod-sched-cake',
      ),
    );
  }
}

class SqmState {
  const SqmState({
    this.loading = true,
    this.failed = false,
    this.installed = false,
    this.pkg = PkgEngine.unknown,
    this.queues = const [],
    this.shown,
    this.interfaces = const [],
    this.primary,
    this.offloading = false,
    this.defaultsName,
    this.on = false,
    this.tc,
    this.busy = false,
    this.installing = false,
  });

  final bool loading;
  final bool failed;
  final bool installed;
  final PkgEngine pkg;
  final List<SqmQueue> queues;
  final SqmQueue? shown;
  final List<String> interfaces;
  final String? primary;
  final bool offloading;
  final String? defaultsName;
  final bool on;
  final SqmReading? tc;
  final bool busy;
  final bool installing;
}

final _networkRead = FutureProvider.autoDispose
    .family<List<NetInterface>, String?>((ref, id) async {
      final reply = await ref.watch(sourceProvider).network();
      return reply.data?.interfaces ?? const <NetInterface>[];
    });

final _scriptRead = FutureProvider.autoDispose.family<bool, String?>((
  ref,
  id,
) async {
  final session = ref.watch(activeSessionProvider);
  if (session == null) return true;
  try {
    await SessionUbus(session).call('file', 'stat', {'path': _initScript});
    return true;
  } on CoreError catch (e) {
    return e.kind != CoreErrorKind.notFound && e.kind != CoreErrorKind.ubus;
  }
});

class SqmNotifier extends AutoDisposeFamilyNotifier<SqmState, String?> {
  late final bool _reviewer;
  bool _gone = false;
  bool _painted = false;
  bool _busy = false;
  bool _installing = false;
  bool _reading = false;
  Timer? _timer;
  SqmReading? _tc;
  String? _tcDevice;
  List<SqmQueue>? _demo;

  ModuleNotifier get _sqmNotifier =>
      ref.read(moduleProvider((arg, _sqmQuery)).notifier);

  ModuleNotifier get _firewallNotifier =>
      ref.read(moduleProvider((arg, _firewallQuery)).notifier);

  @override
  SqmState build(String? routerId) {
    _reviewer = ref.read(reviewerProvider);
    ref.onDispose(() {
      _gone = true;
      _timer?.cancel();
    });
    void publish(Object? _, Object? _) => _publish();
    ref.listen(moduleProvider((routerId, _sqmQuery)), publish);
    ref.listen(moduleProvider((routerId, _firewallQuery)), publish);
    ref.listen(_networkRead(routerId), publish);
    ref.listen(_scriptRead(routerId), publish);
    ref.listen(capsProvider, publish);
    ref.listen(visibleProvider, (_, _) => _sync());
    ref.listen(foregroundProvider, (_, _) => _sync());
    return _compose();
  }

  bool get _live =>
      !_gone &&
      state.installed &&
      state.shown != null &&
      ref.read(foregroundProvider) &&
      ref.read(visibleProvider).contains(sqmScreenKey);

  void _publish() {
    if (_gone) return;
    state = _compose();
    _sync();
  }

  void _sync() {
    if (!_live) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer == null) _tick();
  }

  void _tick() {
    _timer = null;
    if (!_live) return;
    _timer = ref.read(pollTimerProvider)(_tcEvery, _tick);
    if (!_reading) unawaited(_poll());
  }

  Future<SqmReading?> _read(String device) async {
    if (_reviewer) return _demoReading;
    final session = ref.read(activeSessionProvider);
    return session == null ? null : readTc(SessionUbus(session), device);
  }

  Future<void> _poll() async {
    final device = state.shown?.device;
    if (device == null) return;
    _reading = true;
    try {
      final reading = await _read(device);
      if (_gone) return;
      _tc = reading;
      _tcDevice = device;
      state = _compose();
    } finally {
      _reading = false;
    }
  }

  SqmState _compose() {
    final sqm = ref.read(moduleProvider((arg, _sqmQuery)));
    final data = sqm.valueOrNull?.data;
    final error = sqm.error;
    final absent =
        error is CoreError && error.agentCode == AgentErrorCode.unsupported;
    final script = ref.read(_scriptRead(arg));
    final nets = ref.read(_networkRead(arg)).valueOrNull ?? const [];
    final pkg = ref.read(capsProvider).valueOrNull?.info.data?.pkg;
    final unsure =
        !_painted &&
        data != null &&
        !script.hasValue &&
        !script.hasError &&
        sqm.valueOrNull?.origin != Origin.cache;
    final loading = (!absent && data == null && !sqm.hasError) || unsure;
    if (!loading) _painted = true;
    final queues =
        _demo ??
        [
          for (final section
              in data?.configs['sqm']?.values ?? const <UciSection>[])
            ?SqmQueue.fromSection(section),
        ];
    final primary = sqmPrimary(nets);
    final shown =
        queues.where((q) => q.device == primary).firstOrNull ??
        queues.firstOrNull;
    final running = _demo != null
        ? [
            for (final q in queues)
              if (q.enabled) q.device,
          ]
        : readStrings(data?.status['running']);
    final known = _demo != null || data?.status['running'] is List;
    final on =
        shown != null &&
        shown.enabled &&
        (known
            ? running.contains(shown.device)
            : _tcDevice == shown.device && _tc?.shaping == true);
    final defaults = [
      for (final section
          in ref
                  .read(moduleProvider((arg, _firewallQuery)))
                  .valueOrNull
                  ?.data
                  ?.configs['firewall']
                  ?.values ??
              const <UciSection>[])
        if (section.type == 'defaults') section,
    ].firstOrNull;
    bool flag(String key) => const {
      '1',
      'true',
      'yes',
      'on',
    }.contains(defaults?.option(key)?.toLowerCase());
    return SqmState(
      loading: loading,
      failed: !absent && data == null && sqm.hasError,
      installed: !absent && data != null && (script.valueOrNull ?? true),
      pkg: pkg ?? PkgEngine.unknown,
      queues: queues,
      shown: shown,
      interfaces: {
        for (final net in nets)
          if ((net.device ?? net.name) case final d? when d != 'lo') d,
      }.toList()..sort(),
      primary: primary,
      offloading: flag('flow_offloading') || flag('flow_offloading_hw'),
      defaultsName: defaults?.name,
      on: on,
      tc: shown != null && _tcDevice == shown.device ? _tc : null,
      busy: _busy,
      installing: _installing,
    );
  }

  Future<void> _quiet(Future<void> work) => work.then((_) {}, onError: (_) {});

  Future<void> _reload({bool firewall = false}) async {
    if (_gone) return;
    await Future.wait([
      _quiet(_sqmNotifier.refresh()),
      if (firewall) _quiet(_firewallNotifier.refresh()),
    ]);
  }

  Future<void> refresh() async {
    if (_gone) return;
    ref.invalidate(_networkRead(arg));
    ref.invalidate(_scriptRead(arg));
    await _reload(firewall: true);
    if (_live && !_reading) await _poll();
  }

  Future<String?> _work(Future<String?> Function() job) async {
    _busy = true;
    _publish();
    try {
      return await job();
    } catch (_) {
      return sqmFailed;
    } finally {
      _busy = false;
      _publish();
    }
  }

  Future<String?> save({
    SqmQueue? queue,
    required String device,
    required int download,
    required int upload,
    SqmPreset? preset,
    bool? enabled,
  }) => _work(() async {
    final name =
        queue?.name ??
        sqmFreeName([for (final q in state.queues) q.name], state.interfaces);
    final on = enabled ?? queue?.enabled ?? false;
    final values = sqmValues(
      enabled: on,
      device: device,
      download: download,
      upload: upload,
      preset: preset,
    );
    final ApplyResult result;
    try {
      result = await SqmWriter.of(ref).save(
        name,
        create: queue == null,
        values: values,
        anyEnabled: on || state.queues.any((q) => q.name != name && q.enabled),
      );
    } on SqmRestartFailed {
      await _reload();
      return sqmNotRestarted;
    } catch (_) {
      return sqmFailed;
    }
    if (_gone) {
      return result == ApplyResult.done || result == ApplyResult.unprotected
          ? null
          : sqmFailed;
    }
    if (_reviewer && result == ApplyResult.done) {
      final base = queue ?? SqmQueue(name, const {});
      final saved = base.apply(values);
      _demo = [
        for (final q in state.queues)
          if (q.name != name) q,
        saved,
      ];
    } else {
      await _reload();
    }
    if (result != ApplyResult.done && result != ApplyResult.unprotected) {
      return sqmFailed;
    }
    if (!_gone && on && (preset?.qdisc ?? queue?.qdisc ?? 'cake') == 'cake') {
      final reading = await _read(device);
      if (reading != null && reading.kind != 'cake') return sqmNoCake;
    }
    return null;
  });

  Future<String?> offloadingOff() => _work(() async {
    final section = state.defaultsName;
    if (section == null) return sqmFailed;
    final writer = FirewallWriter(
      ref.read(activeSessionProvider),
      ref.read(writeQueueProvider),
      _reviewer,
      arg,
      '',
    );
    try {
      final result = await writer.setOffload(section, false, false);
      await _reload(firewall: true);
      return result == ApplyResult.done || result == ApplyResult.unprotected
          ? null
          : sqmFailed;
    } catch (_) {
      return sqmFailed;
    }
  });

  Future<String?> install() async {
    _installing = true;
    _publish();
    final link = ref.keepAlive();
    String? problem;
    try {
      await SqmWriter.of(ref).install(state.pkg);
      if (!_gone) {
        ref.invalidate(capsProvider);
        ref.invalidate(_scriptRead(arg));
        await _reload();
      }
    } on InstallFailed catch (e) {
      problem = e.words;
    } catch (e) {
      problem = installProblem('$e');
    } finally {
      link.close();
    }
    _installing = false;
    if (!_gone) _publish();
    return problem;
  }
}

final sqmProvider = NotifierProvider.autoDispose
    .family<SqmNotifier, SqmState, String?>(SqmNotifier.new);
