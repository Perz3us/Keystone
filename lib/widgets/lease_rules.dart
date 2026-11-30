// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/modules/dhcp_dns/dhcp_models.dart';

final _pairMac = RegExp(r'(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}');
final _ciscoMac = RegExp(r'[0-9a-fA-F]{4}\.[0-9a-fA-F]{4}\.[0-9a-fA-F]{4}');
final _plainMac = RegExp(r'\b[0-9a-fA-F]{12}\b');
final _ipv4 = RegExp(
  r'^((25[0-5]|(2[0-4]|1\d|[1-9]|)\d)\.){3}(25[0-5]|(2[0-4]|1\d|[1-9]|)\d)$',
);

String _colons(String hex12) => [
  for (var i = 0; i < 12; i += 2) hex12.substring(i, i + 2).toUpperCase(),
].join(':');

String? parseMac(String input) {
  final text = input.trim();
  final pair = _pairMac.firstMatch(text)?.group(0);
  if (pair != null) return pair.toUpperCase().replaceAll('-', ':');
  final dotted = _ciscoMac.firstMatch(text)?.group(0);
  if (dotted != null) return _colons(dotted.replaceAll('.', ''));
  final plain = _plainMac.firstMatch(text)?.group(0);
  return plain == null ? null : _colons(plain);
}

String leaseMac(String mac) =>
    parseMac(mac) ?? mac.toUpperCase().replaceAll('-', ':');

bool isIpv4(String ip) {
  final t = ip.trim();
  return t.isNotEmpty && t != 'N/A' && _ipv4.hasMatch(t);
}

bool _ip6OrHostId(String text) {
  final t = text.trim();
  if (t.isEmpty || RegExp(r'^(::)?[0-9a-fA-F]{1,4}$').hasMatch(t)) return true;
  final bare = t.startsWith('[') && t.endsWith(']')
      ? t.substring(1, t.length - 1)
      : t;
  try {
    Uri.parseIPv6Address(bare.split('/').first);
    return true;
  } on FormatException {
    return false;
  }
}

bool _duidOk(String text) {
  final t = text.trim();
  if (t.isEmpty) return true;
  final hex = t.replaceAll(':', '').replaceAll('-', '');
  return hex.length >= 6 &&
      hex.length.isEven &&
      RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex);
}

const _placeholderNames = {
  'Anonymous Device',
  'Anonymous IPv6 Host',
  'Unknown',
  'N/A',
  '*',
};

String leaseName(String? raw) {
  final t = raw?.trim() ?? '';
  if (t.isEmpty || _placeholderNames.contains(t)) return '';
  return t.replaceAll(RegExp(r'\s+'), '-');
}

typedef Neighbour = ({String mac, String ip, String name});

typedef Hint = ({String mac, String? fixedIp, List<String> ips, String name});

List<Hint> hintsFrom(Map<String, dynamic>? raw) => [
  for (final MapEntry(key: mac, value: info) in (raw ?? const {}).entries)
    if (info is Map)
      (
        mac: mac,
        fixedIp: info['staticLeaseIp']?.toString(),
        ips: [
          for (final ip in (info['ipaddrs'] as List?) ?? const [])
            if (ip != null) ip.toString(),
        ],
        name:
            info['name']?.toString() ??
            info['staticLeaseName']?.toString() ??
            mac,
      ),
];

enum LeaseField { mac, name, ip, ip6, duid, lease }

class LeaseInput {
  const LeaseInput({
    required this.mac,
    required this.name,
    required this.ip,
    required this.ip6,
    required this.duid,
    required this.custom,
    required this.customLease,
    this.routerIp,
    this.neighbours = const [],
    this.hints = const [],
  });

  final String mac, name, ip, ip6, duid, customLease;
  final bool custom;
  final String? routerIp;
  final List<Neighbour> neighbours;
  final List<Hint> hints;

  String? _macProblem() {
    if (mac.isEmpty && duid.isEmpty) {
      return 'Provide a MAC address or DUID identifier';
    }
    if (mac.isNotEmpty && parseMac(mac) == null && !mac.startsWith('DUID:')) {
      return 'Enter a valid MAC address (e.g. AA:BB:CC:DD:EE:FF)';
    }
    return null;
  }

  String? _nameProblem() {
    if (name.isEmpty) return 'Hostname cannot be empty';
    if (RegExp(r'\s').hasMatch(name)) return 'Hostname cannot contain spaces';
    if (!RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(name)) {
      return 'Use only letters, numbers, hyphens, and dots';
    }
    return null;
  }

  String? _conflict() {
    if (routerIp?.trim() == ip) {
      return 'Conflict: $ip is the router\'s gateway address';
    }
    final me = leaseMac(mac);
    for (final n in neighbours) {
      if (leaseMac(n.mac) != me && n.ip.trim() == ip) {
        return 'Conflict: $ip is used by "${n.name}" (${n.mac})';
      }
    }
    for (final h in hints) {
      if (leaseMac(h.mac) != me && (h.fixedIp == ip || h.ips.contains(ip))) {
        return 'Conflict: $ip is reserved for static lease "${h.name}" (${h.mac})';
      }
    }
    return null;
  }

  String? _ipProblem() {
    if (ip.isEmpty && ip6.isEmpty) {
      return 'Provide at least an IPv4 or IPv6 address reservation';
    }
    if (ip.isEmpty) return null;
    if (!isIpv4(ip)) return 'Enter a valid IPv4 address (e.g. 192.168.1.150)';
    return _conflict();
  }

  String? _leaseProblem() {
    if (!custom) return null;
    if (customLease.isEmpty) {
      return 'Specify custom lease duration (e.g. 2h, 30m, 3d)';
    }
    final ok =
        customLease.toLowerCase() == 'infinite' ||
        RegExp(r'^\d+[smhdw]$', caseSensitive: false).hasMatch(customLease);
    return ok
        ? null
        : 'Invalid format (use e.g. 30m, 2h, 12h, 1d, 7w, or infinite)';
  }

  Map<LeaseField, String> problems() {
    final noIds = mac.isEmpty && duid.isEmpty;
    return {
      for (final (field, problem) in [
        (LeaseField.mac, _macProblem()),
        (
          LeaseField.duid,
          !noIds && duid.isNotEmpty && !_duidOk(duid)
              ? 'Enter a valid DUID hex string'
              : null,
        ),
        (LeaseField.name, _nameProblem()),
        (LeaseField.ip, _ipProblem()),
        (
          LeaseField.ip6,
          (ip.isNotEmpty || ip6.isNotEmpty) &&
                  ip6.isNotEmpty &&
                  !_ip6OrHostId(ip6)
              ? 'Enter a valid IPv6 address or Host ID (e.g. 2405:201::100 or ::100)'
              : null,
        ),
        (LeaseField.lease, _leaseProblem()),
      ])
        field: ?problem,
    };
  }
}

String? leaseFromGap(Duration gap) {
  if (gap.inSeconds < 120) return null;
  if (gap.inDays >= 7 && gap.inDays % 7 == 0) return '${gap.inDays ~/ 7}w';
  if (gap.inDays >= 1) return '${gap.inDays}d';
  if (gap.inHours >= 1) return '${gap.inHours}h';
  return '${gap.inMinutes}m';
}

String suggestFreeIp({
  required List<Subnet> subnets,
  required String near,
  required Iterable<String> taken,
}) {
  final Subnet net;
  if (isIpv4(near)) {
    net = subnets.firstWhere(
      (s) => s.contains(near),
      orElse: () {
        final p = near.split('.');
        return Subnet(name: 'lan', gateway: '${p[0]}.${p[1]}.${p[2]}.1');
      },
    );
  } else {
    net = subnets.firstWhere(
      (s) => s.name.toLowerCase() == 'lan',
      orElse: () => subnets.isNotEmpty
          ? subnets.first
          : const Subnet(name: 'lan', gateway: '192.168.1.1'),
    );
  }
  final gateway = net.gateway.trim();
  final parts = gateway.split('.');
  if (parts.length != 4) return '192.168.1.150';
  final base = parts.take(3).join('.');
  final used = {gateway, for (final ip in taken) ip.trim()};
  final last = (net.start + net.limit - 1).clamp(2, 254);
  for (final host in [
    for (var h = net.start; h <= last; h++) h,
    for (var h = 10; h <= 254; h++) h,
  ]) {
    if (!used.contains('$base.$host')) return '$base.$host';
  }
  return '$base.150';
}
