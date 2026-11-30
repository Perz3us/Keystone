// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart'
    show parseMac;

import 'dhcp_models.dart';

const doConfigs = [
  'https-dns-proxy',
  'stubby',
  'smartdns',
  'nextdns',
  'cloudflared',
];

Map<String, UciSection> _sections(ModuleData? d, String config) =>
    d?.configs[config] ?? const {};

Sections? _raw(ModuleData? d, String config, Map<String, Sections> extra) {
  final c = d?.configs[config];
  if (c == null) return extra[config];
  return {for (final e in c.entries) e.key: e.value.options};
}

DnsSettings parseDns(ModuleData? d) {
  final dns = _sections(
    d,
    'dhcp',
  ).values.where((s) => s.type == 'dnsmasq').firstOrNull;
  if (dns == null) return const DnsSettings();
  return DnsSettings(
    servers: dns.list('server'),
    domain: dns.option('domain') ?? 'lan',
    rebind: dns.option('rebind_protection') == '1',
    dohBackup: dns.list('doh_backup_server'),
  );
}

List<String> macsOf(Object? value) => [
  for (final v in value is List ? value : [value ?? ''])
    for (final part in '$v'.split(RegExp(r'\s+')))
      if (part.isNotEmpty) part,
];

List<FixedAddress> parseFixed(ModuleData? d) {
  final out = <FixedAddress>[];
  for (final e in _sections(d, 'dhcp').entries) {
    final s = e.value;
    if (s.type != 'host') continue;
    final macs = macsOf(s.options['mac']);
    if (!macs.any((m) => parseMac(m) != null)) continue;
    final ip = s.option('ip') ?? '';
    final ip6 = s.list('ip6addr').join(' ');
    final duid = s.option('duid') ?? '';
    if (ipNumber(ip) == null && ip6.isEmpty && duid.isEmpty) continue;
    out.add(
      FixedAddress(
        section: e.key,
        macs: macs,
        ip: ip,
        ip6: ip6,
        duid: duid,
        name: s.option('name') ?? '',
        leasetime: s.option('leasetime') ?? '',
      ),
    );
  }
  return out;
}

Set<String> fixedMacs(List<FixedAddress> fixed) => {
  for (final f in fixed)
    for (final m in f.macs) ?parseMac(m),
};

int compareIp(String a, String b) {
  final x = ipNumber(a), y = ipNumber(b);
  if (x != null && y != null) return x.compareTo(y);
  if (x != null) return -1;
  if (y != null) return 1;
  return 0;
}

List<GivenAddress> parseGiven(
  List<Device> devices,
  List<FixedAddress> fixed,
  int now,
) {
  final held = fixedMacs(fixed);
  final out = <GivenAddress>[];
  for (final d in devices) {
    final mac = parseMac(d.mac ?? '');
    if (mac == null || held.contains(mac) || d.online != true) continue;
    final ip = d.ipv4 ?? '';
    final lease = d.lease;
    int? left;
    if (lease != null && lease.expires != null && lease.expires! > 0) {
      left = lease.expires! - now;
      if (left <= 0) left = 1;
    } else if (lease == null && ipNumber(ip) == null) {
      continue;
    }
    out.add(
      GivenAddress(
        mac: mac,
        ip: ip,
        name: d.hostname ?? d.name ?? '',
        secondsLeft: left,
      ),
    );
  }
  out.sort((a, b) {
    final byIp = compareIp(a.ip, b.ip);
    return byIp != 0 ? byIp : a.mac.compareTo(b.mac);
  });
  return out;
}

List<Subnet> parseSubnets(ModuleData? d, NetworkData? net) {
  final out = <Subnet>[];
  for (final s in _sections(d, 'dhcp').values) {
    if (s.type != 'dhcp' || s.option('ignore') == '1') continue;
    final name = s.option('interface');
    final iface = net?.interfaces.where((i) => i.name == name).firstOrNull;
    final addr = iface?.ipv4.firstOrNull;
    if (name == null || addr == null) continue;
    final parts = addr.split('/');
    out.add(
      Subnet(
        name: name,
        gateway: parts.first,
        prefix: parts.length > 1 ? int.tryParse(parts[1]) ?? 24 : 24,
        start: int.tryParse(s.option('start') ?? '') ?? 100,
        limit: int.tryParse(s.option('limit') ?? '') ?? 150,
      ),
    );
  }
  return out;
}

List<String> missingDoConfigs(ModuleData? d) => [
  for (final c in doConfigs)
    if (d != null && !d.configs.containsKey(c)) c,
];

({String? summary, String? endpoint}) summaryOf(
  ModuleData? d,
  NetworkData? net,
  Map<String, Sections> extra,
) {
  final dns = parseDns(d);
  return dnsSummary(
    servers: dns.servers,
    dohBackup: dns.dohBackup,
    httpsDnsProxy: _raw(d, 'https-dns-proxy', extra),
    stubby: _raw(d, 'stubby', extra),
    smartdns: _raw(d, 'smartdns', extra),
    nextdns: _raw(d, 'nextdns', extra),
    cloudflared: _raw(d, 'cloudflared', extra),
    wanDns: [
      for (final i in net?.interfaces ?? const <NetInterface>[])
        if ((i.name ?? '').contains('wan')) i.dns,
    ],
  );
}
