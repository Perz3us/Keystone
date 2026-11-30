// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/read.dart';

import 'vpn_models.dart';

typedef Configs = Map<String, Map<String, UciSection>>;

const extraConfigs = ['nextdns', 'cloudflared'];

bool _on(String? v) => const {'1', 'true', 'yes', 'on'}.contains(v);

Map<String, UciSection>? _config(ModuleData? d, Configs extra, String name) =>
    d?.configs[name] ?? extra[name];

bool? _service(ModuleData? d, String name) =>
    readBool(readMap(d?.status['services'])?[name]);

List<String> missingConfigs(ModuleData d) => [
  for (final c in extraConfigs)
    if (!d.configs.containsKey(c)) c,
];

VpnData parseVpn(ModuleData? d, NetworkData? net, [Configs extra = const {}]) {
  return VpnData(
    wireguard: _wireguard(d, net),
    openvpn: _openvpn(d),
    tailscale: _tailscale(d),
    nextdns: _nextdns(d, extra),
    cloudflared: _cloudflared(d, extra),
  );
}

List<WgLink> _wireguard(ModuleData? d, NetworkData? net) {
  final peers = <String, int>{};
  final dump = d?.status['wireguard'];
  if (dump is List) {
    for (final p in dump) {
      final iface = readString(readMap(p)?['interface']);
      if (iface != null) peers[iface] = (peers[iface] ?? 0) + 1;
    }
  }
  final up = {
    for (final i in net?.interfaces ?? const <NetInterface>[])
      if (i.name != null) i.name!: i.up ?? false,
  };
  final names = <String>[
    for (final e in (d?.configs['network'] ?? const {}).entries)
      if (e.value.type == 'interface' && e.value.option('proto') == 'wireguard')
        e.key,
    for (final i in net?.interfaces ?? const <NetInterface>[])
      if (i.proto == 'wireguard' && i.name != null) i.name!,
  ];
  return [
    for (final name in names.toSet())
      WgLink(name: name, up: up[name] ?? false, peers: peers[name] ?? 0),
  ];
}

List<OvpnLink> _openvpn(ModuleData? d) {
  final status = readMap(d?.status['openvpn']);
  final instances = status?['instances'] is List
      ? readStrings(status!['instances']).toSet()
      : null;
  final serviceUp = readBool(status?['running']) ?? false;
  final out = <OvpnLink>[];
  for (final e in (d?.configs['openvpn'] ?? const {}).entries) {
    if (e.value.type != 'openvpn') continue;
    final enabled =
        e.value.option('enabled') != '0' && e.value.option('disabled') != '1';
    out.add(
      OvpnLink(
        name: e.key,
        enabled: enabled,
        running: instances?.contains(e.key) ?? (enabled && serviceUp),
      ),
    );
  }
  return out;
}

TailscaleLink _tailscale(ModuleData? d) {
  final config = d?.configs['tailscale'];
  final status = readMap(d?.status['tailscale']);
  final service = _service(d, 'tailscale');
  if (config == null && status == null && service == null) {
    return const TailscaleLink();
  }
  final section = config == null
      ? null
      : config.containsKey('settings')
      ? 'settings'
      : config.keys.firstOrNull;
  final state = readString(status?['backend_state']) ?? '';
  final ips = readStrings(status?['ips']);
  final node =
      readString(status?['host_name']) ??
      config?[section]?.option('hostname') ??
      '';
  return TailscaleLink(
    configured: true,
    running: state == 'Running' || service == true,
    node: node,
    ip:
        ips.where((ip) => !ip.contains(':')).firstOrNull ??
        ips.firstOrNull ??
        '',
    state: state,
    peers: readInt(status?['peers']) ?? 0,
    section: section,
  );
}

DaemonLink _nextdns(ModuleData? d, Configs extra) {
  final config = _config(d, extra, 'nextdns');
  if (config == null || config.isEmpty) return const DaemonLink();
  final section = config.containsKey('main') ? 'main' : config.keys.first;
  final s = config[section]!;
  final enabled = _on(s.option('enabled'));
  return DaemonLink(
    configured: true,
    enabled: enabled,
    running: _service(d, 'nextdns') ?? enabled,
    label: s.list('profile').firstOrNull ?? s.option('profile_id') ?? '',
    section: section,
  );
}

DaemonLink _cloudflared(ModuleData? d, Configs extra) {
  final config = _config(d, extra, 'cloudflared');
  if (config == null || config.isEmpty) return const DaemonLink();
  final section = config.containsKey('main') ? 'main' : config.keys.first;
  final enabled = config.values.any(
    (s) => _on(s.option('enabled')) || _on(s.option('enable')),
  );
  final label = config.values
      .map((s) => s.option('tunnel_name') ?? s.option('name') ?? '')
      .where((n) => n.isNotEmpty)
      .firstOrNull;
  return DaemonLink(
    configured: true,
    enabled: enabled,
    running: _service(d, 'cloudflared') ?? enabled,
    label: label ?? '',
    section: section,
  );
}
