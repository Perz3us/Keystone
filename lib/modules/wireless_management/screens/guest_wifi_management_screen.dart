import 'package:flutter/material.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/parental_controls/parental_provider.dart';
import 'package:keystone/modules/wireless_management/widgets/network_form.dart';
import 'package:keystone/modules/wireless_management/widgets/wireless_rollback_banner.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/screens/devices/device_info.dart';
import 'package:keystone/screens/devices/device_screen.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';
import 'package:keystone/screens/wifi/wifi_tab.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class GuestNet {
  const GuestNet({
    required this.id,
    required this.name,
    required this.line,
    required this.enabled,
    this.guests = 0,
  });

  final String id;
  final String name;
  final String line;
  final bool enabled;
  final int guests;
}

class GuestOnline {
  const GuestOnline({
    required this.mac,
    required this.name,
    required this.line,
    this.paused = false,
  });

  final String mac;
  final String name;
  final String line;
  final bool paused;
}

class GuestWifiView extends StatelessWidget {
  const GuestWifiView({
    super.key,
    this.nets = const [],
    this.online = const [],
    this.canEdit = true,
    this.loading = false,
    this.failed = false,
    this.onTryAgain,
    this.banner,
    this.pending = const {},
    this.busyMacs = const {},
    this.onNet,
    this.onToggle,
    this.onShare,
    this.onSetUp,
    this.onOpen,
    this.onPause,
    this.onRefresh,
  });

  final List<GuestNet> nets;
  final List<GuestOnline> online;
  final bool canEdit;
  final bool loading;
  final bool failed;
  final VoidCallback? onTryAgain;
  final Widget? banner;
  final Set<String> pending;
  final Set<String> busyMacs;
  final ValueChanged<GuestNet>? onNet;
  final void Function(GuestNet net, bool on)? onToggle;
  final VoidCallback? onShare;
  final VoidCallback? onSetUp;
  final ValueChanged<GuestOnline>? onOpen;
  final ValueChanged<GuestOnline>? onPause;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(final BuildContext context) {
    final ks = context.ks;
    final anyOn = nets.any((n) => n.enabled);
    return KsPage(
      title: 'Guest Wi-Fi',
      subtitle: "Visitors get internet but can't see your devices",
      onRefresh: onRefresh,
      children: [
        ?banner,
        if (nets.isEmpty && loading)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              'Reading the Wi-Fi settings…',
              style: KeystoneType.body(ks.mu),
            ),
          )
        else if (nets.isEmpty && failed)
          KsNote(
            "Couldn't read the Wi-Fi settings.",
            action: 'Try again',
            onAction: onTryAgain,
          )
        else if (nets.isEmpty) ...[
          const KsNote(
            "There's no guest network yet. Visitors would get their own "
            "Wi-Fi name and password, and couldn't see your devices.",
          ),
          if (canEdit)
            FilledButton(
              onPressed: onSetUp,
              child: const Text('Set up guest Wi-Fi'),
            )
          else
            const KsNote(
              "This sign-in can't change Wi-Fi. Sign in as root to set it up.",
            ),
        ] else ...[
          const KsSection('Guest networks'),
          for (final net in nets)
            KsRow(
              title: net.name,
              subtitle: net.line,
              chevron: false,
              onTap: onNet == null ? null : () => onNet!(net),
              trailing: pending.contains(net.id)
                  ? const Busy()
                  : Switch(
                      value: net.enabled,
                      onChanged: canEdit && onToggle != null
                          ? (on) => onToggle!(net, on)
                          : null,
                    ),
            ),
          gap(16),
          FilledButton.icon(
            onPressed: anyOn ? onShare : null,
            icon: const Icon(LucideIcons.qrCode, size: 20),
            label: const Text('Share guest Wi-Fi'),
          ),
          if (!anyOn)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Turn a guest network on to share it.',
                style: KeystoneType.caption(ks.mu),
              ),
            ),
          KsSection('Guests online · ${online.length}'),
          if (online.isEmpty)
            const KsNote('Nobody is on guest Wi-Fi right now.')
          else
            for (final g in online)
              KsRow(
                title: g.name,
                subtitle: g.line,
                chevron: false,
                onTap: onOpen == null ? null : () => onOpen!(g),
                trailing: busyMacs.contains(g.mac)
                    ? const Busy()
                    : TextButton(
                        onPressed: onPause == null ? null : () => onPause!(g),
                        child: Text(g.paused ? 'Resume' : 'Pause'),
                      ),
              ),
          if (canEdit)
            KsRow(
              title: 'Add another guest network',
              subtitle: 'For example one on each band',
              onTap: onSetUp,
            ),
          gap(16),
          Text(
            "Guests get the internet only. They can't reach your devices, "
            "this router's settings, or each other.",
            style: KeystoneType.caption(ks.mu),
          ),
        ],
      ],
    );
  }
}

class GuestWifiManagementScreen extends ConsumerStatefulWidget {
  const GuestWifiManagementScreen({super.key});

  @override
  ConsumerState<GuestWifiManagementScreen> createState() => _GuestState();
}

class _GuestState extends ConsumerState<GuestWifiManagementScreen> {
  final Set<String> _busy = {};
  final Set<String> _busyMacs = {};
  final Map<String, bool> _override = {};
  Object? _seen;

  Future<void> _refresh(String? id) {
    final wifi = ref.read(wifiProvider(id).notifier);
    final devices = ref.read(devicesProvider(id).notifier);
    return _reload(wifi.refresh, devices.refresh);
  }

  Future<void> _reload(
    Future<void> Function() wifi,
    Future<void> Function() devices,
  ) async {
    Future<void> quiet(Future<void> Function() run) async {
      try {
        await run();
      } catch (_) {}
    }

    await Future.wait([quiet(wifi), quiet(devices)]);
  }

  Future<void> _toggle(
    String? id,
    WifiData? data,
    DevicesData? devices,
    WifiNetwork net,
    bool on,
  ) async {
    final name = net.ssid ?? '';
    var direct = false;
    if (!on) {
      final n = stationsOf(devices, data, net).length;
      if (n > 0) {
        final ok = await ksConfirm(
          context,
          title: 'Turn off $name?',
          body: '$n ${n == 1 ? 'guest' : 'guests'} will lose Wi-Fi.',
          action: 'Turn off',
          danger: true,
        );
        if (!ok || !mounted) return;
      }
      final (fresh, phone) = await locatePhone(ref, id);
      direct = phoneOn(phone, fresh, data, net);
    }
    final slot = net.id!;
    final messenger = ScaffoldMessenger.of(context);
    final reviewer = ref.read(reviewerProvider);
    final wifi = ref.read(wifiProvider(id).notifier);
    final devs = ref.read(devicesProvider(id).notifier);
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
      if (!reviewer) await _reload(wifi.refresh, devs.refresh);
    }
  }

  Future<void> _pause(String? id, GuestOnline g) async {
    if (g.paused && parentalHolds(ref, g.mac)) {
      ksSay(context, heldText);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final controls = ref.read(deviceControlsProvider(id).notifier);
    final devs = ref.read(devicesProvider(id).notifier);
    setState(() => _busyMacs.add(g.mac));
    try {
      if (!await controls.pause(g.mac, pause: !g.paused)) {
        say(messenger, "The router didn't take that. Nothing was changed.");
      }
    } finally {
      if (mounted) setState(() => _busyMacs.remove(g.mac));
      try {
        await devs.refresh();
      } catch (_) {}
    }
  }

  String _netLine(WifiData? data, WifiNetwork n, int guests) => [
    bandLabel(radioOf(data, n.radio)),
    needsPassword(securityOf(n.encryption)) ? 'password' : 'no password',
    guests == 0 ? 'no guests' : (guests == 1 ? '1 guest' : '$guests guests'),
  ].join(' · ');

  @override
  Widget build(final BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    final wifiAsync = ref.watch(wifiProvider(id));
    final session = ref.watch(sessionProvider).valueOrNull;
    final load = wifiLoadOf(wifiAsync, session);
    final wifi = wifiAsync.valueOrNull;
    final devices = ref.watch(devicesProvider(id)).valueOrNull?.data;
    final apply = ref.watch(wifiApplyProvider(id));
    if (!identical(wifi, _seen)) {
      _seen = wifi;
      _override.clear();
    }
    final data = wifi?.data;
    const custom = <String>{};
    const excluded = <String>{};
    final guestNets = [
      for (final n in apsOf(data))
        if (n.id != null && isGuest(n, custom, excluded)) n,
    ];
    final canEdit = canEditWifi(ref.watch(accessProvider).valueOrNull);
    final online = <GuestOnline>[];
    for (final n in guestNets) {
      for (final d in stationsOf(devices, data, n)) {
        final mac = d.mac;
        if (mac == null) continue;
        final signal = signalWord(d.signal?.round());
        final base = [n.ssid ?? '', ?signal].join(' · ');
        online.add(
          GuestOnline(
            mac: mac,
            name: clientLabel(mac, hostname: d.name ?? d.hostname),
            line: d.paused == true ? 'Paused · $base' : base,
            paused: d.paused == true,
          ),
        );
      }
    }
    final nets = [
      for (final n in guestNets)
        GuestNet(
          id: n.id!,
          name: (n.ssid ?? '').isEmpty ? '(no name)' : n.ssid!,
          line: _netLine(data, n, stationsOf(devices, data, n).length),
          enabled: _override[n.id] ?? isEnabled(data, n),
          guests: stationsOf(devices, data, n).length,
        ),
    ];
    WifiNetwork? find(String netId) {
      for (final n in guestNets) {
        if (n.id == netId) return n;
      }
      return null;
    }

    return VisibleWhile(
      screen: 'wifi',
      child: VisibleWhile(
        screen: 'devices',
        child: GuestWifiView(
          nets: nets,
          online: online,
          canEdit: canEdit,
          loading: load.loading,
          failed: load.failed,
          onTryAgain: () => _refresh(id),
          banner: WirelessRollbackBanner(canEdit: canEdit),
          pending: {..._busy, ...apply.ids},
          busyMacs: _busyMacs,
          onNet: (net) => ksFormRoute<bool>(
            context,
            NetworkForm(mode: NetworkFormMode.edit, networkId: net.id),
          ),
          onToggle: (net, on) {
            final n = find(net.id);
            if (n != null) _toggle(id, data, devices, n, on);
          },
          onShare: () {
            for (final n in nets) {
              if (n.enabled) {
                shareNetwork(context, ref, n.id);
                return;
              }
            }
          },
          onSetUp: () => ksFormRoute<bool>(
            context,
            NetworkForm(
              mode: NetworkFormMode.guest,
              radio: data?.radios.firstOrNull?.id,
            ),
          ),
          onOpen: (g) => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => DeviceScreen(mac: g.mac)),
          ),
          onPause: (g) => _pause(id, g),
          onRefresh: () => _refresh(id),
        ),
      ),
    );
  }
}
