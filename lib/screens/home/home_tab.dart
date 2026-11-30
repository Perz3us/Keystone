import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/background/widget_data.dart';
import 'package:keystone/core/model/enums.dart' show ModemSource;
import 'package:keystone/core/model/home.dart' show Home, Internet;
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/reboot.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/screens/router/router_lights.dart';
import 'package:keystone/modules/features.dart';
import 'package:keystone/modules/noobwrt/apps/apps_module.dart';
import 'package:keystone/modules/noobwrt/cellular/cellular_module.dart';
import 'package:keystone/modules/noobwrt/datacap/data_plan.dart';
import 'package:keystone/modules/noobwrt/datacap/data_plan_client.dart';
import 'package:keystone/modules/noobwrt/datacap/data_plan_sheet.dart';
import 'package:keystone/modules/noobwrt/modem/modem_screen.dart';
import 'package:keystone/modules/noobwrt/modem/signal_overview.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';
import 'package:keystone/modules/noobwrt/passwall/passwall_module.dart';
import 'package:keystone/modules/noobwrt/phone/phone_screen.dart';
import 'package:keystone/modules/noobwrt/slow/slow_screen.dart';
import 'package:keystone/modules/noobwrt/tools/tools_module.dart';
import 'package:keystone/screens/devices/device_screen.dart';
import 'package:keystone/screens/devices/devices_tab.dart';
import 'package:keystone/screens/home/home_data.dart';
import 'package:keystone/screens/home/home_signal.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/screens/home/home_source.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/home/home_view.dart';
import 'package:keystone/screens/home/shortcuts.dart';
import 'package:keystone/screens/network/network_screen.dart';
import 'package:keystone/screens/router/router_screen.dart';
import 'package:keystone/screens/routers/routers_sheet.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/screens/speed/speed_screen.dart';
import 'package:keystone/screens/wifi/wifi_tab.dart';
import 'package:keystone/screens/devices/device_discovery.dart';
import 'package:keystone/core/model/devices.dart' show Device;
import 'package:keystone/screens/devices/device_client.dart' show nameOf;
import 'package:keystone/screens/devices/device_info.dart' show isWeak;
import 'package:keystone/screens/more/more_tab.dart' show checkForUpdate;
import 'package:keystone/utils/app_update.dart';
import 'package:keystone/modules/noobwrt/alerts/alert_models.dart';
import 'package:keystone/modules/noobwrt/alerts/alerts_client.dart';
import 'package:keystone/modules/noobwrt/alerts/alerts_screen.dart'
    show openAlerts;
import 'package:keystone/screens/router/router_source.dart' show mainTemp;
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class HomeTab extends ConsumerStatefulWidget {
  const HomeTab({super.key});

  @override
  ConsumerState<HomeTab> createState() => _HomeTabState();
}

const _fatal = {
  CoreErrorKind.wrongPassword,
  CoreErrorKind.certUntrusted,
  CoreErrorKind.certChanged,
};

class _Shortcut extends ShortcutChoice {
  const _Shortcut(super.id, super.label, super.icon, this.onTap);

  final VoidCallback onTap;
}

class _HomeTabState extends ConsumerState<HomeTab> {
  static const _wifiChannel = MethodChannel(
    'com.perz3us.keystone/app_lifecycle',
  );
  static const _lightsEvery = Duration(seconds: 30);
  static const _planEvery = Duration(minutes: 2);
  double? _temp;
  List<AlertEvent>? _recent;
  DateTime? _recentAt;

  final _memory = SignalMemory();
  Timer? _lightsTimer;
  List<String>? _savedShortcuts;
  RouterLights _lights = RouterLights.unlit;

  String? _owner;
  Reply<Home>? _seen;
  Reply<Home>? _baseline;
  List<double> _downHistory = const [];
  List<double> _upHistory = const [];
  double _down = 0;
  double _up = 0;
  SignalOverview? _signal;
  DataPlans? _plans;
  DateTime? _plansAt;
  Map<String, String>? _wrote;
  DateTime? _wroteAt;
  bool _planFresh = false;
  bool _resigning = false;
  Internet? _internet;

  @override
  void initState() {
    super.initState();
    HomePrefsStore.instance.addListener(_prefsChanged);
    HomePrefsStore.instance.load();
    DeviceKindStore.instance.load();
    DeviceDiscovery.instance.maybeScan();
    loadShortcutIds().then((ids) {
      if (mounted) setState(() => _savedShortcuts = ids);
    });
    ref.listenManual(visibleProvider, (_, _) => _syncLights());
    ref.listenManual(foregroundProvider, (_, _) => _syncLights());
  }

  @override
  void dispose() {
    HomePrefsStore.instance.removeListener(_prefsChanged);
    _lightsTimer?.cancel();
    super.dispose();
  }

  void _prefsChanged() {
    if (mounted) setState(() {});
  }

  void _syncLights() {
    final showing =
        ref.read(foregroundProvider) &&
        ref.read(visibleProvider).contains('home');
    if (!showing) {
      _baseline = null;
      _lightsTimer?.cancel();
      _lightsTimer = null;
      return;
    }
    if (_lightsTimer != null) return;
    _slowTick();
    _lightsTimer = Timer.periodic(_lightsEvery, (_) => _slowTick());
  }

  void _slowTick() {
    unawaited(_loadLights());
    unawaited(_loadPlan());
    unawaited(_loadTemp());
    unawaited(_loadRecent());
    unawaited(_resignIfSoft(_owner));
  }

  Future<void> _loadTemp() async {
    final owner = _owner;
    try {
      final status = (await ref.read(sourceProvider).router()).data;
      final temp = status == null ? null : mainTemp(status);
      if (mounted && owner == _owner) setState(() => _temp = temp);
    } catch (_) {}
  }

  Future<void> _loadRecent() async {
    final owner = _owner;
    final last = _recentAt;
    if (ref.read(reviewerProvider) ||
        (last != null && DateTime.now().difference(last) < _planEvery)) {
      return;
    }
    _recentAt = DateTime.now();
    try {
      final client = AlertsClient.of(noobBus(ref));
      final info = await client.info();
      if (info == null) return;
      final page = await client.events(info.newest > 3 ? info.newest - 3 : 0);
      final recent = page.events.reversed.take(3).toList();
      if (mounted && owner == _owner) setState(() => _recent = recent);
    } catch (_) {}
  }

  Future<void> _loadLights() async {
    final owner = _owner;
    try {
      final lights = await readRouterLights(ref.read(activeSessionProvider));
      if (mounted && owner == _owner) setState(() => _lights = lights);
    } catch (_) {}
  }

  Future<void> _loadPlan({bool force = false}) async {
    final owner = _owner;
    final last = _plansAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < _planEvery) {
      return;
    }
    _plansAt = DateTime.now();
    try {
      final plans = await DataPlanClient.of(noobBus(ref)).load();
      if (mounted && owner == _owner) {
        setState(() {
          _plans = plans;
          _planFresh = true;
        });
      }
    } catch (_) {}
  }

  void _resetFor(String? id) {
    _owner = id;
    _memory.clear();
    _seen = null;
    _baseline = null;
    _downHistory = const [];
    _upHistory = const [];
    _down = 0;
    _up = 0;
    _signal = null;
    homeSignal.value = null;
    _plans = null;
    _temp = null;
    _recent = null;
    _recentAt = null;
    _plansAt = null;
    _internet = null;
    _wrote = null;
    _wroteAt = null;
    _lights = RouterLights.unlit;
    if (_lightsTimer != null) scheduleMicrotask(_slowTick);
  }

  void _absorb(Reply<Home> reply, HomePrefs prefs) {
    _seen = reply;
    _internet = reply.data?.internet ?? _internet;
    if (reply.same) return;
    final held = _baseline;
    if (held != null && reply.at.difference(held.at).inSeconds > 10) {
      _baseline = null;
    }
    final rate = wanRate(_baseline, reply);
    _baseline = reply;
    if (rate != null) {
      _down = rate.down;
      _up = rate.up;
      _downHistory = pushHistory(_downHistory, rate.down);
      _upHistory = pushHistory(_upHistory, rate.up);
    }
    _signal = _memory.next(
      signalOf(reply.data?.modem),
      at: DateTime.now(),
      mbps: _down + _up,
      keepCarriers: prefs.idleCarriers,
    );
    homeSignal.value = _signal;
  }

  void _keepWidget(
    bool reviewer,
    RouterTarget? router,
    Reply<Home>? reply,
    HomeStatus status,
    SimPlan? plan,
    bool planKnown,
  ) {
    if (reply == null || reviewer) return;
    if (reply.origin != Origin.agent && reply.origin != Origin.rpcd) return;
    final now = reply.at;
    final snapshot = homeSnapshot(
      targetDisplayName(router),
      status,
      bars: _signal?.bars,
      plan: plan,
      signal: _signal,
      now: now,
    );
    if (snapshot == null) return;
    final keys = snapshotKeys(
      snapshot,
      signal: _signal != null,
      data: planKnown,
    );
    final last = _wrote;
    final at = _wroteAt;
    final unchanged =
        last != null &&
        mapEquals(
          {...last}..remove('widget.at'),
          {...keys}..remove('widget.at'),
        );
    if (unchanged &&
        at != null &&
        now.difference(at) < const Duration(minutes: 1)) {
      return;
    }
    _wrote = keys;
    _wroteAt = now;
    SharedPreferences.getInstance()
        .then((prefs) => saveWidgetKeys(prefs, keys))
        .catchError((_) {});
  }

  bool _installed(String id) =>
      featureShown(id, ref.read(capsProvider).valueOrNull?.info);

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  Future<void> _quiet(Future<Object?> Function() run) async {
    try {
      await run();
    } catch (_) {}
  }

  Future<void> _resignIfSoft(String? id) async {
    final session = ref.read(sessionProvider).valueOrNull;
    if (_resigning || session is! SessionFailed) return;
    if (_fatal.contains(session.error.kind)) return;
    _resigning = true;
    try {
      await _quiet(
        () => ref.read(sessionProvider.notifier).signIn(routerId: id),
      );
    } finally {
      _resigning = false;
    }
  }

  Future<void> _refresh(String? id, bool withDevices) async {
    await _resignIfSoft(id);
    await Future.wait([
      _quiet(() => ref.read(homeProvider(id).notifier).refresh()),
      if (withDevices)
        _quiet(() => ref.read(devicesProvider(id).notifier).refresh()),
      _loadPlan(force: true),
      _loadLights(),
    ]);
  }

  Future<void> _editPlan(String? id, SimPlan plan) async {
    final saved = await showDataPlanSheet(
      context,
      DataPlanClient.of(noobBus(ref), write: ref.read(writeQueueProvider).run),
      sim: plan.sim,
      plan: plan,
    );
    if (saved == null || !mounted) return;
    await _loadPlan(force: true);
    await _quiet(() => ref.read(homeProvider(id).notifier).refresh());
  }

  List<_Shortcut> _available(bool reviewer, Home? home) {
    final ssid = home?.wifi?.homeSsid;
    final modules = [
      ('noobwrt_modem', LucideIcons.radioTower, 'Modem', const ModemScreen()),
      ('noobwrt_phone', LucideIcons.phone, 'Phone', const PhoneScreen()),
      (
        'noobwrt_passwall2',
        LucideIcons.shieldEllipsis,
        'Passwall2',
        const PasswallScreen(),
      ),
      (
        'noobwrt_passwall',
        LucideIcons.shieldEllipsis,
        'Passwall',
        const PasswallScreen(kind: PasswallKind.v1),
      ),
      (
        'noobwrt_bandix',
        LucideIcons.arrowUpDown,
        'Traffic',
        const AllDevicesScreen(byData: true),
      ),
      ('noobwrt_tools', LucideIcons.wrench, 'Tools', const ToolsScreen()),
      ('noobwrt_apps', LucideIcons.layoutGrid, 'Apps', const AppsScreen()),
    ];
    return [
      if (!reviewer)
        _Shortcut(
          'why_slow',
          'Why slow?',
          LucideIcons.stethoscope,
          () => _open(
            SlowScreen(
              checks: () => routerSlowChecks(
                noobBus(ref),
                ref
                    .read(devicesProvider(ref.read(activeRouterIdProvider)))
                    .valueOrNull
                    ?.data,
              ),
            ),
          ),
        ),
      if (ssid != null && ssid.isNotEmpty)
        _Shortcut(
          'share_wifi',
          'Share Wi-Fi',
          LucideIcons.qrCode,
          () => shareWifi(context, ref),
        ),
      if (_installed('noobwrt_tools'))
        _Shortcut(
          'speed_test',
          'Speed test',
          LucideIcons.gauge,
          () => _open(const SpeedScreen()),
        ),
      if (!reviewer)
        _Shortcut('restart', 'Restart router', LucideIcons.rotateCcw, () async {
          final name = targetDisplayName(ref.read(shownRouterProvider));
          final go = await ksConfirm(
            context,
            title: 'Restart $name?',
            body:
                'Everything loses the internet for about a minute while it '
                'starts up again.',
            action: 'Restart',
            danger: true,
          );
          if (go) await ref.read(rebootProvider.notifier).reboot();
        }),
      for (final (id, icon, label, screen) in modules)
        if (_installed(id)) _Shortcut(id, label, icon, () => _open(screen)),
    ];
  }

  void _editShortcuts(List<_Shortcut> available) {
    final shown = pickShortcuts(available, _savedShortcuts);
    _open(
      ShortcutsView(
        all: available,
        chosen: [for (final s in shown) s.id],
        onDone: (ids) {
          saveShortcutIds(ids);
          setState(() => _savedShortcuts = ids);
          Navigator.of(context).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    if (id != _owner) _resetFor(id);
    final reviewer = ref.watch(reviewerProvider);
    final router = ref.watch(shownRouterProvider);
    final prefs = HomePrefsStore.instance.value;
    final rebooting = ref.watch(rebootProvider);
    final session = ref.watch(sessionProvider).valueOrNull;
    final caps = ref.watch(capsProvider).valueOrNull;
    final homeAsync = ref.watch(homeProvider(id));
    final withDevices = prefs.flow || prefs.deviceCount > 0;
    final deviceList = withDevices
        ? ref.watch(devicesProvider(id)).valueOrNull?.data?.devices
        : null;

    final reply = homeAsync.valueOrNull;
    final fresh = reply != null && !identical(reply, _seen);
    if (reply != null && fresh) _absorb(reply, prefs);
    final error = homeAsync.error;
    final waiting =
        !homeAsync.hasValue &&
        error is CoreError &&
        error.kind == CoreErrorKind.sessionLost &&
        (session == null ||
            session is SessionSignedOut ||
            session is SessionSigningIn);
    final address = router?.host;
    final status = homeStatusOf(
      reply,
      failed: homeAsync.hasError && !waiting,
      address: address,
      known: _internet,
      listed: deviceList?.where((d) => d.online != false).length,
    );
    final home = reply?.data;
    final plan = _plans?.active ?? SimPlan.from(home?.plan?.raw);
    if (!homeAsync.hasError && (fresh || _planFresh)) {
      _planFresh = false;
      _keepWidget(
        reviewer,
        router,
        reply,
        status,
        plan,
        _plans != null || home?.plan != null,
      );
    }

    final modem = _installed('noobwrt_modem');
    final source = caps?.info.data?.modem;
    final cellular =
        !modem &&
        (source == ModemSource.qmodem || source == ModemSource.qmodemScript);
    final available = _available(reviewer, home);
    final shortcuts = [
      for (final s in pickShortcuts(available, _savedShortcuts))
        HomeShortcut(s.icon, s.label, s.onTap),
    ];
    final tab = rebooting ? -1 : 0;

    return VisibleWhile(
      screen: 'home',
      tab: tab,
      child: VisibleWhile(
        screen: 'devices',
        tab: tab,
        child: ValueListenableBuilder<AppUpdate?>(
          valueListenable: AppUpdateChecker.instance.available,
          builder: (context, update, _) => HomeView(
            routerName: targetDisplayName(router),
            model: router?.model,
            address: address,
            status: status,
            lights: _lights,
            prefs: prefs,
            downMbps: _down,
            upMbps: _up,
            downHistory: _downHistory,
            upHistory: _upHistory,
            usage: home == null ? null : wanUsageOf(home),
            signal: _signal,
            dataPlan: plan,
            devices: flowDevicesOf(
              deviceList ?? const [],
              prefs,
              open: (mac) => _open(DeviceScreen(mac: mac)),
            ),
            shortcuts: shortcuts,
            onRouterMenu: () => showRoutersSheet(context),
            onSettings: () => ref.read(activeTabProvider.notifier).set(4),
            onInternet: () =>
                _open(modem ? const ModemScreen() : const NetworkScreen()),
            onSignal: () =>
                _open(cellular ? const CellularScreen() : const ModemScreen()),
            onDataPlan: plan == null ? null : () => _editPlan(id, plan),
            onDevices: () => ref.read(activeTabProvider.notifier).set(2),
            onRouter: () => _open(const RouterScreen()),
            onAction: modem ? () => _open(const ModemScreen()) : null,
            onOpenWifiSettings: Platform.isAndroid
                ? () => _wifiChannel.invokeMethod<void>('openWifiSettings')
                : null,
            onEditShortcuts: available.isEmpty
                ? null
                : () => _editShortcuts(available),
            onRefresh: () => _refresh(id, withDevices),
            update: update?.version,
            onUpdate: () => checkForUpdate(context),
            weakDevices: [
              for (final d in deviceList ?? const <Device>[])
                if (d.online != false && isWeak(d)) nameOf(d),
            ],
            uptime: home?.system?.uptime,
            memPct: home?.system?.memUsedPct,
            temp: _temp,
            recent: [
              for (final e in _recent ?? const <AlertEvent>[])
                (alertTitle(e), e.start),
            ],
            onAlerts: reviewer ? null : () => openAlerts(context, null),
          ),
        ),
      ),
    );
  }
}
