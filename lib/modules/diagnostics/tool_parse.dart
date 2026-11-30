// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';

String cleanHost(String input) {
  var host = input.trim();
  final scheme = host.indexOf('://');
  if (scheme >= 0) host = host.substring(scheme + 3);
  for (final stop in const ['/', '?']) {
    final at = host.indexOf(stop);
    if (at >= 0) host = host.substring(0, at);
  }
  if (host.startsWith('[')) {
    final end = host.indexOf(']');
    return end < 0 ? host.substring(1) : host.substring(1, end);
  }
  if (':'.allMatches(host).length == 1) host = host.split(':').first;
  return host;
}

bool isV6(String host) => host.contains(':') && !host.contains('.');

String? _lastLine(String output) {
  final lines = output
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty);
  return lines.isEmpty ? null : lines.last;
}

final _reply = RegExp(
  r'(?:icmp_seq|seq)=(\d+).*?time[=<]\s*([\d.]+)\s*ms',
  caseSensitive: false,
);
final _summary = RegExp(
  r'(\d+)\s+packets transmitted,\s*(\d+)\s+(?:packets\s+)?received',
  caseSensitive: false,
);
final _rtt = RegExp(
  r'min/avg/max(?:/m?dev)?\s*=\s*([\d.]+)/([\d.]+)/([\d.]+)',
  caseSensitive: false,
);
final usageReply = RegExp(
  r'invalid option|unrecognized option|usage:',
  caseSensitive: false,
);

PingResult parsePing(String target, String output, int code) {
  final times = <double>[];
  int? sent;
  int? received;
  double? avg;
  double? max;
  for (final line in output.split('\n')) {
    final reply = _reply.firstMatch(line);
    if (reply != null) {
      times.add(double.parse(reply.group(2)!));
      continue;
    }
    final summary = _summary.firstMatch(line);
    if (summary != null) {
      sent = int.parse(summary.group(1)!);
      received = int.parse(summary.group(2)!);
      continue;
    }
    final rtt = _rtt.firstMatch(line);
    if (rtt != null) {
      avg = double.tryParse(rtt.group(2)!);
      max = double.tryParse(rtt.group(3)!);
    }
  }
  final matched = times.isNotEmpty || sent != null || avg != null;
  sent ??= times.length;
  received ??= times.length;
  if (avg == null && times.isNotEmpty) {
    avg = times.reduce((a, b) => a + b) / times.length;
    max = times.reduce((a, b) => a > b ? a : b);
  }
  final success = code == 0 && received > 0;
  return PingResult(
    target: target,
    sent: sent,
    received: received,
    avg: avg,
    max: max,
    success: success,
    error: success || matched ? null : _lastLine(output),
  );
}

final _hopLine = RegExp(r'^\s*(\d+)\s+(.+)$');
final _hopTime = RegExp(r'([\d.]+)\s*ms');
final _namedHop = RegExp(r'^(\S+)\s+\(([^)]+)\)');
final _bareIp = RegExp(r'^[0-9a-fA-F.:]+$');

TraceResult parseTrace(String target, String output) {
  final hops = <TraceHop>[];
  for (final line in output.split('\n')) {
    final match = _hopLine.firstMatch(line);
    if (match == null) continue;
    final number = int.parse(match.group(1)!);
    final rest = match.group(2)!.trim();
    if (rest.startsWith('*') && !rest.contains('ms')) {
      hops.add(TraceHop(number));
      continue;
    }
    final times = [
      for (final t in _hopTime.allMatches(rest)) double.parse(t.group(1)!),
    ];
    final named = _namedHop.firstMatch(rest);
    if (named != null) {
      hops.add(
        TraceHop(
          number,
          host: named.group(1),
          ip: named.group(2),
          times: times,
        ),
      );
      continue;
    }
    final first = rest.split(RegExp(r'\s+')).first;
    hops.add(
      _bareIp.hasMatch(first)
          ? TraceHop(number, ip: first, times: times)
          : TraceHop(number, host: first, times: times),
    );
  }
  return TraceResult(
    target,
    hops: hops,
    error: hops.isEmpty ? _lastLine(output) : null,
  );
}

final _addressLine = RegExp(r'^Address(?:\s+\d+)?:?\s+(\S+)');
final _anyAddress = RegExp(r'Address(?:\s+\d+)?:?\s+(\S+)');
final _quad = RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$');

LookupResult parseLookup(String query, String output, int code) {
  String? server;
  var serverSeen = false;
  var serverAddressSkipped = false;
  var answers = false;
  final v4 = <String>[];
  final v6 = <String>[];
  final aliases = <String>[];

  void add(String raw) {
    final address = raw.split('#').first;
    if (address.contains(':')) {
      if (!v6.contains(address)) v6.add(address);
    } else if (_quad.hasMatch(address)) {
      if (!v4.contains(address)) v4.add(address);
    }
  }

  for (final raw in output.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('Server:')) {
      server = line.substring(line.indexOf(':') + 1).trim();
      serverSeen = true;
      continue;
    }
    if (line.startsWith('Name:') || line.toLowerCase().contains('answer:')) {
      answers = true;
    }
    if (line.contains('canonical name =') || line.contains('CNAME')) {
      final alias = line.contains('=')
          ? line.substring(line.indexOf('=') + 1).trim()
          : line.substring(line.indexOf('CNAME') + 5).trim();
      if (alias.isNotEmpty && !aliases.contains(alias)) aliases.add(alias);
      continue;
    }
    final address = _addressLine.firstMatch(line);
    if (address == null) continue;
    if (!answers && serverSeen && !serverAddressSkipped) {
      serverAddressSkipped = true;
      continue;
    }
    if (answers) add(address.group(1)!);
  }
  if (v4.isEmpty && v6.isEmpty) {
    final all = _anyAddress.allMatches(output).toList();
    for (final match in all.skip(server == null ? 0 : 1)) {
      final address = match.group(1)!.split('#').first;
      final list = address.contains(':') ? v6 : v4;
      if (!list.contains(address)) list.add(address);
    }
  }
  if (server != null && server.isEmpty) server = null;
  final success =
      (code == 0 && aliases.isNotEmpty) || v4.isNotEmpty || v6.isNotEmpty;
  return LookupResult(
    query,
    v4: v4,
    v6: v6,
    aliases: aliases,
    server: server,
    success: success,
    error: success
        ? null
        : output.trim().isEmpty
        ? 'No DNS records found'
        : _lastLine(output),
  );
}

int _prefix(String mask) {
  var bits = 0;
  for (final part in mask.split('.')) {
    var value = int.tryParse(part) ?? 0;
    while (value > 0) {
      bits += value & 1;
      value >>= 1;
    }
  }
  return bits;
}

List<RouteRow> moduleRoutes(ModuleData? data) {
  final routes = readMap(data?.status['routes']);
  final v4 = routes?['v4'];
  if (v4 is! List) return const [];
  return [
    for (final item in v4)
      if (readMap(item) case final row?)
        if (readString(row['destination']) case final destination?)
          RouteRow(
            destination == '0.0.0.0' && row['mask'] == '0.0.0.0'
                ? 'default'
                : '$destination/${_prefix(readString(row['mask']) ?? '')}',
            gateway: row['gateway'] == '0.0.0.0'
                ? null
                : readString(row['gateway']),
            iface: readString(row['iface']),
            table: 'main',
          ),
  ];
}

const _routeTypes = {
  'unicast',
  'unreachable',
  'blackhole',
  'prohibit',
  'throw',
  'multicast',
  'anycast',
};

List<RouteRow> ipRoutes(String text) {
  final rows = <RouteRow>[];
  for (final line in text.split('\n')) {
    final words = line.trim().split(RegExp(r'\s+'));
    if (words.first.isEmpty) continue;
    if (_routeTypes.contains(words.first)) words.removeAt(0);
    if (words.isEmpty || words.first == 'local' || words.first == 'broadcast') {
      continue;
    }
    String? after(String key) {
      final at = words.indexOf(key);
      return at >= 0 && at + 1 < words.length ? words[at + 1] : null;
    }

    final table = after('table');
    if (table == 'local') continue;
    rows.add(
      RouteRow(
        words.first,
        gateway: after('via'),
        iface: after('dev'),
        table: table ?? 'main',
      ),
    );
  }
  return rows;
}

List<NeighbourRow> moduleNeighbours(ModuleData? data) {
  final list = data?.status['neighbours'];
  if (list is! List) return const [];
  return [
    for (final item in list)
      if (readMap(item) case final row?)
        if (readString(row['ip']) case final ip?)
          NeighbourRow(
            ip,
            mac: readString(row['mac']),
            iface: readString(row['dev']),
            state: readString(row['state']) ?? '',
          ),
  ];
}

Conntrack? moduleConntrack(ModuleData? data) {
  final map = readMap(data?.status['conntrack']);
  final count = readInt(map?['count']);
  if (count == null) return null;
  return Conntrack(count, readInt(map?['max']));
}

class Tools {
  Tools(this.source, {this.ubus});

  final RouterSource source;
  final Ubus? ubus;

  static const _execTimeout = Duration(seconds: 20);

  Future<(String, int)> exec(String command, List<String> params) async {
    final bus = ubus;
    if (bus == null) throw CoreError.sessionLost();
    final reply = await bus.call('file', 'exec', {
      'command': command,
      'params': params,
    }, timeout: _execTimeout);
    return (
      '${readString(reply['stdout']) ?? ''}${readString(reply['stderr']) ?? ''}',
      readInt(reply['code']) ?? 0,
    );
  }

  Future<(String, int)> _diag(String tool, String host, {int? count}) async {
    final data = (await source.diag(tool, host, count: count)).data;
    return (data?.output ?? '', data?.code ?? 0);
  }

  Future<PingResult> ping(String host, {int count = 2}) async {
    final tool = isV6(host) ? 'ping6' : 'ping';
    var (output, code) = await _diag(tool, host, count: count);
    if (ubus != null && code != 0 && usageReply.hasMatch(output)) {
      (output, code) = await exec('/bin/$tool', ['-c', '$count', host]);
      if (tool == 'ping6' && code != 0 && usageReply.hasMatch(output)) {
        throw CoreError.notFound();
      }
    }
    return parsePing(host, output, code);
  }

  Future<TraceResult> trace(String host) async {
    final (output, _) = await _diag('traceroute', host);
    return parseTrace(host, output);
  }

  Future<LookupResult> lookup(String host) async {
    final (output, code) = await _diag('nslookup', host);
    return parseLookup(host, output, code);
  }

  Future<LookupResult> lookupAt(String domain, String server) async {
    if (ubus == null) return lookup(domain);
    (String, int) reply;
    try {
      reply = await exec('/usr/bin/nslookup', [domain, server]);
    } catch (_) {
      reply = await exec('/bin/nslookup', [domain, server]);
    }
    return parseLookup(domain, reply.$1, reply.$2);
  }

  Future<(String, int)> rawPing(List<String> params) {
    if (ubus == null) return _diag('ping', params.last, count: 1);
    return exec('/bin/ping', params);
  }
}
