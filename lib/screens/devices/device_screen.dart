import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/parental_controls/parental_provider.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_provider.dart';
import 'package:keystone/modules/services_system/services_provider.dart'
    show servicesQuery;
import 'package:keystone/modules/noobwrt/devices_usage/device_usage_client.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/screens/devices/device_info.dart';
import 'package:keystone/screens/devices/device_view.dart';
import 'package:keystone/screens/home/home_data.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:keystone/screens/devices/device_discovery.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/widgets/static_lease_form.dart';
import 'package:keystone/widgets/ban_sheet.dart';
import 'package:keystone/widgets/rate_cap_sheet.dart';
import 'package:keystone/widgets/device_network_access_card.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _maxSamples = 30;
const _notSaved = "The router didn't save that. Nothing was changed.";

class DeviceScreen extends ConsumerStatefulWidget {
  const DeviceScreen({
    super.key,
    required this.mac,
    this.fallback,
    this.onWrote,
  });

  final String mac;
  final Device? fallback;
  final VoidCallback? onWrote;

  @override
  ConsumerState<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends ConsumerState<DeviceScreen> {
  final _samples = <double>[];
  late final String? _router = ref.read(activeRouterIdProvider);
  late final PollArg<String> _arg = (_router, macKey(widget.mac));
  Reply<DeviceDetail>? _last;
  var _pause = ControlState.idle;
  var _limit = ControlState.idle;
  var _pauseTarget = false;
  List<(DateTime, int)> _periods = const [];

  @override
  void initState() {
    super.initState();
    ref.listenManual(deviceProvider(_arg), _sample);
    unawaited(_loadPeriods());
  }

  Future<void> _loadPeriods() async {
    try {
      final usage = DeviceUsageClient.of(noobBus(ref));
      final found = await usage.history(widget.mac);
      if (mounted) setState(() => _periods = found);
    } catch (_) {}
  }

  void _sample(
    AsyncValue<Reply<DeviceDetail>>? _,
    AsyncValue<Reply<DeviceDetail>> now,
  ) {
    final reply = now.valueOrNull;
    if (reply == null || identical(reply, _last)) return;
    _last = reply;
    final device = reply.data?.device;
    if (device == null || reply.same || reply.origin == Origin.cache) return;
    setState(() {
      _samples.add(deviceMbps(device));
      if (_samples.length > _maxSamples) _samples.removeAt(0);
    });
  }

  Future<void> _refreshAll() async {
    final jobs = <Future<void>>[
      ref.read(deviceProvider(_arg).notifier).refresh(),
    ];
    if (ref.exists(devicesProvider(_router))) {
      jobs.add(ref.read(devicesProvider(_router).notifier).refresh());
    }
    if (ref.exists(allDevicesProvider(_router))) {
      jobs.add(ref.read(allDevicesProvider(_router).notifier).refresh());
    }
    for (final job in jobs) {
      try {
        await job;
      } catch (_) {}
    }
  }

  void _wrote() => widget.onWrote?.call();

  DeviceControlsNotifier get _controls =>
      ref.read(deviceControlsProvider(_router).notifier);

  Future<bool> _write(Future<bool> Function() job) async {
    _wrote();
    var ok = false;
    try {
      ok = await job();
    } catch (_) {}
    if (mounted) await _refreshAll();
    return ok;
  }

  Future<void> _apply(
    Future<bool> Function() job,
    void Function(ControlState s) put,
  ) async {
    setState(() => put(ControlState.applying));
    final ok = await _write(job);
    if (!mounted) return;
    setState(() => put(ok ? ControlState.idle : ControlState.failed));
  }

  Iterable<List<Device>> _lists() sync* {
    if (ref.exists(devicesProvider(_router))) {
      yield ref.read(devicesProvider(_router)).valueOrNull?.data?.devices ??
          const [];
    }
    if (ref.exists(allDevicesProvider(_router))) {
      yield ref.read(allDevicesProvider(_router)).valueOrNull?.data?.devices ??
          const [];
    }
  }

  Device? _listed() {
    final want = macKey(widget.mac);
    for (final list in _lists()) {
      for (final d in list) {
        if (macKey(d.mac) == want) return d;
      }
    }
    return null;
  }

  static String _num(double v) {
    return v.truncateToDouble() == v ? '${v.toInt()}' : v.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.ks;
    final controls = ref.watch(deviceControlsProvider(_router));
    final reply = ref.watch(deviceProvider(_arg));
    final current = reply.valueOrNull;
    final fallback = widget.fallback;
    final device = current?.data?.device ?? _listed() ?? fallback;
    final failure = reply.hasError ? reply.error : null;
    final gone = failure is CoreError && failure.kind == CoreErrorKind.notFound;
    final shown = device;
    Widget body;
    if (device == null || shown == null) {
      body = _empty(pal, gone, failure);
    } else {
      final note = failure == null || gone || current == null
          ? null
          : staleNote(current.at, DateTime.now());
      body = _detail(pal, controls, device, note);
    }
    return VisibleWhile(
      screen: 'device',
      child: Scaffold(
        backgroundColor: pal.bg,
        appBar: AppBar(
          backgroundColor: pal.bg,
          surfaceTintColor: const Color(0x00000000),
          foregroundColor: pal.tx,
          titleSpacing: 0,
          title: Text('Devices', style: KeystoneType.body(pal.mu)),
          actions: shown == null ? null : _actions(pal, shown),
        ),
        body: SafeArea(top: false, child: body),
      ),
    );
  }

  List<Widget> _actions(KeystoneColors pal, Device d) => [
    IconButton(
      tooltip: 'Device type',
      icon: Icon(clientIcon(d), color: pal.mu),
      onPressed: () => _pickKind(d),
    ),
    TextButton(
      onPressed: () => _rename(d),
      child: Text('Rename', style: KeystoneType.body(pal.mu)),
    ),
  ];

  Widget _empty(KeystoneColors pal, bool gone, Object? failure) {
    if (gone) return _centered(pal, 'This device has left the network.');
    if (failure == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final retry = ref.read(deviceProvider(_arg).notifier).refresh;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: UnreachableBlock(onRetry: () => unawaited(retry())),
    );
  }

  Widget _centered(KeystoneColors pal, String words) =>
      Center(child: Text(words, style: KeystoneType.body(pal.mu)));

  Widget _detail(
    KeystoneColors pal,
    DeviceControls controls,
    Device d,
    String? note,
  ) {
    final mac = d.macText;
    final limit = controls.limitOf(mac);
    final limitLine = limit != null && limit.throttles
        ? '${_num(limit.downAmount)} ${limit.downUnit} down · '
              '${_num(limit.upAmount)} up'
        : null;
    final held =
        controls.isPaused(mac) ||
        ref.watch(parentalHeldProvider(_router)).contains(macKey(mac));
    return DeviceView(
      name: nameOf(d),
      line: deviceLine(d),
      weak: isWeak(d),
      wifi: d.conn == ConnKind.wifi,
      mbps: deviceMbps(d),
      usedBytes: (d.bytes?.tx ?? 0) + (d.bytes?.rx ?? 0),
      samples: [..._samples],
      paused: d.paused == true || held,
      limitLine: limitLine,
      ip: d.ipText,
      mac: mac,
      notice: note,
      pauseState: _pause,
      limitState: _limit,
      onPause: (v) {
        _pauseTarget = v;
        _retryPause(mac);
      },
      onRetryPause: () => _retryPause(mac),
      onLimit: (v) => v ? _setLimit(d) : _clearLimit(d),
      onRetryLimit: () => _clearLimit(d),
      onSchedule: () =>
          DeviceNetworkAccessCard.present(context, device: d, ap: _ap(d)),
      onBlock: () => _block(d),
      blocked: d.banned == true || controls.isBanned(mac),
      extraDetails: _details(d),
      onForgetAddress: d.lease?.isStatic == true ? () => _forget(d) : null,
      onWhy: _why,
    );
  }

  void _retryPause(String mac) {
    if (!_pauseTarget && parentalHolds(ref, mac)) {
      ksSay(context, heldText);
      return;
    }
    final controls = _controls;
    _apply(() => controls.pause(mac, pause: _pauseTarget), (s) => _pause = s);
  }

  Future<void> _setLimit(Device d) async {
    final initial = ref
        .read(deviceControlsProvider(_router))
        .limitOf(d.macText);
    final saved = await RateCapSheet.show(context, device: d, current: initial);
    if (saved != true || !mounted) return;
    _wrote();
    await _refreshAll();
  }

  void _clearLimit(Device d) {
    final controls = _controls;
    _apply(() => controls.clearLimit(d.macText), (s) => _limit = s);
  }

  static String _span(int seconds) {
    final days = seconds ~/ 86400;
    final hours = seconds % 86400 ~/ 3600;
    final mins = seconds % 3600 ~/ 60;
    if (days > 0) return '$days d $hours h';
    if (seconds >= 3600) return '${seconds ~/ 3600} h $mins min';
    return '${(seconds / 60).ceil()} min';
  }

  static String? _text(String? s) {
    final t = s?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  String _lease(Device d) {
    if (d.lease?.isStatic == true) {
      final name = _text(d.lease?.staticName);
      return name == null ? 'Fixed' : 'Fixed as $name';
    }
    final left = leaseLeft(d);
    if (left != null && left > 0) return 'Lease ends in ${_span(left)}';
    return 'Given by the router';
  }

  String _periodLabel(int i, DateTime start) {
    if (i > 0) return 'From ${dayMonth(start)}';
    return start.day == 1 ? 'Data this month' : 'Data since ${dayMonth(start)}';
  }

  String? _ap(Device d) {
    final fallback = widget.fallback;
    final own = apOf(d) ?? (fallback == null ? null : apOf(fallback));
    if (own != null || !ref.exists(apDevicesProvider(_router))) return own;
    final listed = ref.read(apDevicesProvider(_router)).valueOrNull ?? const [];
    return mergeAps([..._lists().expand((l) => l)], listed).ap[d.macText];
  }

  List<(String, String)> _details(Device d) {
    final kind = DeviceDiscovery.instance.kindFor(d.ipText);
    final v6 = [
      for (final a in d.ipv6)
        if (!a.toLowerCase().startsWith('fe80')) a,
    ];
    final through = _text(_ap(d));
    final age = d.connected;
    final signal = d.signal?.round();
    final seen = d.bytes?.rx != null || d.bytes?.tx != null;
    final out = <(String, String)>[];
    void add(String label, String? value) {
      if (value != null) out.add((label, value));
    }

    add('Identifies as', kind?.label);
    add('IPv6', v6.isEmpty ? null : v6.join('\n'));
    add('Wi-Fi network', _text(d.ssid));
    add('Connected through', through);
    add('Signal', signal == null ? null : '$signal dBm');
    add('Connected for', age != null && age > 0 ? _span(age) : null);
    for (final (i, (start, bytes)) in _periods.indexed) {
      add(_periodLabel(i, start), sizeWords(bytes));
    }
    if (seen) {
      final down = sizeWords(d.bytes?.rx ?? 0);
      final up = sizeWords(d.bytes?.tx ?? 0);
      add('Data', '$down down · $up up');
    }
    add('Lease', _lease(d));
    return out;
  }

  Future<void> _forget(Device d) async {
    final pal = context.ks;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (box) => AlertDialog(
        backgroundColor: pal.sheet,
        title: Text(
          'Forget the fixed address?',
          style: KeystoneType.sheetTitle(pal.tx),
        ),
        content: Text(
          '${nameOf(d)} keeps working and gets whatever address is free '
          'next time it connects. Its name here goes back to what the device '
          'calls itself.',
          style: KeystoneType.body(pal.tx2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(box, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(box, true),
            child: Text('Forget', style: TextStyle(color: pal.bad)),
          ),
        ],
      ),
    );
    if (agreed != true || !mounted) return;
    _wrote();
    final ok = await _withLeases((n) => n.removeLease(d.macText));
    if (mounted) await _refreshAll();
    if (ok || !mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text(_notSaved)));
  }

  Future<T> _withLeases<T>(Future<T> Function(DhcpNotifier n) job) async {
    final hold = ref.listenManual(dhcpProvider(_router), (_, _) {});
    try {
      await ref
          .read(moduleProvider((_router, servicesQuery)).future)
          .then((_) {}, onError: (Object _) {});
      return await job(ref.read(dhcpProvider(_router).notifier));
    } finally {
      hold.close();
    }
  }

  Future<void> _rename(Device d) async {
    final mine = await _withLeases(
      (n) async => ref.read(dhcpProvider(_router)).fixedFor(d.macText),
    );
    if (!mounted) return;
    unawaited(
      ksFormRoute<void>(
        context,
        StaticLeaseForm(
          device: d,
          allDevices: [..._lists().expand((l) => l)],
          editing: mine,
          onSaved: () {
            _wrote();
            if (mounted) unawaited(_refreshAll());
          },
        ),
      ),
    );
  }

  void _block(Device d) {
    final controls = _controls;
    final mac = d.macText;
    final banned =
        d.banned == true ||
        ref.read(deviceControlsProvider(_router)).isBanned(mac);
    ksSheet<void>(
      context,
      (_) => BanSheet(
        macAddress: mac,
        clientName: nameOf(d),
        ipAddress: d.ipText,
        ssid: d.ssid,
        iface: d.iface,
        banned: banned,
        onUnban: () async {
          await _write(() => controls.unban(mac));
        },
        onBan: (seconds) async {
          await _write(
            () => controls.ban(mac, iface: d.iface, seconds: seconds),
          );
        },
      ),
    );
  }

  void _pickKind(Device d) {
    final pal = context.ks;
    final store = DeviceKindStore.instance;
    final picked = store.kindOf(d.macText);
    Widget choice(BuildContext sheet, DeviceKind? kind) => KsRow(
      leading: kind == null ? null : Icon(kind.icon, color: pal.tx2),
      title: kind?.label ?? 'Work it out',
      subtitle: kind == null
          ? 'From its name and what it says about itself'
          : null,
      trailing: picked == kind ? Icon(LucideIcons.check, color: pal.ac) : null,
      onTap: () {
        store.set(d.macText, kind);
        Navigator.pop(sheet);
      },
    );
    ksSheet<void>(
      context,
      (sheet) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Text('What is ${nameOf(d)}?', style: KeystoneType.sheetTitle(pal.tx)),
          const SizedBox(height: 8),
          choice(sheet, null),
          for (final k in DeviceKind.values) choice(sheet, k),
        ],
      ),
    );
  }

  void _why() {
    final pal = context.ks;
    ksSheet<void>(
      context,
      (_) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Why the signal is weak',
              style: KeystoneType.sheetTitle(pal.tx),
            ),
            const SizedBox(height: 10),
            Text(
              'The device is far from the router, or walls and appliances '
              'are in the way. Moving either closer, or keeping the router '
              'up high and out in the open, usually helps.',
              style: KeystoneType.body(pal.tx2),
            ),
          ],
        ),
      ),
    );
  }
}
