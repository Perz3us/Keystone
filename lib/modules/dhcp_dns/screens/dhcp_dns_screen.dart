// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/services_system/screens/services_system_screen.dart'
    show waitingRows;
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart'
    show parseMac;
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_screen.dart';
import 'package:keystone/widgets/static_lease_form.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import '../dhcp_models.dart';
import '../dhcp_provider.dart';

class DhcpDnsScreen extends ConsumerWidget {
  const DhcpDnsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(activeRouterIdProvider);
    final st = ref.watch(dhcpProvider(id));
    final notifier = ref.read(dhcpProvider(id).notifier);
    final byMac = {for (final d in st.devices) ?parseMac(d.mac ?? ''): d};

    Future<void> restart() async {
      if (!await ksConfirm(
        context,
        title: 'Restart the address service?',
        body:
            'Names stop working for a second or two. Devices keep their '
            'addresses.',
        action: 'Restart',
      )) {
        return;
      }
      final words = await notifier.restart();
      if (context.mounted) ksSay(context, words);
    }

    void fixed({FixedAddress? existing}) => ksFormRoute<void>(
      context,
      StaticLeaseForm(
        macAddress: existing?.mac,
        presetIp: existing?.ip,
        presetName: existing?.name,
        editing: existing,
      ),
    );

    void lease(GivenAddress l) {
      final d = byMac[l.mac];
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DeviceScreen(mac: l.mac, fallback: d),
        ),
      );
    }

    return VisibleWhile(
      screen: 'module:services',
      child: DhcpDnsView(
        overview: st,
        nameFor: (mac) {
          final d = byMac[parseMac(mac)];
          return d == null ? null : nameOf(d);
        },
        restarting: st.restarting,
        onRefresh: notifier.refresh,
        onRestart: restart,
        onAddFixed: () => fixed(),
        onFixed: (m) => fixed(existing: m),
        onLease: lease,
      ),
    );
  }
}

class DhcpDnsView extends StatelessWidget {
  const DhcpDnsView({
    super.key,
    required this.overview,
    this.nameFor,
    this.restarting = false,
    this.onRefresh,
    this.onRestart,
    this.onAddFixed,
    this.onFixed,
    this.onLease,
  });

  final DhcpState overview;

  final String? Function(String mac)? nameFor;
  final bool restarting;
  final Future<void> Function()? onRefresh;
  final VoidCallback? onRestart;
  final VoidCallback? onAddFixed;
  final ValueChanged<FixedAddress>? onFixed;
  final ValueChanged<GivenAddress>? onLease;

  String _name(String mac, String hostname) {
    final n = nameFor?.call(mac);
    if (n != null && n.isNotEmpty) return n;
    return hostname.isEmpty || hostname == '*' ? mac : hostname;
  }

  @override
  Widget build(BuildContext context) {
    final o = overview;
    final c = o.dns;
    return KsPage(
      title: 'Addresses and DNS',
      subtitle: 'How devices get an address, and who looks up names',
      onRefresh: onRefresh,
      children:
          waitingRows(o.loading, o.error) ??
          [
            const KsSection('Names'),
            KsRow(title: 'Looked up by', subtitle: o.lookedUpBy),
            if (o.endpoint?.isNotEmpty ?? false)
              KsRow(title: 'Encrypted through', subtitle: o.endpoint),
            if (c.domain.isNotEmpty)
              KsRow(title: 'Home names end in', subtitle: '.${c.domain}'),
            KsRow(
              title: 'Protection from rebinding',
              subtitle: c.rebind
                  ? 'On: websites can\'t point names at your home network'
                  : 'Off',
            ),
            KsRow(
              title: restarting
                  ? 'Restarting the address service…'
                  : 'Restart the address service',
              subtitle: 'Try this when names stop working',
              onTap: restarting ? null : onRestart,
            ),
            KsSection(
              'Fixed addresses',
              trailing: onAddFixed == null
                  ? null
                  : TextButton(onPressed: onAddFixed, child: const Text('Add')),
            ),
            if (o.fixed.isEmpty)
              const KsNote(
                'No device has a fixed address. Give one from the device\'s '
                'page, or tap Add.',
              )
            else
              for (final m in o.fixed)
                KsRow(
                  title: _name(m.mac, m.name),
                  subtitle: '${m.ip} · ${m.mac}',
                  onTap: onFixed == null ? null : () => onFixed!(m),
                ),
            KsSection('Given out now · ${o.given.length}'),
            if (o.given.isEmpty)
              const KsNote('No device has asked for an address yet.')
            else
              for (final l in o.given)
                KsRow(
                  title: _name(l.mac, l.name),
                  subtitle: '${l.ip} · ${endsWords(l.secondsLeft)}',
                  onTap: onLease == null ? null : () => onLease!(l),
                ),
          ],
    );
  }
}
