// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

import '../noob_rpc.dart';
import '../noob_widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class ToolsScreen extends ConsumerStatefulWidget {
  const ToolsScreen({super.key});

  @override
  ConsumerState<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends ConsumerState<ToolsScreen> {
  bool? _night;
  String? _nightWindow;
  bool _wol = false;
  List<Map<String, dynamic>> _leases = const [];
  bool _loading = true;

  Ubus get _bus => noobBus(ref);

  Future<String> _lanDevice() async {
    try {
      final reply = await ref.read(sourceProvider).network();
      final lan = reply.data?.interfaces
          .where((i) => i.name == 'lan')
          .firstOrNull;
      final device = lan?.device;
      return device == null || device.isEmpty ? 'br-lan' : device;
    } catch (_) {
      return 'br-lan';
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<T?> _try<T>(Future<T> f) async {
    try {
      return await f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final led = await _try(noobUciSections(_bus, 'ledstatus'));
    final wol = await _try(noobCall(_bus, 'luci.wol', 'stat'));
    final leases = await _try(noobCall(_bus, 'luci-rpc', 'getDHCPLeases'));
    if (!mounted) return;
    final ls = led?.where((s) => s['.name'] == 'settings').firstOrNull;
    setState(() {
      _night = ls == null ? null : ls['night_enabled'] == '1';
      _nightWindow = ls == null
          ? null
          : '${ls['night_start'] ?? '-'} to ${ls['night_end'] ?? '-'}';
      _wol = wol?['etherwake'] == true || wol?['wakeonlan'] == true;
      final l = leases?['dhcp_leases'];
      _leases = [
        if (l is List)
          for (final x in l)
            if (x is Map && x['macaddr'] != null) Map<String, dynamic>.from(x),
      ];
      _loading = false;
    });
  }

  Future<void> _do(Future<void> Function() f, String done) async {
    try {
      await f();
      if (mounted) ksSay(context, done);
    } catch (e) {
      if (mounted) ksSay(context, e.toString());
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const NoobPage(
        title: 'Router Tools',
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return NoobPage(
      title: 'Router Tools',
      onRefresh: _load,
      children: [
        if (_wol) _wolSection(),
        if (_night != null)
          NoobSection(
            title: 'Lights at night',
            icon: LucideIcons.moon,
            children: [
              KsSwitchRow(
                leading: const Icon(LucideIcons.moon),
                title: 'Turn the lights off at night',
                subtitle: _nightWindow,
                value: _night!,
                onChanged: (v) => _do(
                  () => noobWrite(
                    ref,
                    (bus) => noobCall(
                      bus,
                      'luci.aw1k-led',
                      v ? 'night_enable' : 'night_disable',
                    ),
                  ),
                  v ? 'Lights off at night' : 'Lights stay on',
                ),
              ),
            ],
          ),
        NoobSection(
          title: 'Memory',
          icon: LucideIcons.cpu,
          children: [
            KsRow(
              leading: const Icon(LucideIcons.memoryStick),
              title: 'Free up memory',
              subtitle: 'Clears cached files. Nothing you saved is lost.',
              onTap: () => _do(
                () => noobWrite(ref, (bus) async {
                  await noobCall(bus, 'file', 'exec', {'command': '/bin/sync'});
                  await noobCall(bus, 'file', 'exec', {
                    'command': '/sbin/sysctl',
                    'params': ['-w', 'vm.drop_caches=3'],
                  });
                }),
                'Memory freed',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _wolSection() {
    return NoobSection(
      title: 'Wake a device',
      icon: LucideIcons.power,
      children: [
        if (_leases.isEmpty)
          const KsNote('No devices have asked the router for an address.'),
        for (final l in _leases)
          KsRow(
            leading: const Icon(LucideIcons.monitorSmartphone),
            title: noobValue(l['hostname']) ?? l['macaddr'].toString(),
            subtitle: '${l['ipaddr'] ?? ''} · ${l['macaddr']}',
            trailing: TextButton(
              onPressed: () => _do(() async {
                final lan = await _lanDevice();
                await noobWrite(
                  ref,
                  (bus) => noobCall(bus, 'luci.wol', 'exec', {
                    'name': '/usr/bin/etherwake',
                    'args': ['-D', '-i', lan, l['macaddr'].toString()],
                  }),
                );
              }, 'Wake-up sent'),
              child: const Text('Wake'),
            ),
          ),
      ],
    );
  }
}
