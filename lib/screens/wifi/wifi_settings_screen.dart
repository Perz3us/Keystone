import 'package:flutter/material.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/modules/wireless_management/screens/guest_wifi_management_screen.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart';
import 'package:keystone/modules/wireless_management/widgets/network_form.dart';
import 'package:keystone/modules/wireless_management/widgets/radio_form.dart';
import 'package:keystone/modules/wireless_management/widgets/wireless_rollback_banner.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/wifi/wifi_settings_view.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';
import 'package:keystone/screens/wifi/wifi_tab.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

export 'package:keystone/screens/wifi/wifi_settings_view.dart';
export 'package:keystone/screens/wifi/wifi_tab.dart' show shareNetwork;

class WifiSettingsScreen extends ConsumerStatefulWidget {
  const WifiSettingsScreen({super.key});

  @override
  ConsumerState<WifiSettingsScreen> createState() => _WifiSettingsState();
}

class _WifiSettingsState extends ConsumerState<WifiSettingsScreen> {
  final Set<String> _busy = {};
  final Map<String, bool> _override = {};
  final Set<String> _removed = {};
  Reply<WifiData>? _seen;

  Future<void> _refresh(String? id) async {
    try {
      await ref.read(wifiProvider(id).notifier).refresh();
    } catch (_) {}
  }

  Future<void> _toggle(
    String? id,
    WifiData? data,
    WifiNetwork net,
    bool on,
  ) async {
    final name = net.ssid ?? '';
    var direct = false;
    if (!on) {
      final n = net.stations ?? 0;
      final ok = await ksConfirm(
        context,
        title: 'Turn off $name?',
        body: n == 0
            ? 'Nothing is using it right now.'
            : '$n ${n == 1 ? 'device' : 'devices'} will lose Wi-Fi, maybe '
                  'this phone too.',
        action: 'Turn off',
      );
      if (!ok || !mounted) return;
      final (devices, phone) = await locatePhone(ref, id);
      direct = phoneOn(phone, devices, data, net);
    }
    final slot = net.id!;
    final messenger = ScaffoldMessenger.of(context);
    final reviewer = ref.read(reviewerProvider);
    final reload = ref.read(wifiProvider(id).notifier);
    final writer = WifiWriter.of(ref);
    setState(() => _busy.add(slot));
    try {
      final result = await writer.setNetworkDisabled(
        slot,
        !on,
        what: name,
        direct: direct,
      );
      if (reviewer && mounted) _override[slot] = on;
      final text = applyText(result, direct: direct);
      if (text != null) say(messenger, text);
    } catch (_) {
      say(messenger, "The router didn't take that. Nothing was changed.");
    } finally {
      if (mounted) setState(() => _busy.remove(slot));
      if (!reviewer) {
        try {
          await reload.refresh();
        } catch (_) {}
      }
    }
  }

  Future<void> _remove(String? id, WifiData? data, WifiNetwork net) async {
    final name = net.ssid ?? '';
    final ok = await ksConfirm(
      context,
      title: 'Remove $name?',
      body:
          'Devices on it lose Wi-Fi. The router forgets its name and '
          'password.',
      action: 'Remove',
      danger: true,
    );
    if (!ok || !mounted) return;
    final (devices, phone) = await locatePhone(ref, id);
    final direct = phoneOn(phone, devices, data, net);
    final slot = net.id!;
    final messenger = ScaffoldMessenger.of(context);
    final reviewer = ref.read(reviewerProvider);
    final reload = ref.read(wifiProvider(id).notifier);
    final writer = WifiWriter.of(ref);
    setState(() => _busy.add(slot));
    try {
      final result = await writer.removeNetwork(
        slot,
        what: name,
        direct: direct,
      );
      if (reviewer && mounted) _removed.add(slot);
      final text = applyText(result, direct: direct);
      if (text != null) say(messenger, text);
    } catch (_) {
      say(messenger, "The router didn't remove it. Nothing was changed.");
    } finally {
      if (mounted) setState(() => _busy.remove(slot));
      if (!reviewer) {
        try {
          await reload.refresh();
        } catch (_) {}
      }
    }
  }

  void _open(Widget screen) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => screen));

  String _line(WifiData? data, WifiNetwork n, bool guest) {
    final devices = n.stations ?? 0;
    return [
      bandLabel(radioOf(data, n.radio)),
      securityWord(securityOf(n.encryption)),
      devices == 0
          ? 'no devices'
          : (devices == 1 ? '1 device' : '$devices devices'),
      if (n.hidden == true) 'hidden',
      if (guest) 'guest',
    ].join(' · ');
  }

  @override
  Widget build(final BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    final async = ref.watch(wifiProvider(id));
    final session = ref.watch(sessionProvider).valueOrNull;
    final apply = ref.watch(wifiApplyProvider(id));
    final reply = async.valueOrNull;
    if (!identical(reply, _seen)) {
      _seen = reply;
      _override.clear();
      _removed.clear();
    }
    final data = reply?.data;
    const custom = <String>{};
    const excluded = <String>{};
    final aps = apsOf(data);
    final load = wifiLoadOf(async, session);
    final stale =
        reply != null && (reply.origin == Origin.cache || async.hasError);
    final canEdit = canEditWifi(ref.watch(accessProvider).valueOrNull);
    WifiNetwork? find(String rowId) {
      for (final n in aps) {
        if (n.id == rowId) return n;
      }
      return null;
    }

    final age = reply == null
        ? 0
        : DateTime.now().difference(reply.at).inSeconds.clamp(0, 1 << 30);
    return VisibleWhile(
      screen: 'wifi',
      child: WifiSettingsView(
        canEdit: canEdit,
        loading: load.loading,
        failed: load.failed,
        note: stale ? 'Updated ${onlineFor(age)} ago.' : null,
        banner: WirelessRollbackBanner(canEdit: canEdit),
        pending: {..._busy, ...apply.ids},
        networks: [
          for (final n in aps)
            if (n.id != null && !_removed.contains(n.id))
              WifiNetworkRow(
                id: n.id!,
                name: (n.ssid ?? '').isEmpty ? '(no name)' : n.ssid!,
                line: _line(data, n, isGuest(n, custom, excluded)),
                enabled: _override[n.id] ?? isEnabled(data, n),
                devices: n.stations ?? 0,
              ),
        ],
        radios: [
          for (final r in data?.radios ?? const <WifiRadio>[])
            if (r.id != null)
              WifiRadioRow(
                id: r.id!,
                label: bandLabel(r),
                line: r.disabled == true ? 'Off' : radioLine(r),
              ),
        ],
        onNetwork: (row) => ksFormRoute<bool>(
          context,
          NetworkForm(mode: NetworkFormMode.edit, networkId: row.id),
        ),
        onToggle: (row, on) {
          final net = find(row.id);
          if (net != null) _toggle(id, data, net, on);
        },
        onAction: (row, action) {
          final net = find(row.id);
          if (net == null) return;
          switch (action) {
            case WifiNetworkAction.share:
              shareNetwork(context, ref, row.id);
            case WifiNetworkAction.remove:
              _remove(id, data, net);
          }
        },
        onAddNetwork: () => ksFormRoute<bool>(
          context,
          NetworkForm(
            mode: NetworkFormMode.add,
            radio: data?.radios.firstOrNull?.id,
          ),
        ),
        onRadio: (row) =>
            ksFormRoute<bool>(context, RadioForm(radioId: row.id)),
        onAccess: () => _open(const WifiAccessControlScreen()),
        onGuest: () => _open(const GuestWifiManagementScreen()),
        onRefresh: () => _refresh(id),
        onTryAgain: () => _refresh(id),
      ),
    );
  }
}
