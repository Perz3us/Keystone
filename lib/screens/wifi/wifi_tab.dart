import 'dart:async';

import 'package:keystone/core/access.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/modules/wireless_management/screens/guest_wifi_management_screen.dart';
import 'package:keystone/modules/wireless_management/widgets/network_form.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/routers/routers_sheet.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/screens/wifi/share_wifi_sheet.dart';
import 'package:keystone/screens/wifi/wifi_info.dart';
import 'package:keystone/screens/wifi/wifi_settings_screen.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/screens/wifi/wifi_view.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const _notTaken = "The router didn't take that. Nothing was changed.";

Future<void> shareWifi(BuildContext context, WidgetRef ref) async {
  final id = ref.read(activeRouterIdProvider);
  final data = await currentWifi(ref, id);
  const custom = <String>{};
  const excluded = <String>{};
  final home = homeAp(data, custom, excluded);
  if (home == null || !context.mounted) return;
  final guest = guestAp(data, custom, excluded);
  final writer = WifiWriter.of(ref);
  final keys = await Future.wait([
    needsPassword(securityOf(home.encryption)) && home.id != null
        ? writer.key(home.id!)
        : Future<String?>.value(),
    guest != null &&
            guest.id != null &&
            needsPassword(securityOf(guest.encryption))
        ? writer.key(guest.id!)
        : Future<String?>.value(),
  ]);
  if (!context.mounted) return;
  await showShareWifi(
    context,
    home: homeNet(data, custom, excluded, key: keys[0])!,
    guest: guestNet(data, custom, excluded, key: keys[1]),
  );
}

Future<void> shareNetwork(
  BuildContext context,
  WidgetRef ref,
  String networkId,
) async {
  final id = ref.read(activeRouterIdProvider);
  final data = await currentWifi(ref, id);
  WifiNetwork? net;
  for (final n in data?.networks ?? const <WifiNetwork>[]) {
    if (n.id == networkId) net = n;
  }
  if (net == null || !context.mounted) return;
  final key = needsPassword(securityOf(net.encryption))
      ? await WifiWriter.of(ref).key(networkId)
      : null;
  if (!context.mounted) return;
  await showShareWifi(
    context,
    home: netOf(data, net, key: key, devices: net.stations ?? 0),
  );
}

class WifiTab extends ConsumerStatefulWidget {
  const WifiTab({super.key});

  @override
  ConsumerState<WifiTab> createState() => _WifiTabState();
}

class _WifiTabState extends ConsumerState<WifiTab> {
  String? _owner;
  final Map<String, String?> _keys = {};
  final Set<String> _asked = {};
  final Set<String> _busy = {};
  final Map<String, bool> _override = {};
  Reply<WifiData>? _seen;

  void _reset(String? id) {
    _owner = id;
    _keys.clear();
    _asked.clear();
    _busy.clear();
    _override.clear();
    _seen = null;
  }

  void _wantKey(String? id, WifiNetwork? net) {
    final section = net?.id;
    if (section == null || !needsPassword(securityOf(net!.encryption))) return;
    final slot = '$id/$section';
    if (!_asked.add(slot)) return;
    unawaited(_fetchKey(id, section, slot));
  }

  Future<void> _fetchKey(String? id, String section, String slot) async {
    String? key;
    try {
      key = await WifiWriter.of(ref).key(section);
    } catch (_) {}
    if (mounted && _owner == id) setState(() => _keys[slot] = key);
  }

  Future<void> _refresh(String? id) async {
    try {
      await ref.read(wifiProvider(id).notifier).refresh();
    } catch (_) {}
  }

  Future<void> _write(
    String? id,
    String slot,
    Future<ApplyResult> Function(WifiWriter w) go, {
    bool? value,
    bool direct = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final reviewer = ref.read(reviewerProvider);
    final reload = ref.read(wifiProvider(id).notifier);
    final writer = WifiWriter.of(ref);
    setState(() => _busy.add(slot));
    try {
      final result = await go(writer);
      if (reviewer && value != null && mounted) _override[slot] = value;
      final text = applyText(result, direct: direct);
      if (text != null) say(messenger, text);
    } catch (_) {
      say(messenger, _notTaken);
    } finally {
      if (mounted) setState(() => _busy.remove(slot));
      if (!reviewer) {
        try {
          await reload.refresh();
        } catch (_) {}
      }
    }
  }

  Future<void> _edit(String? id, WifiNetwork? net) async {
    final section = net?.id;
    if (section == null) return;
    final saved = await ksFormRoute<bool>(
      context,
      NetworkForm(mode: NetworkFormMode.edit, networkId: section),
    );
    if (saved == true && mounted) {
      setState(() {
        _keys.remove('$id/$section');
        _asked.remove('$id/$section');
      });
    }
  }

  Future<void> _band(
    String? id,
    WifiBand band,
    bool on,
    WifiData? data,
    Set<String> custom,
    Set<String> excluded,
  ) async {
    var direct = false;
    if (!on) {
      final ok = await askTurnOff(
        context,
        title: 'Turn off ${band.label}?',
        body: offWarning(band.label, band.devices),
      );
      if (!ok || !mounted) return;
      final (devices, phone) = await locatePhone(ref, id);
      direct = phoneOnRadio(phone, devices, data, band.radio);
    }
    await _write(
      id,
      band.radio,
      (w) =>
          w.setRadioDisabled(band.radio, !on, what: band.label, direct: direct),
      value: on,
      direct: direct,
    );
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (!mounted) return;
    setState(() {
      _keys.clear();
      _asked.clear();
    });
  }

  @override
  Widget build(final BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    if (id != _owner) _reset(id);
    final async = ref.watch(wifiProvider(id));
    final session = ref.watch(sessionProvider).valueOrNull;
    final apply = ref.watch(wifiApplyProvider(id));
    final reply = async.valueOrNull;
    if (!identical(reply, _seen)) {
      _seen = reply;
      _override.clear();
    }
    final data = reply?.data;
    const custom = <String>{};
    const excluded = <String>{};
    final homeNetwork = homeAp(data, custom, excluded);
    final guestNetwork = guestAp(data, custom, excluded);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _owner != id || data == null) return;
      _wantKey(id, homeNetwork);
      _wantKey(id, guestNetwork);
    });
    final load = wifiLoadOf(async, session);
    final stale =
        reply != null && (reply.origin == Origin.cache || async.hasError);
    final note = stale
        ? 'Updated ${onlineFor(DateTime.now().difference(reply.at).inSeconds.clamp(0, 1 << 30))} ago.'
        : null;
    final bands = [
      for (final b in bandsOf(data, custom, excluded))
        WifiBand(
          radio: b.radio,
          label: b.label,
          on: _override[b.radio] ?? b.on,
          devices: b.devices,
        ),
    ];
    final homeKey = _keys['$id/${homeNetwork?.id}'];
    final home = homeNet(data, custom, excluded, key: homeKey);
    final guestKey = _keys['$id/${guestNetwork?.id}'];
    final guest = guestNet(data, custom, excluded, key: guestKey);
    final canEdit = canEditWifi(ref.watch(accessProvider).valueOrNull);
    final pending = {..._busy, ...apply.ids};
    return VisibleWhile(
      screen: 'wifi',
      tab: 3,
      child: WifiView(
        routerName: targetDisplayName(ref.watch(shownRouterProvider)),
        home: home,
        bands: bands,
        guest: guest,
        loading: load.loading,
        failed: load.failed,
        canEdit: canEdit,
        note: note,
        pending: pending,
        onRouterMenu: () => showRoutersSheet(context),
        onSettings: () => ref.read(activeTabProvider.notifier).set(4),
        onEditName: homeNetwork?.id == null
            ? null
            : () => _edit(id, homeNetwork),
        onEditPassword: homeNetwork?.id == null
            ? null
            : () => _edit(id, homeNetwork),
        onBand: (band, on) => _band(id, band, on, data, custom, excluded),
        onSetUpGuest: () => _open(const GuestWifiManagementScreen()),
        onShare: () => shareWifi(context, ref),
        onMoreOptions: () => _open(const WifiSettingsScreen()),
        onRefresh: () => _refresh(id),
        onTryAgain: () => _refresh(id),
      ),
    );
  }
}
