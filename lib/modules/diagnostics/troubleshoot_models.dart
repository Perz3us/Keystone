// SPDX-License-Identifier: GPL-3.0-or-later

enum CheckStatus {
  healthy,
  degraded,
  failureConfirmed,
  suspected,
  inconclusive,
  notTested,
  unsupported,
  notApplicable;

  bool get isProblem =>
      this == failureConfirmed || this == degraded || this == suspected;
}

class CheckResult {
  const CheckResult(this.id, this.title, this.status, this.explanation);

  final String id;
  final String title;
  final CheckStatus status;
  final String explanation;
}

class Finding {
  const Finding(this.title, this.description, this.status, this.steps);

  final String title;
  final String description;
  final CheckStatus status;
  final List<String> steps;
}

class CheckReport {
  const CheckReport({
    required this.verdict,
    required this.headline,
    this.checks = const [],
    this.findings = const [],
  });

  final CheckStatus verdict;
  final String headline;
  final List<CheckResult> checks;
  final List<Finding> findings;
}

class PingResult {
  const PingResult({
    required this.target,
    this.sent = 0,
    this.received = 0,
    this.avg,
    this.max,
    this.success = false,
    this.error,
  });

  final String target;
  final int sent;
  final int received;
  final double? avg;
  final double? max;
  final bool success;
  final String? error;
}

class TraceHop {
  const TraceHop(this.number, {this.ip, this.host, this.times = const []});

  final int number;
  final String? ip;
  final String? host;
  final List<double> times;

  bool get timeout => times.isEmpty;
}

class TraceResult {
  const TraceResult(this.target, {this.hops = const [], this.error});

  final String target;
  final List<TraceHop> hops;
  final String? error;
}

class LookupResult {
  const LookupResult(
    this.query, {
    this.v4 = const [],
    this.v6 = const [],
    this.aliases = const [],
    this.server,
    this.success = false,
    this.error,
  });

  final String query;
  final List<String> v4;
  final List<String> v6;
  final List<String> aliases;
  final String? server;
  final bool success;
  final String? error;

  List<String> get addresses => [...v4, ...v6];
}

class RouteRow {
  const RouteRow(this.destination, {this.gateway, this.iface, this.table});

  final String destination;
  final String? gateway;
  final String? iface;
  final String? table;

  bool get isDefault => destination == 'default';
}

class NeighbourRow {
  const NeighbourRow(this.ip, {this.mac, this.iface, this.state = ''});

  final String ip;
  final String? mac;
  final String? iface;
  final String state;
}

class Conntrack {
  const Conntrack(this.count, this.max);

  final int count;
  final int? max;
}

class NetTables {
  const NetTables({
    this.routes = const [],
    this.neighbours = const [],
    this.conntrack,
  });

  final List<RouteRow> routes;
  final List<NeighbourRow> neighbours;
  final Conntrack? conntrack;
}
