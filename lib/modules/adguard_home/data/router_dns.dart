// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:keystone/core/model/read.dart';

typedef Section = Map<String, Object?>;

class DnsServer {
  const DnsServer({
    this.host,
    this.port = 53,
    this.conditional = false,
    this.malformed = false,
  });

  final String? host;
  final int port;
  final bool conditional;
  final bool malformed;
}

String _unbracket(String host) => host.startsWith('[') && host.endsWith(']')
    ? host.substring(1, host.length - 1)
    : host;

DnsServer parseServer(String entry) {
  final text = entry.trim();
  if (text.isEmpty) return const DnsServer(malformed: true);
  var target = text;
  var conditional = false;
  if (text.startsWith('/')) {
    final last = text.lastIndexOf('/');
    if (last == 0) return const DnsServer(malformed: true);
    conditional = true;
    target = text.substring(last + 1);
    if (target.isEmpty || target == '#') {
      return const DnsServer(conditional: true);
    }
  }
  final hash = target.indexOf('#');
  final host = _unbracket(hash == -1 ? target : target.substring(0, hash));
  final port = hash == -1 ? null : int.tryParse(target.substring(hash + 1));
  return DnsServer(host: host, port: port ?? 53, conditional: conditional);
}

String forwarderFor(String host, int port) => port == 53 ? host : '$host#$port';

String? _v6(String host) {
  final address = InternetAddress.tryParse(_unbracket(host));
  if (address == null || address.type != InternetAddressType.IPv6) return null;
  final bytes = address.rawAddress;
  return [
    for (var i = 0; i < 16; i += 2)
      ((bytes[i] << 8) | bytes[i + 1]).toRadixString(16),
  ].join(':');
}

bool _sameHost(String a, String b) {
  final x = a.toLowerCase();
  final y = b.toLowerCase();
  if (x == y) return true;
  const loopback = {'127.0.0.1', '::1'};
  if (y == '127.0.0.1' && (x == 'localhost' || loopback.contains(x))) {
    return true;
  }
  if (y == 'localhost' && loopback.contains(x)) return true;
  final v6 = _v6(x);
  return v6 != null && v6 == _v6(y);
}

bool targetsAdGuard(String entry, String forwarder) {
  if (entry.trim() == forwarder) return true;
  final server = parseServer(entry);
  final target = parseServer(forwarder);
  final host = server.host;
  final goal = target.host;
  if (host == null || goal == null || server.port != target.port) return false;
  return _sameHost(host, goal);
}

List<String> serversOf(Section? dnsmasq) {
  final value = dnsmasq?['server'];
  final items = value is List ? value : [value];
  return [
    for (final item in items)
      if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
}

Section? dnsmasqSection(List<Section> sections) {
  for (final section in sections) {
    if (section['.type'] == 'dnsmasq') return section;
  }
  return null;
}

int dnsmasqPort(Section? dnsmasq) => readInt(dnsmasq?['port']) ?? 53;

bool hasDnat(List<Section> redirects) {
  for (final section in redirects) {
    if (section['.type'] != 'redirect') continue;
    final target = section['target'];
    if (target != null && target != '' && target != 'DNAT') continue;
    final ports = section['src_dport'];
    final tokens = ports is List ? ports : '$ports'.split(RegExp(r'[,\s]+'));
    if (tokens.any((t) => '$t'.trim() == '53')) return true;
  }
  return false;
}

class Routing {
  const Routing({required this.forwarded, required this.conflict});

  final bool forwarded;
  final bool conflict;
}

Routing routing({
  required bool local,
  required bool running,
  required int dnsPort,
  required int dnsmasqPort,
  required List<String> servers,
  required bool dnat,
  required int lookups,
  required bool clientsSeen,
}) {
  final conflict = local && dnsPort == 53 && dnsmasqPort == 53 && !dnat;
  final viaServer =
      servers.any((s) => s.contains('#$dnsPort')) ||
      (dnsPort == 53 && servers.any((s) => s == '127.0.0.1' || s == '::1'));
  final routes =
      local && (viaServer || (dnsPort == 53 && dnsmasqPort != 53) || dnat);
  return Routing(
    forwarded: running && !conflict && routes && (lookups > 0 || clientsSeen),
    conflict: conflict,
  );
}

(String, int) _address(String text) {
  var value = text.trim();
  final scheme = value.indexOf('://');
  if (scheme != -1) value = value.substring(scheme + 3);
  final slash = value.indexOf('/');
  if (slash != -1) value = value.substring(0, slash);
  if (value.startsWith('[')) {
    final end = value.indexOf(']');
    if (end != -1) {
      final rest = value.substring(end + 1);
      final port = rest.length > 1 ? int.tryParse(rest.substring(1)) : null;
      return (value.substring(1, end), port ?? 53);
    }
  }
  final hash = value.indexOf('#');
  if (hash != -1) {
    return (
      value.substring(0, hash),
      int.tryParse(value.substring(hash + 1)) ?? 53,
    );
  }
  final colons = ':'.allMatches(value).length;
  if (colons == 1) {
    final port = int.tryParse(value.substring(value.indexOf(':') + 1));
    if (port != null) return (value.substring(0, value.indexOf(':')), port);
  }
  return (value, 53);
}

class LoopCheck {
  const LoopCheck({this.loop, this.advisory, this.sawV6 = false});

  final String? loop;
  final String? advisory;
  final bool sawV6;
}

LoopCheck checkLoop(
  List<String> upstreams,
  Set<String> routerAddresses,
  int dnsmasqPort,
) {
  final routers = {
    for (final a in routerAddresses) ...[a.toLowerCase(), ?_v6(a)],
  };
  String? advisory;
  var sawV6 = false;
  for (final raw in upstreams) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!')) continue;
    var target = line;
    String? domains;
    if (line.startsWith('[/') || line.startsWith('/')) {
      final open = line.startsWith('[/') ? 2 : 1;
      final close = line.startsWith('[/')
          ? line.indexOf('/]', 2)
          : line.lastIndexOf('/');
      if (close < open) {
        advisory ??=
            'AdGuard conditional upstream rule "$line" is malformed. Verify syntax before applying.';
        continue;
      }
      domains = line.substring(open, close);
      target = line.substring(close + (line.startsWith('[/') ? 2 : 1)).trim();
      if (target.isEmpty || target == '#' || target == "''") continue;
    }
    final (host, port) = _address(target);
    if (host.contains(':')) sawV6 = true;
    final isRouter =
        routers.contains(host.toLowerCase()) ||
        (_v6(host) != null && routers.contains(_v6(host)));
    if (!isRouter) continue;
    if (port == dnsmasqPort) {
      final reason = domains == null
          ? 'AdGuard upstream "$line" forwards queries back to router resolver on port $port. Configuring router DNS to forward to AdGuard creates an infinite resolution loop.'
          : 'AdGuard conditional upstream "$line" forwards${domains.isEmpty ? '' : ' "$domains"'} queries back to router resolver on port $port. Configuring router DNS to forward to AdGuard creates a circular forwarding loop for these domains.';
      return LoopCheck(loop: reason, sawV6: sawV6);
    }
    advisory ??=
        'AdGuard ${domains == null ? '' : 'conditional '}upstream "$line" targets a local service on port $port. Verify that this resolver does not route queries back to router dnsmasq (port $dnsmasqPort) or AdGuard.';
  }
  return LoopCheck(advisory: advisory, sawV6: sawV6);
}

const String noSessionWarning = 'No router session active.';

class ConfigurePreflight {
  const ConfigurePreflight({
    required this.forwarder,
    required this.host,
    required this.dnsPort,
    required this.servers,
    this.loop,
    this.conflict,
    this.hostname,
    this.notes = const [],
  });

  final String forwarder;
  final String host;
  final int dnsPort;
  final List<String> servers;
  final String? loop;
  final String? conflict;
  final String? hostname;
  final List<String> notes;

  bool get canProceed => loop == null && conflict == null && host.isNotEmpty;
}

ConfigurePreflight planConfigure({
  required String host,
  required int dnsPort,
  required bool local,
  required int dnsmasqPort,
  required List<String> servers,
  required bool dnat,
  required Set<String> routerAddresses,
  required bool v6Known,
  List<String>? upstreams,
  Object? upstreamError,
}) {
  String? hostname;
  final dotted = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host);
  if (host.isNotEmpty && !dotted && !host.contains(':')) {
    hostname =
        'The AdGuard destination "$host" is a hostname. If dnsmasq forwards queries to a hostname, it may fail to resolve that hostname when DNS is interrupted. Using an IP address is strongly recommended.';
  }
  final notes = <String>[];
  String? loop;
  if (upstreamError != null) {
    notes.add(
      "Couldn't check for a DNS loop ($upstreamError). Check AdGuard's upstream servers before applying.",
    );
  } else if (upstreams != null) {
    final found = checkLoop(upstreams, routerAddresses, dnsmasqPort);
    loop = found.loop;
    final advisory = found.advisory;
    if (advisory != null) notes.add(advisory);
    if (!v6Known && found.sawV6) {
      notes.add(
        'The router did not list its IPv6 addresses, so a forwarding loop over IPv6 could not be ruled out.',
      );
    }
  }
  final conflict = local && dnsPort == 53 && dnsmasqPort == 53 && !dnat
      ? 'Port conflict: AdGuard Home is configured on port 53, but dnsmasq is also listening on port 53. Dnsmasq must be relocated or disabled first.'
      : null;
  return ConfigurePreflight(
    forwarder: forwarderFor(host, dnsPort),
    host: host,
    dnsPort: dnsPort,
    servers: servers,
    loop: loop,
    conflict: conflict,
    hostname: hostname,
    notes: notes,
  );
}

List<String> configuredServers(
  String forwarder,
  List<String> originals, {
  required bool keepOld,
}) => [
  forwarder,
  for (final s in originals)
    if (!targetsAdGuard(s, forwarder) && (keepOld || s.startsWith('/'))) s,
];

enum RevertState { ready, missing, ambiguous }

class RevertPreflight {
  const RevertPreflight({
    required this.state,
    required this.current,
    required this.matched,
    required this.remaining,
    this.reason,
  });

  final RevertState state;
  final List<String> current;
  final List<String> matched;
  final List<String> remaining;
  final String? reason;

  bool get canProceed => state == RevertState.ready;
}

RevertPreflight planRevert(String forwarder, List<String> current) {
  final matched = [
    for (final s in current)
      if (targetsAdGuard(s, forwarder)) s,
  ];
  final remaining = [
    for (final s in current)
      if (!targetsAdGuard(s, forwarder)) s,
  ];
  if (matched.isEmpty) {
    return RevertPreflight(
      state: RevertState.missing,
      current: current,
      matched: matched,
      remaining: remaining,
      reason: 'dnsmasq has no active forwarder pointing at this AdGuard Home.',
    );
  }
  if (matched.length > 1) {
    return RevertPreflight(
      state: RevertState.ambiguous,
      current: current,
      matched: matched,
      remaining: remaining,
      reason:
          'More than one forwarder could point at AdGuard Home (${matched.join(', ')}). Check them in LuCI.',
    );
  }
  return RevertPreflight(
    state: RevertState.ready,
    current: current,
    matched: matched,
    remaining: remaining,
  );
}
