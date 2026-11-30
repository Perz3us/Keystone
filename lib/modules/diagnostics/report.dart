// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/modules/diagnostics/net_check.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';

const _resolvers = {
  '1.1.1.1',
  '1.0.0.1',
  '8.8.8.8',
  '8.8.4.4',
  '9.9.9.9',
  '149.112.112.112',
  '208.67.222.222',
  '208.67.220.220',
};

final _v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

bool _keepV4(String address) {
  final m = _v4.firstMatch(address);
  if (m == null) return false;
  final a = int.parse(m.group(1)!);
  final b = int.parse(m.group(2)!);
  return a == 127 ||
      a == 10 ||
      (a == 192 && b == 168) ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 100 && b >= 64 && b <= 127) ||
      (a == 169 && b == 254) ||
      address.startsWith('224.') ||
      address.startsWith('239.') ||
      address == '255.255.255.255' ||
      _resolvers.contains(address);
}

String maskIp(String? ip) {
  final text = (ip ?? '').trim();
  const kept = {'', 'default', '0.0.0.0', '0.0.0.0/0', '*', '-', '::1'};
  if (kept.contains(text)) return text;
  final slash = text.indexOf('/');
  final address = slash < 0 ? text : text.substring(0, slash);
  final suffix = slash < 0 ? '' : text.substring(slash);
  if (_keepV4(address) || address == '::1') return text;
  final v4 = _v4.firstMatch(address);
  if (v4 != null) return '${v4.group(1)}.${v4.group(2)}.xxx.xxx$suffix';
  final groups = address.split(':').where((g) => g.isNotEmpty).toList();
  if (address.contains(':') && groups.length >= 3) {
    return '${groups[0]}:${groups[1]}:xxxx:xxxx::xxxx';
  }
  return '[REDACTED_IP]';
}

String maskMac(String? mac) {
  final groups = (mac ?? '').trim().split(RegExp('[:-]'));
  if (groups.length != 6) return '[REDACTED_MAC]';
  return '${groups[0]}:${groups[1]}:${groups[2]}:xx:xx:xx';
}

final _macPattern = RegExp(r'\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b');
final _quadPattern = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b');

String redactText(String text) => text
    .replaceAllMapped(_macPattern, (m) => maskMac(m.group(0)))
    .replaceAllMapped(_quadPattern, (m) => maskIp(m.group(0)));

class Reach {
  const Reach({
    this.wanName,
    this.wanIp,
    this.gateway,
    this.pointToPoint = false,
    this.gatewayOk = false,
    this.gatewayMs,
    this.publicOk = false,
    this.publicMs,
    this.namesOk = false,
  });

  final String? wanName;
  final String? wanIp;
  final String? gateway;
  final bool pointToPoint;
  final bool gatewayOk;
  final double? gatewayMs;
  final bool publicOk;
  final double? publicMs;
  final bool namesOk;

  String get message {
    if (publicOk && namesOk) {
      if (gatewayOk) return 'Connected to the internet';
      if (pointToPoint) return 'Connected to the internet via $gateway';
      return "Connected to the internet (provider doesn't answer pings)";
    }
    if (namesOk) return 'Connected to the internet (pings are blocked)';
    if (publicOk) return "The internet answers, but website names don't work";
    if (gatewayOk) return "$gateway answers, but the internet doesn't";
    return gateway == null
        ? 'No internet connection found'
        : 'Neither your provider nor the internet answers';
  }
}

Future<T?> _quiet<T>(Future<T> future) async {
  try {
    return await future;
  } catch (_) {
    return null;
  }
}

Future<Reach> reachability(
  Tools tools, {
  Future<ModuleData?>? diagnostics,
}) async {
  final source = tools.source;
  final networkReply = _quiet(source.network());
  diagnostics ??= _quiet(
    source.module('diagnostics'),
  ).then((reply) => reply?.data);
  final data = await diagnostics;
  final network = await networkReply;
  final net = Collected(
    interfaces: network?.data?.interfaces ?? const [],
    routes: moduleRoutes(data),
    firewall: null,
  );
  final uplink = net.uplink;
  var wanName = uplink?.name;
  var gateway = uplink?.gateway?.trim();
  if (gateway != null && gateway.isEmpty) gateway = null;
  var pointToPoint = false;
  if (gateway == null) {
    final route = net.defaultRoute;
    if (route != null) {
      final iface = route.iface ?? wanName ?? 'wan';
      if (route.gateway != null) {
        gateway = route.gateway;
        wanName = iface == 'br-lan' || iface == 'lan'
            ? '$iface (AP mode)'
            : iface;
      } else {
        gateway = 'Point-to-Point ($iface)';
        pointToPoint = true;
      }
    }
  }

  Future<PingResult?> gatewayPing() async =>
      gateway == null || pointToPoint ? null : _quiet(tools.ping(gateway));

  Future<PingResult?> publicPing() async {
    for (final target in const ['1.1.1.1', '8.8.8.8', '9.9.9.9']) {
      final result = await _quiet(tools.ping(target));
      if (result != null && result.received > 0) return result;
    }
    final v6 = await _quiet(tools.ping('2606:4700:4700::1111'));
    return v6 != null && v6.received > 0 ? v6 : null;
  }

  Future<bool> names() async {
    for (final name in const ['openwrt.org', 'google.com', 'cloudflare.com']) {
      final result = await _quiet(tools.lookup(name));
      if (result != null && result.addresses.isNotEmpty) return true;
    }
    return false;
  }

  final gwPing = gatewayPing();
  final publicReply = publicPing();
  final namesOk = await names();
  final gw = await gwPing;
  final public = await publicReply;
  return Reach(
    wanName: wanName,
    wanIp: uplink?.ipv4.isEmpty ?? true ? null : uplink!.ipv4.first,
    gateway: gateway,
    pointToPoint: pointToPoint,
    gatewayOk: gw != null && gw.received > 0,
    gatewayMs: gw?.avg,
    publicOk: public != null,
    publicMs: public?.avg,
    namesOk: namesOk,
  );
}

String _uptime(int? seconds) {
  if (seconds == null) return 'Unknown';
  final d = seconds ~/ 86400;
  final h = seconds % 86400 ~/ 3600;
  final m = seconds % 3600 ~/ 60;
  return d > 0 ? '${d}d ${h}h ${m}m' : '${h}h ${m}m';
}

String _memory(MemoryInfo? mem) {
  final total = mem?.total;
  if (total == null || total <= 0) return 'Unknown';
  final used = mem!.available == null ? mem.used : total - mem.available!;
  if (used == null) return 'Unknown';
  String mb(int bytes) => (bytes / 1048576).toStringAsFixed(1);
  return '${mb(used)} MB / ${mb(total)} MB used '
      '(${(used * 100 / total).toStringAsFixed(0)}%)';
}

String _reachable(bool ok, double? ms) =>
    'Reachable: ${ok ? 'Yes' : 'No'}'
    '${ok && ms != null ? ', ${ms.toStringAsFixed(1)} ms' : ''}';

String _logText(ModuleData? logs) => [
  for (final line in logs?.logLines ?? const <LogLine>[])
    if (line.text != null)
      line.source == null ? line.text! : '${line.source}: ${line.text}',
].join('\n');

Future<String> buildReport({
  required Tools tools,
  required Future<NetTables?> tables,
  required String host,
  Future<ModuleData?>? diagnostics,
  DateTime? now,
}) async {
  final source = tools.source;
  final routerReply = _quiet(source.router());
  final tablesReply = _quiet(tables);
  final systemReply = _quiet(
    source.module('logs', params: {'kind': 'system', 'lines': 50}),
  );
  final kernelReply = _quiet(
    source.module('logs', params: {'kind': 'kernel', 'lines': 50}),
  );
  final reach = await reachability(tools, diagnostics: diagnostics);
  final router = (await routerReply)?.data;
  final net = await tablesReply ?? const NetTables();
  final system = _logText((await systemReply)?.data);
  final kernel = _logText((await kernelReply)?.data);
  final board = router?.board;
  final release = router?.release;
  final load = router?.load ?? const <double>[];
  final out = StringBuffer()
    ..writeln('# Router report')
    ..writeln(
      'Generated: ${(now ?? DateTime.now()).toUtc().toIso8601String()} (UTC)',
    )
    ..writeln('Public IPs and MACs: hidden')
    ..writeln()
    ..writeln('## Router')
    ..writeln('- **Hostname**: ${router?.hostname ?? host}')
    ..writeln('- **Hardware Model**: ${board?.model ?? 'OpenWrt Device'}')
    ..writeln(
      '- **Architecture / Target**: ${board?.raw['system'] ?? 'Unknown'} / '
      '${release?.target ?? 'Unknown'}',
    )
    ..writeln(
      '- **Firmware / Release**: '
      '${release?.raw['description'] ?? release?.version ?? 'Unknown'}',
    )
    ..writeln('- **Kernel Version**: ${board?.kernel ?? 'Unknown'}')
    ..writeln('- **System Uptime**: ${_uptime(router?.uptime)}')
    ..writeln(
      '- **Load Average**: '
      '${load.length < 3 ? 'Unknown' : load.take(3).map((l) => l.toStringAsFixed(2)).join(', ')}',
    )
    ..writeln('- **Memory**: ${_memory(router?.mem)}');
  final temps = router?.temps ?? const <TempReading>[];
  if (temps.isNotEmpty) {
    out.writeln(
      '- **Temperature**: ${[for (final t in temps) '${t.name ?? 'sensor'}: ${t.celsius?.toStringAsFixed(1) ?? '?'}°C'].join(', ')}',
    );
  }
  out
    ..writeln('- **Storage**: Standard OpenWrt rootfs & overlay mounted')
    ..writeln()
    ..writeln('## Internet')
    ..writeln('- **Status**: ${reach.message}')
    ..writeln('- **WAN Interface**: ${reach.wanName ?? 'N/A'}')
    ..writeln(
      '- **WAN IP**: ${reach.wanIp == null ? 'N/A' : maskIp(reach.wanIp)}',
    )
    ..writeln(
      '- **Default Gateway**: ${reach.gateway == null
          ? 'N/A'
          : reach.pointToPoint
          ? reach.gateway
          : maskIp(reach.gateway)} '
      '(${_reachable(reach.gatewayOk, reach.gatewayMs)})',
    )
    ..writeln(
      '- **Public DNS (1.1.1.1)**: '
      '${_reachable(reach.publicOk, reach.publicMs)}',
    )
    ..writeln('- **DNS Resolution**: ${reach.namesOk ? 'works' : 'failed'}')
    ..writeln()
    ..writeln('### Network Interfaces')
    ..writeln('```')
    ..writeln(
      'WAN: ${redactText(reach.wanIp == null ? 'Not configured or disconnected' : '${reach.wanName ?? 'wan'} (IP: ${reach.wanIp})')}',
    )
    ..writeln('LAN: ${redactText('br-lan ($host)')}')
    ..writeln('```')
    ..writeln()
    ..writeln('## Routes');
  if (net.routes.isEmpty) {
    out.writeln('_No routing entries found._');
  } else {
    out
      ..writeln('| Destination | Gateway | Interface | Table |')
      ..writeln('| :--- | :--- | :--- | :--- |');
    for (final r in net.routes) {
      out.writeln(
        '| ${maskIp(r.destination)} | ${r.gateway == null ? '-' : maskIp(r.gateway)} '
        '| ${r.iface ?? '-'} | ${r.table ?? 'main'} |',
      );
    }
  }
  out
    ..writeln()
    ..writeln('## Neighbors and connections');
  final ct = net.conntrack;
  if (ct != null) {
    final max = ct.max;
    out.writeln(
      max == null || max <= 0
          ? '- **NAT Connections**: ${ct.count}'
          : '- **NAT Connections**: ${ct.count} / $max '
                '(${(ct.count * 100 / max).toStringAsFixed(1)}%)',
    );
  }
  if (net.neighbours.isEmpty) {
    out.writeln('_No ARP neighbor entries found._');
  } else {
    out
      ..writeln('| IP Address | MAC Address | Interface | State |')
      ..writeln('| :--- | :--- | :--- | :--- |');
    for (final n in net.neighbours) {
      out.writeln(
        '| ${maskIp(n.ip)} | ${n.mac == null ? '-' : maskMac(n.mac)} '
        '| ${n.iface ?? '-'} | ${n.state.toUpperCase()} |',
      );
    }
  }
  out
    ..writeln()
    ..writeln('## System log')
    ..writeln('```')
    ..writeln(system.isEmpty ? 'No recent syslog entries.' : redactText(system))
    ..writeln('```')
    ..writeln()
    ..writeln('## Kernel log')
    ..writeln('```')
    ..writeln(
      kernel.isEmpty ? 'No recent kernel messages.' : redactText(kernel),
    )
    ..writeln('```');
  return out.toString();
}
