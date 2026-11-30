// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';

typedef PortRange = (int, int);

bool _wild(String value) {
  final v = value.trim().toLowerCase();
  return v.isEmpty || v == 'any' || v == 'all' || v == '*';
}

List<PortRange> portsOf(String spec) {
  if (_wild(spec)) return const <PortRange>[(1, 65535)];
  final out = <PortRange>[];
  final part = RegExp(r'^(\d+)(?:[-:](\d+))?$');
  for (final piece in spec.split(',')) {
    final m = part.firstMatch(piece.trim());
    if (m == null) return const <PortRange>[];
    final a = int.parse(m.group(1)!);
    final b = int.parse(m.group(2) ?? m.group(1)!);
    if (a < 1 || b > 65535 || a > b) return const <PortRange>[];
    out.add((a, b));
  }
  return out;
}

bool validPorts(String spec) => portsOf(spec).isNotEmpty;

bool portsOverlap(String a, String b) {
  final left = portsOf(a);
  final right = portsOf(b);
  return left.any((x) => right.any((y) => x.$1 <= y.$2 && y.$1 <= x.$2));
}

bool portsInclude(String spec, Set<int> ports) {
  return portsOf(spec).any((r) => ports.any((p) => p >= r.$1 && p <= r.$2));
}

List<int>? _v4Groups(String text) {
  final parts = text.split('.');
  if (parts.length != 4) return null;
  final out = <int>[];
  for (final p in parts) {
    if (!RegExp(r'^\d{1,3}$').hasMatch(p)) return null;
    final n = int.parse(p);
    if (n > 255) return null;
    out.add(n);
  }
  return out;
}

List<int>? _v6Groups(String input) {
  var text = input.toLowerCase();
  if (!text.contains(':') || !RegExp(r'^[0-9a-f:.]+$').hasMatch(text)) {
    return null;
  }
  final tail = text.substring(text.lastIndexOf(':') + 1);
  if (tail.contains('.')) {
    final v4 = _v4Groups(tail);
    if (v4 == null) return null;
    final hi = (v4[0] << 8 | v4[1]).toRadixString(16);
    final lo = (v4[2] << 8 | v4[3]).toRadixString(16);
    text = '${text.substring(0, text.lastIndexOf(':') + 1)}$hi:$lo';
  }
  final halves = text.split('::');
  if (halves.length > 2) return null;
  List<String> groups(String s) => s.isEmpty ? <String>[] : s.split(':');
  final head = groups(halves[0]);
  final rest = halves.length == 2 ? groups(halves[1]) : <String>[];
  final all = [...head, ...rest];
  if (all.any((g) => !RegExp(r'^[0-9a-f]{1,4}$').hasMatch(g))) return null;
  final values = [for (final g in head) int.parse(g, radix: 16)];
  if (halves.length == 2) {
    if (head.length + rest.length > 7) return null;
    values.addAll(List<int>.filled(8 - head.length - rest.length, 0));
    values.addAll([for (final g in rest) int.parse(g, radix: 16)]);
  } else if (head.length != 8) {
    return null;
  }
  return values;
}

bool isIpv4(String value) => _v4Groups(value.trim()) != null;

bool isIpv6(String value) => _v6Groups(value.trim()) != null;

class _Net {
  const _Net(this.v6, this.bits, this.prefix);

  final bool v6;
  final BigInt bits;
  final int prefix;

  int get width => v6 ? 128 : 32;
}

_Net? _net(String input) {
  final text = input.trim();
  final slash = text.indexOf('/');
  final addr = slash < 0 ? text : text.substring(0, slash);
  final v4 = _v4Groups(addr);
  final v6 = v4 == null ? _v6Groups(addr) : null;
  if (v4 == null && v6 == null) return null;
  final width = v4 != null ? 32 : 128;
  var prefix = width;
  if (slash >= 0) {
    final p = text.substring(slash + 1);
    if (!RegExp(r'^\d{1,3}$').hasMatch(p)) return null;
    prefix = int.parse(p);
    if (prefix > width) return null;
  }
  var bits = BigInt.zero;
  if (v4 != null) {
    for (final g in v4) {
      bits = (bits << 8) | BigInt.from(g);
    }
  } else {
    for (final g in v6!) {
      bits = (bits << 16) | BigInt.from(g);
    }
  }
  return _Net(v6 != null, bits, prefix);
}

bool isIpOrCidr(String value) => _net(value) != null;

int _family(String value) {
  switch (value.trim().toLowerCase()) {
    case 'ipv4' || 'ip4' || '4':
      return 4;
    case 'ipv6' || 'ip6' || '6':
      return 6;
    default:
      return 0;
  }
}

bool familiesOverlap(String a, String b) {
  final x = _family(a);
  final y = _family(b);
  return x == 0 || y == 0 || x == y;
}

bool addressesOverlap(
  String a,
  String b, {
  String familyA = 'any',
  String familyB = 'any',
}) {
  final anyA = _wild(a);
  final anyB = _wild(b);
  if (anyA && anyB) return true;
  bool fits(String spec, String family) {
    final n = _net(spec);
    if (n == null) return false;
    final f = _family(family);
    return f == 0 || (f == 6) == n.v6;
  }

  if (anyA) return fits(b, familyA);
  if (anyB) return fits(a, familyB);
  final x = _net(a);
  final y = _net(b);
  if (x == null || y == null || x.v6 != y.v6) return false;
  final keep = x.prefix < y.prefix ? x.prefix : y.prefix;
  final shift = x.width - keep;
  return (x.bits >> shift) == (y.bits >> shift);
}

Set<String> protoSet(String spec) {
  const all = <String>{'tcp', 'udp', 'icmp', 'other'};
  if (_wild(spec)) return all;
  final tokens = spec
      .toLowerCase()
      .replaceAll('tcpudp', 'tcp udp')
      .replaceAll('tcp_udp', 'tcp udp')
      .split(RegExp(r'[\s/+,]+'))
      .where((t) => t.isNotEmpty);
  final out = <String>{};
  for (final t in tokens) {
    if (_wild(t)) return all;
    out.add(switch (t) {
      'tcp' => 'tcp',
      'udp' => 'udp',
      'icmp' || 'icmpv6' => 'icmp',
      _ => 'other',
    });
  }
  return out;
}

bool protosOverlap(String a, String b) {
  final right = protoSet(b);
  return protoSet(a).any(right.contains);
}

bool _zoneMatch(String a, String b) =>
    _wild(a) || _wild(b) || a.trim().toLowerCase() == b.trim().toLowerCase();

PortForward? conflictingForward(
  PortForward candidate,
  List<PortForward> existing,
) {
  for (final other in existing) {
    if (!other.enabled) continue;
    if (candidate.section.isNotEmpty && other.section == candidate.section) {
      continue;
    }
    if (candidate.src.toLowerCase() != other.src.toLowerCase()) continue;
    if (!_zoneMatch(candidate.dest, other.dest)) continue;
    if (!protosOverlap(candidate.proto, other.proto)) continue;
    if (!familiesOverlap(candidate.family, other.family)) continue;
    if (!portsOverlap(candidate.srcPort, other.srcPort)) continue;
    if (!addressesOverlap(
      candidate.srcIp,
      other.srcIp,
      familyA: candidate.family,
      familyB: other.family,
    )) {
      continue;
    }
    return other;
  }
  return null;
}

String conflictReason(PortForward candidate, PortForward other) {
  final name = other.name.isEmpty ? other.section : other.name;
  return 'External port ${candidate.srcPort} '
      '(${candidate.proto.toUpperCase()}) in zone "${candidate.src}" '
      'conflicts with existing rule "$name".';
}

bool exposesManagement({
  required String devicePorts,
  required String destIp,
  required Set<int> managementPorts,
  required String routerHost,
}) {
  if (!portsInclude(devicePorts, managementPorts)) return false;
  final ip = destIp.trim().toLowerCase();
  return ip == 'any' ||
      ip == '*' ||
      ip == '127.0.0.1' ||
      ip == 'localhost' ||
      (routerHost.isNotEmpty && ip == routerHost.trim().toLowerCase());
}

enum BlockState { blocked, allowed, unknown }

class BlockCheck {
  const BlockCheck(this.state, {this.by, this.zone});

  final BlockState state;
  final String? by;
  final String? zone;
}

bool _blocks(String policy) {
  final p = policy.toUpperCase();
  return p == 'REJECT' || p == 'DROP';
}

BlockCheck blockPreflight(
  FirewallConfig config, {
  String port = '',
  String proto = '',
  String source = '',
}) {
  final lan = config.primaryLanZone;
  final wan = config.zone('wan');
  if (!config.readable || lan == null || wan == null) {
    return const BlockCheck(BlockState.unknown);
  }
  BlockCheck allowed(String name) =>
      BlockCheck(BlockState.allowed, by: name, zone: lan);
  final hasPort = port.trim().isNotEmpty;
  for (final f in config.forwards) {
    if (!f.enabled || f.src.toLowerCase() != 'wan') continue;
    if (!_zoneMatch(f.dest, lan)) continue;
    if (!protosOverlap(proto, f.proto)) continue;
    if (hasPort && !portsOverlap(port, f.srcPort)) continue;
    if (!addressesOverlap(source, f.srcIp, familyB: f.family)) continue;
    return allowed(f.name);
  }
  for (final r in config.rules) {
    if (!r.enabled || r.target != 'ACCEPT') continue;
    if (r.src.toLowerCase() != 'wan' || !_zoneMatch(r.dest, lan)) continue;
    if (!protosOverlap(proto, r.proto)) continue;
    if (hasPort && r.destPort.isNotEmpty && !portsOverlap(port, r.destPort)) {
      continue;
    }
    if (!addressesOverlap(source, r.srcIp, familyB: r.family)) continue;
    return allowed(r.name);
  }
  if (_blocks(wan.forward)) return BlockCheck(BlockState.blocked, zone: lan);
  if (wan.forward == 'ACCEPT') return allowed('');
  if (_blocks(config.defaults.forward)) {
    return BlockCheck(BlockState.blocked, zone: lan);
  }
  return const BlockCheck(BlockState.unknown);
}

List<String> zoneSubnets(FirewallConfig config, String zone, NetworkData? net) {
  final members = config.zone(zone)?.networks ?? const <String>[];
  if (net == null) return const <String>[];
  return [
    for (final i in net.interfaces)
      if (members.contains(i.name))
        for (final a in i.ipv4)
          if (a.contains('/')) a,
  ];
}

String? reflectionReason({
  required FirewallConfig config,
  required bool editable,
  required String family,
  required String src,
  required String dest,
  required String destIp,
  List<String> subnets = const <String>[],
}) {
  final ip = destIp.trim();
  final v6 = _family(family) == 6 || isIpv6(ip);
  if (!editable) return "This sign-in can't change the firewall.";
  if (config.backend == FirewallKind.fw3 && v6) {
    return "This router's firewall can't do this for IPv6.";
  }
  final from = config.zone(src);
  if (from == null || !(v6 ? from.masq6 : from.masq)) {
    return 'Only works for ports opened from the internet side.';
  }
  final to = config.zone(dest);
  if (to == null || to.name == from.name || to.masq) {
    return 'The device must be on a home network zone.';
  }
  if (!isIpv4(ip) && !isIpv6(ip)) return 'Enter one device address first.';
  if (isIpv4(ip) &&
      subnets.isNotEmpty &&
      !subnets.any((s) => addressesOverlap(ip, s))) {
    return "That address isn't on the ${to.name} network.";
  }
  return null;
}

String protoChoice(String spec) {
  final set = protoSet(spec);
  if (set.length == 2 && set.containsAll(const ['tcp', 'udp'])) {
    return 'tcp udp';
  }
  if (set.length == 1) {
    final one = set.first;
    if (one == 'tcp' || one == 'udp' || one == 'icmp') return one;
  }
  return 'any';
}
