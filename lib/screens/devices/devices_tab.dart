import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/core/reboot.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/modules/noobwrt/datacap/data_plan_client.dart';
import 'package:keystone/modules/noobwrt/devices_usage/device_usage_client.dart';
import 'package:keystone/modules/noobwrt/history/helper_installer.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';
import 'package:keystone/modules/parental_controls/parental_provider.dart';
import 'package:keystone/screens/devices/all_devices.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/screens/devices/device_screen.dart';
import 'package:keystone/screens/devices/devices_view.dart';
import 'package:keystone/screens/routers/routers_sheet.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/screens/devices/device_discovery.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const _offloadNote =
    'Offloading is on, so some traffic skips the counters and totals may '
    'read low.';
const _notSaved = "The router didn't save that. Nothing was changed.";

String? installNote({required bool calendarTotals, int? billingDay}) {
  if (!calendarTotals) {
    return 'See the data each device uses, per billing period';
  }
  if (billingDay == null || billingDay == 1) return null;
  return 'Totals follow the calendar month, not your billing day. '
      'Install Data per device to match your bill.';
}

bool _waitingForSession(Object? error) =>
    error is CoreError && error.kind == CoreErrorKind.sessionLost;

void _open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

class DevicesTab extends ConsumerStatefulWidget {
  const DevicesTab({super.key});

  @override
  ConsumerState<DevicesTab> createState() => _DevicesTabState();
}

class _DevicesTabState extends ConsumerState<DevicesTab> {
  Set<String> _resuming = const {};

  Future<void> _resume(String? id, Device d) async {
    if (parentalHolds(ref, d.mac)) {
      ksSay(context, heldText);
      return;
    }
    final controls = ref.read(deviceControlsProvider(id).notifier);
    final key = macKey(d.mac);
    setState(() => _resuming = {..._resuming, key});
    final saved = await controls.pause(d.macText, pause: false);
    try {
      await ref.read(devicesProvider(id).notifier).refresh();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _resuming = {..._resuming}..remove(key));
    if (saved) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text(_notSaved)));
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    final async = ref.watch(devicesProvider(id));
    final reply = async.valueOrNull;
    final all = reply?.data?.devices ?? const <Device>[];
    final online = [
      for (final d in all)
        if (d.online == true && (d.mac ?? '').isNotEmpty) d,
    ];
    final held = {
      ...ref.watch(deviceControlsProvider(id)).paused.map(macKey),
      ...ref.watch(parentalHeldProvider(id)),
      for (final d in all)
        if (d.paused == true) macKey(d.mac),
    };
    final failed = async.hasError;
    final stale = failed && reply != null;
    final empty = !async.hasValue;
    final waiting = empty && (!failed || _waitingForSession(async.error));
    return VisibleWhile(
      screen: 'devices',
      tab: ref.watch(rebootProvider) ? -1 : 2,
      child: DevicesView(
        routerName: targetDisplayName(ref.watch(shownRouterProvider)),
        model: ref.watch(shownRouterProvider)?.model,
        devices: online,
        pausedMacs: held,
        loading: waiting,
        unreachable: empty && !waiting,
        notice: stale ? staleNote(reply.at, DateTime.now()) : null,
        resuming: _resuming,
        onRouterMenu: () => showRoutersSheet(context),
        onOpen: (d) => _open(context, DeviceScreen(mac: macKey(d.mac))),
        onResume: (d) => _resume(id, d),
        onAllDetails: () => _open(context, const AllDevicesScreen()),
        onRefresh: () => ref.read(devicesProvider(id).notifier).refresh(),
        onRetry: () =>
            unawaited(ref.read(devicesProvider(id).notifier).refresh()),
      ),
    );
  }
}

class AllDevicesScreen extends ConsumerStatefulWidget {
  const AllDevicesScreen({super.key, this.byData = false});

  final bool byData;

  @override
  ConsumerState<AllDevicesScreen> createState() => _AllDevicesState();
}

class _AllDevicesState extends ConsumerState<AllDevicesScreen> {
  late final String? _router = ref.read(activeRouterIdProvider);
  bool? _probedKeystone;
  bool _offload = false;
  int? _billingDay;
  bool _installing = false;
  bool _installed = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    DeviceDiscovery.instance.maybeScan();
    ref.listenManual(capsProvider, (_, next) {
      final caps = next.valueOrNull;
      if (caps == null) return;
      final keystone = _hasKeystone(caps);
      if (_probedKeystone == keystone) return;
      _probedKeystone = keystone;
      unawaited(_probe(keystone));
    }, fireImmediately: true);
  }

  static bool _hasKeystone(Caps caps) =>
      caps.info.data?.ubus.contains('keystone.devices') == true;

  Future<void> _probe(bool keystone) async {
    try {
      if (keystone) {
        final info = await DeviceUsageClient.of(noobBus(ref)).info();
        if (mounted) setState(() => _offload = info?.offload == true);
      } else if (!ref.read(reviewerProvider)) {
        final plans = await DataPlanClient.of(noobBus(ref)).load();
        if (mounted) setState(() => _billingDay = plans?.active?.billingDay);
      }
    } catch (_) {}
  }

  Future<void> _quietly(Future<void> job) async {
    try {
      await job;
    } catch (_) {}
  }

  Future<void> _reload() => Future.wait([
    _quietly(ref.read(allDevicesProvider(_router).notifier).refresh()),
    _quietly(ref.read(billingUsageProvider(_router).notifier).refresh()),
    _quietly(ref.refresh(apDevicesProvider(_router).future)),
  ]);

  Future<void> _install() async {
    setState(() {
      _installing = true;
      _failure = null;
    });
    try {
      await HelperInstaller(
        noobBus(ref),
        package: 'keystone-devices',
        write: ref.read(writeQueueProvider).run,
      ).install();
      _installed = true;
      ref.invalidate(capsProvider);
      await _quietly(
        ref.read(billingUsageProvider(_router).notifier).refresh(),
      );
    } catch (e) {
      _failure = e is NoobRpcError ? e.message : "Couldn't reach the router.";
    }
    if (mounted) setState(() => _installing = false);
  }

  Future<void> _openDevice(Device c) async {
    var wrote = false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => DeviceScreen(
          mac: c.macText,
          fallback: c,
          onWrote: () => wrote = true,
        ),
      ),
    );
    if (mounted && wrote) ref.invalidate(apDevicesProvider(_router));
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.ks;
    final async = ref.watch(allDevicesProvider(_router));
    final traffic = ref.watch(billingUsageProvider(_router));
    final caps = ref.watch(capsProvider).valueOrNull;
    final reply = async.valueOrNull;
    final listed = reply?.data?.devices ?? const <Device>[];
    final named = [
      for (final d in listed)
        if ((d.mac ?? '').isNotEmpty) d,
    ];
    final controls = ref.watch(deviceControlsProvider(_router));
    final aps = mergeAps(
      named,
      ref.watch(apDevicesProvider(_router)).valueOrNull ?? const [],
    );
    final merged = [
      for (final d in named)
        if (aps.ap[d.macText] case final ap?)
          Device.fromJson({...d.raw, 'ap': ap})
        else
          d,
      ...aps.extra,
    ];
    final banned = {
      ...controls.banned.map(macKey),
      for (final d in named)
        if (d.banned == true) macKey(d.mac),
    };
    final paused = {
      ...controls.paused.map(macKey),
      ...ref.watch(parentalHeldProvider(_router)),
      for (final d in named)
        if (d.paused == true) macKey(d.mac),
    };
    final usage = usageOf(traffic.valueOrNull?.data, named);
    final canInstall =
        caps != null &&
        !_hasKeystone(caps) &&
        !ref.watch(reviewerProvider) &&
        !_installed;
    final offer = canInstall
        ? installNote(calendarTotals: usage.counted, billingDay: _billingDay)
        : null;
    final offered = _failure ?? offer;
    final note = _installing
        ? 'Installing on the router. This can take a minute.'
        : (offered ?? (_offload ? _offloadNote : null));
    final canAsk = canInstall && !_installing && offered != null;
    final failed = async.hasError;
    final empty = !async.hasValue;
    final waiting = empty && (!failed || _waitingForSession(async.error));
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        backgroundColor: pal.bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: pal.tx,
        titleSpacing: 0,
        title: Text('Devices', style: KeystoneType.body(pal.mu)),
      ),
      body: SafeArea(
        top: false,
        child: AllDevicesView(
          devices: withBlocked(merged, {...banned, ...paused}),
          blocked: banned,
          paused: paused,
          limited: {for (final l in controls.active) l.mac},
          usage: usage.bytes,
          usageLabel: usage.label,
          note: note,
          noteAction: canAsk ? 'Install' : null,
          onNote: canAsk ? _install : null,
          startByData: widget.byData,
          loading: waiting,
          unreachable: empty && !waiting,
          notice: failed && reply != null
              ? staleNote(reply.at, DateTime.now())
              : null,
          onRetry: () => unawaited(_reload()),
          onRefresh: _reload,
          onOpen: _openDevice,
        ),
      ),
    );
  }
}
