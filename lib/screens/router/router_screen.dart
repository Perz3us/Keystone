import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/reboot.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/screens/router/router_lights.dart';
import 'package:keystone/modules/features.dart';
import 'package:keystone/modules/noobwrt/modem/modem_metrics.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';
import 'package:keystone/modules/noobwrt/tools/tools_module.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/router/light_meanings.dart';
import 'package:keystone/screens/router/logs_screen.dart';
import 'package:keystone/screens/router/power_sheet.dart';
import 'package:keystone/screens/router/router_source.dart';
import 'package:keystone/screens/router/router_view.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const _lightsEvery = Duration(seconds: 10);
const _keepSamples = 120;

class RouterScreen extends ConsumerStatefulWidget {
  const RouterScreen({super.key});

  @override
  ConsumerState<RouterScreen> createState() => _RouterScreenState();
}

class _RouterScreenState extends ConsumerState<RouterScreen> {
  Timer? _lightsTimer;
  String? _owner;
  RouterLights _lights = RouterLights.unlit;
  int? _signal;
  String? _mode;
  String? _phone;
  Reply<RouterStatus>? _seen;
  List<double> _cpu = const [];
  List<double> _mem = const [];

  @override
  void initState() {
    super.initState();
    ref.listenManual(visibleProvider, (_, _) => _syncTimer());
    ref.listenManual(foregroundProvider, (_, _) => _syncTimer());
  }

  @override
  void dispose() {
    _lightsTimer?.cancel();
    super.dispose();
  }

  void _syncTimer() {
    final active =
        ref.read(foregroundProvider) &&
        ref.read(visibleProvider).contains('router');
    if (!active) {
      _lightsTimer?.cancel();
      _lightsTimer = null;
      return;
    }
    if (_lightsTimer != null) return;
    unawaited(_readExtras());
    _refreshWifi();
    _lightsTimer = Timer.periodic(_lightsEvery, (_) => _readExtras());
  }

  void _refreshWifi() => unawaited(
    ref.read(wifiProvider(_owner).notifier).refresh().catchError((_) {}),
  );

  void _forget(String? id) {
    _owner = id;
    _seen = null;
    _cpu = const [];
    _mem = const [];
    _lights = RouterLights.unlit;
    _signal = null;
    _mode = null;
    _phone = null;
    if (_lightsTimer == null) return;
    scheduleMicrotask(() {
      if (!mounted) return;
      unawaited(_readExtras());
      _refreshWifi();
    });
  }

  Future<void> _readExtras() async {
    final owner = _owner;
    Future<void> guarded(Future<void> Function() job) async {
      try {
        await job();
      } catch (_) {}
    }

    void keep(VoidCallback change) {
      if (mounted && owner == _owner) setState(change);
    }

    await Future.wait([
      guarded(() async {
        final lights = await readRouterLights(ref.read(activeSessionProvider));
        keep(() => _lights = lights);
      }),
      guarded(() async {
        final files = await listModemMetrics(noobBus(ref));
        if (files.isEmpty) return;
        final metrics = await readModemMetrics(noobBus(ref), files.first);
        final mode = metrics['mode']?.split('|').first.trim();
        keep(() {
          _signal = metrics.signalPercent;
          _mode = mode;
        });
      }),
      guarded(() async {
        final reply = await noobCall(noobBus(ref), 'fxs', 'status');
        final state = reply['state']?.toString();
        keep(() => _phone = state);
      }),
    ]);
  }

  void _sample(Reply<RouterStatus> reply) {
    _seen = reply;
    final status = reply.data;
    if (status == null || reply.same || reply.origin == Origin.cache) return;
    final mem = memPercent(status);
    if (mem == null) return;
    List<double> push(List<double> old, double v) {
      final next = [...old, v];
      return next.length > _keepSamples
          ? next.sublist(next.length - _keepSamples)
          : next;
    }

    _cpu = push(_cpu, status.cpuPct ?? 0);
    _mem = push(_mem, mem);
  }

  String? _noteFor(AsyncValue<Reply<RouterStatus>> async) {
    final reply = async.valueOrNull;
    if (async.hasError) {
      final error = async.error;
      final waiting =
          reply == null &&
          error is CoreError &&
          error.kind == CoreErrorKind.sessionLost;
      return waiting ? null : "Couldn't update. Pull down to try again.";
    }
    if (reply == null || reply.origin != Origin.cache) return null;
    final age = DateTime.now().difference(reply.at).inSeconds;
    return 'Last seen ${onlineFor(age)} ago';
  }

  Future<void> _refresh(String? id) async {
    await Future.wait([
      ref.read(routerStatusProvider(id).notifier).refresh().catchError((_) {}),
      _readExtras(),
    ]);
  }

  void _open(Widget screen) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    if (id != _owner) _forget(id);
    final async = ref.watch(routerStatusProvider(id));
    final wifi = ref.watch(wifiProvider(id)).valueOrNull?.data;
    final reply = async.valueOrNull;
    if (reply != null && !identical(reply, _seen)) _sample(reply);
    final status = reply?.data;
    final broken = reply?.errors ?? const <String, SectionError>{};
    final saved = ref.watch(shownRouterProvider);
    final model = status?.board?.model ?? saved?.model;
    final tools = featureShown(
      'noobwrt_tools',
      ref.watch(capsProvider).valueOrNull?.info,
    );
    return VisibleWhile(
      screen: 'router',
      tab: ref.watch(rebootProvider) ? -1 : null,
      child: KsPage(
        title: 'Router',
        back: 'Home',
        body: RouterView(
          name: targetDisplayName(saved),
          model: model,
          firmware: status == null ? null : firmwareOf(status, model),
          upLine: status == null ? null : upLineOf(status),
          lights: _lights,
          rows: lightMeanings(
            _lights,
            signalPercent: _signal,
            mode: _mode,
            wifiNetworksOn: wifiOn(wifi),
            phoneState: _phone,
          ),
          onReboot: () => ref.read(rebootProvider.notifier).reboot(),
          onNightLights: tools ? () => _open(const ToolsScreen()) : null,
          health: status == null ? const [] : healthOf(status),
          temps: status == null || broken.containsKey('temps')
              ? const []
              : tempRowsOf(status),
          storage: status == null
              ? const []
              : storageOf(status, drives: !broken.containsKey('storage')),
          cpuSamples: _cpu,
          memSamples: _mem,
          onLogs: () => _open(const LogsScreen()),
          onPowerOptions: () => showPowerSheet(context),
          note: _noteFor(async),
          onRefresh: () => _refresh(id),
        ),
      ),
    );
  }
}
