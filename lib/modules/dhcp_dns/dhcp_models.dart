// SPDX-License-Identifier: GPL-3.0-or-later

class DnsSettings {
  const DnsSettings({
    this.servers = const [],
    this.domain = 'lan',
    this.rebind = false,
    this.dohBackup = const [],
  });

  final List<String> servers;
  final String domain;
  final bool rebind;
  final List<String> dohBackup;
}

class FixedAddress {
  const FixedAddress({
    required this.section,
    required this.macs,
    this.ip = '',
    this.ip6 = '',
    this.duid = '',
    this.name = '',
    this.leasetime = '',
  });

  final String section;
  final List<String> macs;
  final String ip;
  final String ip6;
  final String duid;
  final String name;
  final String leasetime;

  String get mac => macs.isEmpty ? '' : macs.first;
}

class GivenAddress {
  const GivenAddress({
    required this.mac,
    required this.ip,
    required this.name,
    this.secondsLeft,
  });

  final String mac;
  final String ip;
  final String name;
  final int? secondsLeft;
}

class Subnet {
  const Subnet({
    required this.name,
    required this.gateway,
    this.prefix = 24,
    this.start = 100,
    this.limit = 150,
  });

  final String name;
  final String gateway;
  final int prefix;
  final int start;
  final int limit;

  bool contains(String ip) {
    final a = ipNumber(gateway), b = ipNumber(ip);
    if (a == null || b == null) return false;
    final mask = prefix == 0 ? 0 : (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;
    return a & mask == b & mask;
  }
}

int? ipNumber(String ip) {
  final p = ip.trim().split('.');
  if (p.length != 4) return null;
  var n = 0;
  for (final part in p) {
    final v = int.tryParse(part);
    if (v == null || v < 0 || v > 255) return null;
    n = n * 256 + v;
  }
  return n;
}

String endsWords(int? s) {
  if (s == null) return 'Fixed';
  if (s >= 86400) return 'Ends in ${s ~/ 86400} d ${s % 86400 ~/ 3600} h';
  if (s >= 3600) return 'Ends in ${s ~/ 3600} h ${s % 3600 ~/ 60} min';
  return 'Ends in ${(s / 60).ceil()} min';
}

const _providers = <(String, List<String>, bool)>[
  ('Quad9', ['quad9', '9.9.9.', '149.112.112.', '2620:fe:'], false),
  (
    'Cloudflare',
    [
      'cloudflare',
      'one.one.one.one',
      '1.1.1.1',
      '1.0.0.1',
      '1.1.1.2',
      '1.0.0.2',
      '1.1.1.3',
      '1.0.0.3',
      '2606:4700:',
    ],
    false,
  ),
  (
    'Google DNS',
    ['dns.google', '8.8.8.8', '8.8.4.4', '2001:4860:4860:'],
    false,
  ),
  ('AdGuard DNS', ['adguard', '94.140.14.', '94.140.15.', '2a10:50c0:'], false),
  ('OpenDNS', ['opendns', '208.67.222.', '208.67.220.'], false),
  ('NextDNS', ['nextdns'], true),
  ('CleanBrowsing', ['cleanbrowsing', '185.228.168.', '185.228.169.'], false),
  ('Control D', ['controld', '76.76.2.', '76.76.10.'], false),
  ('Mullvad DNS', ['mullvad', '194.242.2.'], false),
];

({String name, String proto})? knownProvider(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return null;
  final proto = t.startsWith('https')
      ? 'DoH'
      : t.startsWith('tls')
      ? 'DoT'
      : 'DNS';
  for (final (name, marks, doh) in _providers) {
    if (marks.any(t.contains)) return (name: name, proto: doh ? 'DoH' : proto);
  }
  final url = RegExp(r'^(https|tls)://([^/:#?]+)').firstMatch(t);
  if (url != null) return (name: url[2]!, proto: proto);
  return null;
}

bool _loopback(String s) {
  final t = s.trim().toLowerCase();
  return t.startsWith('127.') ||
      t.startsWith('localhost') ||
      t.startsWith('::1') ||
      t.startsWith('0.0.0.0');
}

String _port(String server) {
  final hash = server.indexOf('#');
  if (hash >= 0) return server.substring(hash + 1);
  final colon = server.lastIndexOf(':');
  return colon >= 0 ? server.substring(colon + 1) : '5053';
}

typedef Sections = Map<String, Map<String, Object?>>;

String _s(Object? v) => v is List ? v.map((e) => '$e').join(' ') : '${v ?? ''}';

List<String> _l(Object? v) => v is List
    ? [for (final e in v) '$e']
    : _s(v).isEmpty
    ? const []
    : [_s(v)];

({String? summary, String? endpoint}) dnsSummary({
  required List<String> servers,
  List<String> dohBackup = const [],
  Sections? httpsDnsProxy,
  Sections? stubby,
  Sections? smartdns,
  Sections? nextdns,
  Sections? cloudflared,
  List<List<String>> wanDns = const [],
}) {
  for (final server in servers.where(_loopback)) {
    final port = _port(server);
    if (httpsDnsProxy != null) {
      final all = httpsDnsProxy.values.toList();
      final hit =
          all.where((s) => _s(s['listen_port']) == port).firstOrNull ??
          all.where((s) => _s(s['resolver_url']).isNotEmpty).firstOrNull;
      final url = hit == null ? '' : _s(hit['resolver_url']);
      if (url.isNotEmpty) {
        final p = knownProvider(url);
        return (summary: '${p?.name ?? url} (DoH) via $server', endpoint: url);
      }
    }
    if (stubby != null) {
      for (final s in stubby.values) {
        final auth = _s(s['tls_auth_name']);
        final addr = _s(s['address_data']);
        if (auth.isEmpty && addr.isEmpty) continue;
        final p = knownProvider(auth.isNotEmpty ? auth : addr);
        return (
          summary:
              '${p?.name ?? (auth.isNotEmpty ? auth : addr)} (DoT) via $server',
          endpoint: auth.isEmpty ? null : auth,
        );
      }
    }
    if (smartdns != null) {
      for (final s in smartdns.values) {
        for (final v in [..._l(s['server']), ..._l(s['server-https'])]) {
          final p = knownProvider(v);
          if (p != null) {
            return (
              summary: '${p.name} (${p.proto}) via $server',
              endpoint: null,
            );
          }
        }
      }
    }
    if (nextdns != null &&
        nextdns.values.any(
          (s) => _s(s['enabled']) == '1' || _s(s['profile']).isNotEmpty,
        )) {
      return (summary: 'NextDNS via $server', endpoint: null);
    }
    if (cloudflared != null &&
        cloudflared.values.any(
          (s) => _s(s['enabled']) == '1' || _s(s['tunnel_id']).isNotEmpty,
        )) {
      return (summary: 'Cloudflare (DoH) via $server', endpoint: null);
    }
    for (final b in dohBackup) {
      final p = knownProvider(b);
      if (p != null) {
        return (summary: '${p.name} (DoH) via $server', endpoint: null);
      }
    }
  }
  for (final server in servers.where((s) => !_loopback(s))) {
    final p = knownProvider(server);
    if (p != null) return (summary: '${p.name} ($server)', endpoint: null);
  }
  if (wanDns.isNotEmpty && wanDns.first.isNotEmpty) {
    final ip = wanDns.first.first;
    final p = knownProvider(ip);
    if (p != null) return (summary: '${p.name} via WAN ($ip)', endpoint: null);
  }
  return (summary: null, endpoint: null);
}
