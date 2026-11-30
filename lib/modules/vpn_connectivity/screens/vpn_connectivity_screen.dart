// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/noobwrt/passwall/passwall_module.dart';
import 'package:keystone/screens/network/network_screen.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/services_system/screens/services_system_screen.dart'
    show waitingRows;

import '../vpn_models.dart';
import '../vpn_provider.dart';

class VpnView extends StatelessWidget {
  const VpnView({
    super.key,
    required this.items,
    required this.onToggle,
    required this.onOpen,
    this.pending = const {},
    this.top = const [],
  });

  final List<VpnItem> items;
  final void Function(VpnItem, bool) onToggle;
  final ValueChanged<VpnItem> onOpen;
  final Set<String> pending;

  final List<Widget> top;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...top,
        for (final i in items)
          i.on == null
              ? KsRow(
                  leading: Icon(_icons[i.kind]),
                  title: i.title,
                  subtitle: i.line,
                  onTap: () => onOpen(i),
                )
              : KsSwitchRow(
                  leading: Icon(_icons[i.kind]),
                  title: i.title,
                  subtitle: i.line,
                  value: i.on!,
                  busy: pending.contains(i.key),
                  onChanged: (v) => onToggle(i, v),
                ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'No other VPN is set up on this router. WireGuard, OpenVPN, '
              'Tailscale, NextDNS and Cloudflare Tunnel show up here once '
              'they are installed and set up.',
              style: KeystoneType.body(ks.mu),
            ),
          ),
      ],
    );
  }
}

const _icons = {
  VpnKind.wireguard: LucideIcons.shieldCheck,
  VpnKind.openvpn: LucideIcons.lock,
  VpnKind.tailscale: LucideIcons.waypoints,
  VpnKind.nextdns: LucideIcons.globe,
  VpnKind.cloudflared: LucideIcons.cloud,
};

class VpnConnectivityScreen extends ConsumerWidget {
  const VpnConnectivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(activeRouterIdProvider);
    final st = ref.watch(vpnProvider(id));
    final notifier = ref.read(vpnProvider(id).notifier);

    Future<void> toggle(VpnItem i, bool on) async {
      if (!on) {
        final ok = await ksConfirm(
          context,
          title: 'Turn off ${i.title}?',
          body: i.kind == VpnKind.nextdns
              ? 'Names go back to the normal lookup service, unfiltered.'
              : 'Anything that goes through it stops until you turn it back on.',
          action: 'Turn off',
          danger: true,
        );
        if (!ok || !context.mounted) return;
      }
      final good = await notifier.toggle(i, on);
      if (!good && context.mounted) {
        ksSay(context, "The router didn't take that. Nothing was changed.");
      }
    }

    final passwall = [
      for (final k in PasswallKind.all) PasswallVpnCard(kind: k),
    ];
    return VisibleWhile(
      screen: 'module:vpn',
      child: KsPage(
        title: 'VPN',
        subtitle: 'Tunnels and private name lookups on this router',
        onRefresh: notifier.refresh,
        children: [
          if (waitingRows(st.loading, st.error) case final wait?) ...[
            ...passwall,
            ...wait,
          ] else
            VpnView(
              items: st.items,
              pending: st.pending,
              top: passwall,
              onToggle: toggle,
              onOpen: (i) => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ConnectionScreen(name: i.id),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
