import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/devices.dart';
import 'package:keystone/core/source/rpcd/info.dart';
import 'package:keystone/core/source/rpcd/router.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/rpcd/wan.dart';
import 'package:keystone/core/source/rpcd/wifi.dart';

const Map<String, List<String>> moduleConfigs = <String, List<String>>{
  'wireless': ['wireless'],
  'firewall': ['firewall'],
  'services': [
    'dhcp',
    'system',
    'ddns',
    'https-dns-proxy',
    'stubby',
    'smartdns',
    'nextdns',
    'cloudflared',
  ],
  'vpn': ['network', 'openvpn', 'tailscale', 'nextdns', 'cloudflared'],
  'packages': [],
  'backup': [],
  'reboot': [],
  'parental': ['parental', 'firewall', 'dhcp'],
  'diagnostics': ['network'],
  'sqm': ['sqm'],
  'adguard': ['adguardhome', 'dhcp'],
  'logs': [],
  'storage': [],
  'system': [],
  'passwall': ['passwall', 'passwall2'],
  'phone': ['modem-sip', 'modem_sip'],
  'tools': ['etherwake'],
  'bandix': ['bandix'],
};

final RegExp _grepPattern = RegExp(r'^[A-Za-z0-9 ._:-]{1,40}$');

CoreError badParam(String text) =>
    CoreError.agent(AgentErrorCode.badParam, text);

CoreError unsupported(String text) =>
    CoreError.agent(AgentErrorCode.unsupported, text);

class ModuleParams {
  ModuleParams(this.kind, this.lines, this.grep);

  final String kind;
  final int lines;
  final String? grep;
}

ModuleParams validateModule(String id, Map<String, Object?> params) {
  if (!moduleConfigs.containsKey(id)) throw badParam('unknown module id');
  var kind = 'system';
  var lines = 300;
  String? grep;
  if (id == 'logs') {
    final k = params['kind'];
    if (k != null) {
      if (k != 'system' && k != 'kernel') {
        throw badParam('kind must be system or kernel');
      }
      kind = k as String;
    }
    final l = params['lines'];
    if (l != null) {
      final n = readInt(l);
      if (n == null || n < 1 || n > 1000) {
        throw badParam('lines must be 1 to 1000');
      }
      lines = n;
    }
    final g = params['grep'];
    if (g != null) {
      if (g is! String || !_grepPattern.hasMatch(g)) {
        throw badParam('grep has characters that are not allowed');
      }
      grep = g;
    }
  }
  return ModuleParams(kind, lines, grep);
}

bool _isVpnSection(Json? section) {
  final type = readString(section?['.type']) ?? '';
  return type.startsWith('wireguard_') ||
      (type == 'interface' && isVpnProto(readString(section?['proto'])));
}

Json maskConfig(Json values) {
  final out = <String, Object?>{};
  for (final entry in values.entries) {
    final section = readMap(entry.value);
    if (section == null) continue;
    final masked = <String, Object?>{};
    for (final option in section.entries) {
      if (option.key.startsWith('.') || !isSecretOption(option.key)) {
        masked[option.key] = option.value;
        continue;
      }
      final value = option.value;
      final empty =
          value == null || value == '' || (value is List && value.isEmpty);
      if (!empty) masked[option.key] = '__set__';
    }
    out[entry.key] = masked;
  }
  return out;
}

Future<Json> buildModule(
  Rpc rpc,
  String id,
  ModuleParams params,
  ModemStack? caps,
) async {
  final wanted = moduleConfigs[id]!;
  if (id == 'adguard' && await findBin(rpc, 'AdGuardHome') == null) {
    throw unsupported('AdGuard Home is not installed.');
  }
  if (id == 'phone' && !(await rpc.has('fxs') || await rpc.has('modem-sip'))) {
    throw unsupported('No phone service.');
  }
  final loaded = await Future.wait(
    wanted.map((name) => rpc.src(null, () async => rpc.uci(name))),
  );
  final configs = <String, Object?>{};
  for (var i = 0; i < wanted.length; i++) {
    final values = loaded[i];
    if (values == null) continue;
    final shown = id == 'vpn' && wanted[i] == 'network'
        ? <String, Object?>{
            for (final entry in values.entries)
              if (_isVpnSection(readMap(entry.value))) entry.key: entry.value,
          }
        : values;
    configs[wanted[i]] = maskConfig(shown);
  }
  if (rpc.allFailed) throw rpc.firstError!;
  if (id == 'passwall' && configs.isEmpty) {
    throw unsupported('Passwall is not installed.');
  }
  if (wanted.length == 1 && configs.isEmpty && id != 'tools') {
    throw unsupported('The ${wanted.first} config is not on this router.');
  }
  final status = await _status(rpc, id, params, configs, caps);
  return <String, Object?>{'id': id, 'configs': configs, 'status': status};
}

Future<Json> _status(
  Rpc rpc,
  String id,
  ModuleParams params,
  Json configs,
  ModemStack? caps,
) async {
  switch (id) {
    case 'wireless':
      final wifi = await buildWifi(rpc);
      return <String, Object?>{
        'radios': wifi['radios'],
        'networks': wifi['networks'],
      };
    case 'firewall':
      final fw = readMap(configs['firewall']) ?? <String, Object?>{};
      int count(String type) =>
          fw.values.where((s) => readMap(s)?['.type'] == type).length;
      return <String, Object?>{
        'backend': await firewallKind(rpc),
        'rules': count('rule'),
        'redirects': count('redirect'),
        'forwardings': count('forwarding'),
        'zones': <String>[
          for (final s in fw.values)
            if (readMap(s)?['.type'] == 'zone' &&
                readString(readMap(s)?['name']) != null)
              readString(readMap(s)?['name'])!,
        ],
      };
    case 'services':
      return _services(rpc);
    case 'vpn':
      return _vpn(rpc);
    case 'packages':
      return _packages(rpc);
    case 'backup':
      return _backup(rpc);
    case 'reboot':
      return _reboot(rpc);
    case 'parental':
      return <String, Object?>{};
    case 'diagnostics':
      return _diagnostics(rpc);
    case 'sqm':
      final dir = await rpc.opt(() => rpc.dir('/var/run/sqm'));
      final dump = await rpc.opt(() => rpc.ifaceDump());
      return prune(<String, Object?>{
        'running': dir == null
            ? null
            : <String>[
                for (final e in dir)
                  if (readString(e['name']) case final name?)
                    if (name.endsWith('.state'))
                      name.substring(0, name.length - 6),
              ],
        'interfaces': dump == null
            ? null
            : <String>[
                for (final i in interfaces(dump))
                  if (readString(i['interface']) != null &&
                      i['interface'] != 'loopback')
                    i['interface'] as String,
              ],
      });
    case 'adguard':
      return _adguard(rpc, configs);
    case 'logs':
      return _logs(rpc, params);
    case 'storage':
      final rows = await rpc.opt(() => mounts(rpc));
      final block = await rpc.opt(() => rpc.exec('/sbin/block', ['info']));
      return prune(<String, Object?>{
        'mounts': rows,
        'block': block == null ? null : _block(block),
      });
    case 'system':
      final status = await buildRouter(rpc, caps);
      final top = await rpc.opt(() => rpc.exec('/bin/top', ['-b', '-n', '1']));
      if (top != null) status['processes'] = _top(top);
      return status;
    case 'passwall':
      final kind = configs.containsKey('passwall2') ? 'passwall2' : 'passwall';
      final service = await rpc.serviceList(kind);
      final global = uciSections(
        readMap(configs[kind]),
      ).where((s) => s['.name'] == 'global');
      return prune(<String, Object?>{
        'kind': kind,
        'running': service == null ? null : serviceRunning(service, kind),
        'node': global.isEmpty ? null : readString(global.first['tcp_node']),
      });
    case 'phone':
      final out = <String, Object?>{};
      for (final object in const ['fxs', 'modem-sip']) {
        if (!await rpc.has(object)) continue;
        final reply = await rpc.opt(() => rpc.call(object, 'status'));
        if (reply != null) out[object == 'fxs' ? 'fxs' : 'sip'] = reply;
      }
      return out;
    case 'tools':
      final bins = await rpc.opt(() => findBin(rpc, 'etherwake'));
      final leases = await rpc.opt(() => loadLeases(rpc));
      return prune(<String, Object?>{
        'wol': bins != null || await rpc.has('luci.wol'),
        'hosts': leases == null
            ? null
            : <Json>[
                for (final l in leases)
                  prune(<String, Object?>{
                    'mac': l.mac,
                    'ipv4': l.v4,
                    'name': l.hostname,
                  }),
              ],
      });
    default:
      final service = await rpc.serviceList('bandix');
      final installed = await rpc.opt(() => _installed(rpc));
      String? version;
      for (final p in installed ?? const <Json>[]) {
        final name = readString(p['name']) ?? '';
        if (name == 'bandix' || name == 'luci-app-bandix') {
          version = readString(p['version']);
          break;
        }
      }
      return prune(<String, Object?>{
        'running': service == null ? null : serviceRunning(service, 'bandix'),
        'version': version,
      });
  }
}

Future<Json> _services(Rpc rpc) async {
  final results = await Future.wait<Object?>([
    rpc.opt(() => rpc.exec('/bin/ls', ['/etc/init.d'])),
    rpc.opt(() => rpc.dir('/etc/rc.d')),
    rpc.opt(() => rpc.call('service', 'list')),
    rpc.opt(() => rpc.read('/etc/crontabs/root')),
    rpc.opt(() => loadLeases(rpc)),
  ]);
  final enabled = <String>{};
  for (final e in (results[1] as List<Json>?) ?? const <Json>[]) {
    final m = RegExp(r'^S\d+(.+)$').firstMatch(readString(e['name']) ?? '');
    if (m != null) enabled.add(m.group(1)!);
  }
  final names = results[0] == null
      ? enabled.toList()
      : (results[0] as String)
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
  final running = results[2] as Json?;
  return prune(<String, Object?>{
    'services': (results[0] == null && results[1] == null)
        ? null
        : <Json>[
            for (final name in names)
              prune(<String, Object?>{
                'name': name,
                'enabled': enabled.contains(name),
                'running': running == null
                    ? null
                    : serviceRunning(running, name),
              }),
          ],
    'cron':
        results[3] ?? await rpc.opt(() => rpc.exec('/usr/bin/crontab', ['-l'])),
    'leases_count': (results[4] as List<Lease>?)?.length,
  });
}

Future<String?> _tailscaleBin(Rpc rpc) async {
  for (final path in const ['/usr/sbin/tailscale', '/usr/bin/tailscale']) {
    if (await rpc.exists(path)) return path;
  }
  return null;
}

Future<Json> _vpn(Rpc rpc) async {
  const daemons = ['openvpn', 'tailscale', 'nextdns', 'cloudflared'];
  final results = await Future.wait<Object?>([
    rpc.opt(() => rpc.exec('/usr/bin/wg', ['show', 'all', 'dump'])),
    _tailscaleBin(rpc).then(
      (bin) async => bin == null
          ? null
          : rpc.opt(() => rpc.exec(bin, ['status', '--json'])),
    ),
    for (final d in daemons) rpc.serviceList(d),
  ]);
  final out = <String, Object?>{};
  final wg = results[0] as String?;
  if (wg != null) {
    final peers = <Json>[];
    for (final line in wg.split('\n')) {
      final p = line.split('\t');
      if (p.length < 9) continue;
      peers.add(
        prune(<String, Object?>{
          'interface': p[0],
          'public_key': p[1],
          'endpoint': cleanText(p[3]) == '(none)' ? null : cleanText(p[3]),
          'latest_handshake': int.tryParse(p[5]),
          'rx': int.tryParse(p[6]),
          'tx': int.tryParse(p[7]),
        }),
      );
    }
    out['wireguard'] = peers;
  }
  final ts = results[1] as String?;
  if (ts != null) {
    final map = readMap(await rpc.opt<Object?>(() async => decodeJson(ts)));
    final self = readMap(map?['Self']);
    out['tailscale'] = prune(<String, Object?>{
      'ips': self?['TailscaleIPs'] is List
          ? readStrings(self!['TailscaleIPs'])
          : null,
      'online': self?['Online'] is bool ? self!['Online'] : null,
      'backend_state': readString(map?['BackendState']),
      'host_name': readString(self?['HostName']),
      'peers': readMap(map?['Peer'])?.length,
    });
  }
  final service = results[2] as Json?;
  if (service != null) {
    final instances = readMap(readMap(service['openvpn'])?['instances']);
    out['openvpn'] = <String, Object?>{
      'running': serviceRunning(service, 'openvpn'),
      'instances': <String>[
        for (final e in (instances ?? const <String, Object?>{}).entries)
          if (readMap(e.value)?['running'] == true) e.key,
      ],
    };
  }
  final running = <String, Object?>{
    for (var i = 1; i < daemons.length; i++)
      if (results[i + 2] case final Json reply)
        daemons[i]: serviceRunning(reply, daemons[i]),
  };
  if (running.isNotEmpty) out['services'] = running;
  return out;
}

Future<List<Json>> _installed(Rpc rpc) async {
  final apk = await rpc.opt(() => rpc.read('/lib/apk/db/installed'));
  if (apk != null) return parsePackages(apk, apk: true);
  return parsePackages(await rpc.read('/usr/lib/opkg/status'), apk: false);
}

Future<Json> _packages(Rpc rpc) async {
  final results = await Future.wait<Object?>([
    pkgEngine(rpc),
    rpc.opt(() => rpc.sysInfo()),
    rpc.opt(() => _installed(rpc)),
  ]);
  final free = readInt(readMap((results[1] as Json?)?['root'])?['free']);
  return prune(<String, Object?>{
    'engine': results[0],
    'free_bytes': free == null ? null : free * 1024,
    'installed': results[2],
  });
}

Future<Json> _backup(Rpc rpc) async {
  final results = await Future.wait<Object?>([
    rpc.opt(() => rpc.sysBoard()),
    rpc.opt(() => rpc.sysInfo()),
    rpc.exists('/sbin/sysupgrade'),
    rpc.opt(() => rpc.exec('/sbin/sysupgrade', ['-l'])),
  ]);
  final board = results[0] as Json?;
  final free = readInt(readMap((results[1] as Json?)?['root'])?['free']);
  final list = results[3] as String?;
  return prune(<String, Object?>{
    'board': readString(board?['board_name']),
    'release': readString(readMap(board?['release'])?['version']),
    'sysupgrade': results[2],
    'flash_free': free == null ? null : free * 1024,
    'backup_files': list?.split('\n').where((l) => l.trim().isNotEmpty).length,
  });
}

Future<Json> _reboot(Rpc rpc) async {
  if (!await rpc.exists('/usr/sbin/fw_printenv')) return <String, Object?>{};
  final text = await rpc.opt(() => rpc.exec('/usr/sbin/fw_printenv', []));
  if (text == null) return <String, Object?>{};
  final env = <String, Object?>{};
  for (final line in text.split('\n')) {
    final at = line.indexOf('=');
    if (at <= 0) continue;
    final key = line.substring(0, at);
    if (RegExp('boot|part|active|version').hasMatch(key)) {
      env[key] = line.substring(at + 1);
    }
  }
  return <String, Object?>{'env': env};
}

String _hexV4(String hex) {
  if (hex.length != 8) return hex;
  final bytes = <int>[
    for (var i = 6; i >= 0; i -= 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
  return bytes.join('.');
}

String _hexV6(String hex) {
  if (hex.length != 32) return hex;
  return <String>[
    for (var i = 0; i < 32; i += 4) hex.substring(i, i + 4),
  ].join(':');
}

Future<Json> _diagnostics(Rpc rpc) async {
  final results = await Future.wait<Object?>([
    rpc.opt(() => rpc.read('/proc/net/route')),
    rpc.opt(() => rpc.read('/proc/net/ipv6_route')),
    rpc.opt(() => loadNeighbours(rpc)),
    rpc.opt(() => rpc.read('/proc/sys/net/netfilter/nf_conntrack_count')),
    rpc.opt(() => rpc.read('/proc/sys/net/netfilter/nf_conntrack_max')),
    rpc.opt(() async {
      final (a, _) = await rpc.attempt(
        () => rpc.read('/tmp/resolv.conf.d/resolv.conf.auto'),
      );
      return a ?? await rpc.read('/tmp/resolv.conf.auto');
    }),
  ]);
  final v4 = results[0] as String?;
  final v6 = results[1] as String?;
  final routes = <String, Object?>{};
  if (v4 != null) {
    routes['v4'] = <Json>[
      for (final line in v4.split('\n').skip(1))
        if (line.trim().split(RegExp(r'\s+')) case final p when p.length >= 8)
          prune(<String, Object?>{
            'iface': p[0],
            'destination': _hexV4(p[1]),
            'gateway': _hexV4(p[2]),
            'mask': _hexV4(p[7]),
            'metric': int.tryParse(p[6]),
          }),
    ];
  }
  if (v6 != null) {
    routes['v6'] = <Json>[
      for (final line in v6.split('\n'))
        if (line.trim().split(RegExp(r'\s+')) case final p when p.length >= 10)
          prune(<String, Object?>{
            'destination':
                '${_hexV6(p[0])}/${int.tryParse(p[1], radix: 16) ?? 0}',
            'gateway': _hexV6(p[4]),
            'iface': p[9],
          }),
    ];
  }
  final neigh = results[2] as List<Neigh>?;
  final count = int.tryParse(((results[3] as String?) ?? '').trim());
  final max = int.tryParse(((results[4] as String?) ?? '').trim());
  final resolv = results[5] as String?;
  return prune(<String, Object?>{
    'routes': routes.isEmpty ? null : routes,
    'neighbours': neigh == null
        ? null
        : <Json>[
            for (final n in neigh)
              prune(<String, Object?>{
                'ip': n.addr,
                'mac': n.mac,
                'state': n.state,
                'dev': n.dev,
              }),
          ],
    'conntrack': count == null && max == null
        ? null
        : prune(<String, Object?>{'count': count, 'max': max}),
    'dns_servers': resolv == null
        ? null
        : <String>[
            for (final line in resolv.split('\n'))
              if (RegExp(r'^nameserver\s+(\S+)').firstMatch(line.trim())
                  case final m?)
                m.group(1)!,
          ],
  });
}

Future<Json> _adguard(Rpc rpc, Json configs) async {
  final bin = await findBin(rpc, 'AdGuardHome');
  final service = await rpc.serviceList('adguardhome');
  final version = bin == null
      ? null
      : await rpc.opt(() => rpc.exec(bin, ['--version']));
  final sections = uciSections(readMap(configs['adguardhome']));
  String? path;
  for (final s in sections) {
    path ??= readString(s['config_file']) ?? readString(s['configpath']);
  }
  int? web;
  int? dns;
  if (path != null) {
    final yaml = await rpc.opt(() => rpc.read(path!));
    if (yaml != null) {
      final bind = RegExp(r'bind_port:\s*(\d+)').firstMatch(yaml);
      final address = RegExp(r'address:\s*[\w.\[\]:]*:(\d+)').firstMatch(yaml);
      web = int.tryParse(bind?.group(1) ?? address?.group(1) ?? '');
      final section = RegExp(
        r'^dns:\s*\n((?:[ \t].*\n?)+)',
        multiLine: true,
      ).firstMatch(yaml);
      final port = RegExp(
        r'^\s+port:\s*(\d+)',
        multiLine: true,
      ).firstMatch(section?.group(1) ?? '');
      dns = int.tryParse(port?.group(1) ?? '');
    }
  }
  return prune(<String, Object?>{
    'installed': bin != null,
    'running': service == null ? null : serviceRunning(service, 'adguardhome'),
    'version': version?.trim().split('\n').first,
    'config_path': path,
    'web_port': web,
    'dns_port': dns,
  });
}

Future<Json> _logs(Rpc rpc, ModuleParams params) async {
  final text = params.kind == 'kernel'
      ? await rpc.exec('/bin/dmesg', [])
      : await rpc.exec('/sbin/logread', ['-l', '${params.lines}']);
  final localtime = readInt((await rpc.opt(() => rpc.sysInfo()))?['localtime']);
  final nowEpoch = rpc.clock().millisecondsSinceEpoch ~/ 1000;
  final offset = localtime == null
      ? 0
      : ((localtime - nowEpoch) / 900).round() * 900;
  var lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
  final grep = params.grep?.toLowerCase();
  if (grep != null) {
    lines = lines.where((l) => l.toLowerCase().contains(grep)).toList();
  }
  if (lines.length > params.lines) {
    lines = lines.sublist(lines.length - params.lines);
  }
  final parsed = <Json>[];
  for (final line in lines.take(1000)) {
    if (params.kind == 'kernel') {
      final m = RegExp(r'^\[\s*([\d.]+)\]\s*(.*)$').firstMatch(line);
      parsed.add(
        prune(<String, Object?>{
          'ts': m == null ? null : double.parse(m.group(1)!).floor(),
          'uptime': m == null ? null : double.parse(m.group(1)!),
          'stamp': m?.group(1),
          'source': 'kernel',
          'text': m?.group(2) ?? line,
          'line': line,
        }),
      );
      continue;
    }
    final m = RegExp(
      r'^\w{3} (\w{3})\s+(\d+) (\d\d):(\d\d):(\d\d) (\d{4}) (\w+)\.(\w+) ([^:\s]+?)(?:\[\d+\])?: (.*)$',
    ).firstMatch(line);
    if (m == null) {
      parsed.add(<String, Object?>{'text': line, 'line': line});
      continue;
    }
    const months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months.indexOf(m.group(1)!) + 1;
    final stamp = month == 0
        ? null
        : DateTime.utc(
                    int.parse(m.group(6)!),
                    month,
                    int.parse(m.group(2)!),
                    int.parse(m.group(3)!),
                    int.parse(m.group(4)!),
                    int.parse(m.group(5)!),
                  ).millisecondsSinceEpoch ~/
                  1000 -
              offset;
    parsed.add(
      prune(<String, Object?>{
        'ts': stamp,
        'level': m.group(8),
        'source': m.group(9),
        'text': m.group(10),
        'line': line,
      }),
    );
  }
  return <String, Object?>{'lines': parsed, 'count': parsed.length};
}

List<Json> _block(String text) {
  final out = <Json>[];
  for (final line in text.split('\n')) {
    final at = line.indexOf(':');
    if (at <= 0) continue;
    final entry = <String, Object?>{'device': line.substring(0, at)};
    for (final m in RegExp(r'(\w+)="([^"]*)"').allMatches(line.substring(at))) {
      entry[m.group(1)!.toLowerCase()] = m.group(2);
    }
    out.add(entry);
  }
  return out;
}

List<Json> _top(String text) {
  final lines = text.split('\n');
  final headerAt = lines.indexWhere(
    (l) => l.contains('PID') && l.contains('COMMAND'),
  );
  if (headerAt < 0) return <Json>[];
  final header = lines[headerAt].trim().split(RegExp(r'\s+'));
  final pid = header.indexOf('PID');
  final cpu = header.contains('%CPU')
      ? header.indexOf('%CPU')
      : header.indexOf('CPU');
  final rss = header.indexOf('RSS');
  final cmd = header.indexOf('COMMAND');
  final out = <Json>[];
  for (final line in lines.skip(headerAt + 1)) {
    final p = line.trim().split(RegExp(r'\s+'));
    if (p.length <= cmd || cpu < 0) continue;
    final usage = double.tryParse(p[cpu].replaceAll('%', ''));
    final id = int.tryParse(p[pid]);
    if (usage == null || id == null) continue;
    out.add(
      prune(<String, Object?>{
        'pid': id,
        'name': p.sublist(cmd).join(' '),
        'cpu_pct': usage,
        'rss': rss >= 0 ? int.tryParse(p[rss]) : null,
      }),
    );
  }
  out.sort(
    (a, b) => (b['cpu_pct'] as double).compareTo(a['cpu_pct'] as double),
  );
  return out.take(15).toList();
}
