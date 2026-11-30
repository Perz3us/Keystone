import 'dart:convert';

import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/devices.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

const List<String> watchUbus = <String>[
  'luci-rpc',
  'luci',
  'iwinfo',
  'qmodem',
  'luci.bandix',
  'luci.wol',
  'luci.advanced-reboot',
  'fxs',
  'modem-sip',
  'aw1000-voice',
  'tailscale',
  'mwan3',
  'keystone.history',
  'keystone.alerts',
  'keystone.devices',
  'keystone.cellguard',
];

const List<String> watchConfigs = <String>[
  'wireless',
  'dhcp',
  'firewall',
  'qmodem',
  '5gmodem',
  'sqm',
  'adguardhome',
  'ddns',
  'openvpn',
  'wireguard',
  'tailscale',
  'passwall',
  'passwall2',
  'nextdns',
  'cloudflared',
  'https-dns-proxy',
  'stubby',
  'smartdns',
  'nlbwmon',
  'bandix',
  'keystone-history',
  'keystone-alerts',
];

const List<String> watchBins = <String>[
  'ookla-speedtest',
  'etherwake',
  'fw_printenv',
  'sysupgrade',
  'nlbw',
  'mmcli',
  'tailscale',
  'AdGuardHome',
  'traceroute',
  'nslookup',
];

class ModemStack {
  ModemStack(this.source, this.modems);

  final String source;
  final List<Json> modems;
}

Future<String?> findBin(Rpc rpc, String name) async {
  final paths = <String>[
    '/usr/bin/$name',
    '/usr/sbin/$name',
    '/bin/$name',
    '/sbin/$name',
    if (name == 'AdGuardHome') ...[
      '/opt/AdGuardHome/AdGuardHome',
      '/usr/bin/AdGuardHome/AdGuardHome',
    ],
  ];
  for (final path in paths) {
    if (await rpc.exists(path, strict: true)) return path;
  }
  return null;
}

Future<String> pkgEngine(Rpc rpc) {
  return rpc.session<String>('pkg', () async {
    final features = await rpc.features();
    if (features?['apk'] == true) return 'apk';
    if (features?['opkg'] == true) return 'opkg';
    if (features?['apk'] == false && features?['opkg'] == false) return 'none';
    if (await rpc.exists('/lib/apk/db/installed', strict: true)) return 'apk';
    if (await rpc.exists('/usr/lib/opkg/status', strict: true)) return 'opkg';
    return 'none';
  });
}

Future<String> firewallKind(Rpc rpc) {
  return rpc.session<String>('firewall', () async {
    final features = await rpc.features();
    if (features != null && features['firewall4'] is bool) {
      return features['firewall4'] == true ? 'fw4' : 'fw3';
    }
    if (await rpc.exists('/sbin/fw4', strict: true)) return 'fw4';
    final values = await rpc.soft(() => rpc.uci('firewall'));
    if (values != null && jsonEncode(values).contains('nftables')) return 'fw4';
    return 'fw3';
  });
}

Future<List<Json>?> _metricsModems(Rpc rpc) async {
  final (entries, error) = await rpc.attempt(() => rpc.dir('/tmp/5gmodem'));
  if (error != null) {
    if (error.kind == CoreErrorKind.timeout ||
        error.kind == CoreErrorKind.badReply) {
      throw error;
    }
    return null;
  }
  final ids = <String>[
    for (final entry in entries!)
      if (RegExp(
            r'^metrics_(.+)\.json$',
          ).firstMatch(readString(entry['name']) ?? '')
          case final m?)
        m.group(1)!,
  ];
  if (ids.isEmpty) return null;
  ids.sort();
  return Future.wait(
    ids.map((id) async {
      final text = await rpc.opt(
        () => rpc.read('/tmp/5gmodem/metrics_$id.json'),
      );
      String? model;
      if (text != null) {
        try {
          model = cleanText(readMap(decodeJson(text))?['modem']);
        } on CoreError {
          model = null;
        }
      }
      return <String, Object?>{'id': id, 'label': model ?? id};
    }),
  );
}

Future<List<Json>> _qmodemDevices(Rpc rpc) async {
  final values = await rpc.soft(() => rpc.uci('qmodem'));
  return <Json>[
    for (final section in uciSections(values, type: 'modem-device'))
      <String, Object?>{
        'id': section['.name'],
        'label':
            cleanText(section['name']) ??
            cleanText(section['alias']) ??
            section['.name'],
      },
  ];
}

Future<List<Json>> _mmcliModems(Rpc rpc) async {
  final (text, err) = await rpc.attempt(
    () => rpc.exec('/usr/bin/mmcli', ['-L', '-J']),
  );
  if (err?.kind == CoreErrorKind.timeout) throw err!;
  if (text == null) return <Json>[];
  try {
    final list = readMap(decodeJson(text))?['modem-list'];
    return <Json>[
      if (list is List)
        for (final path in list)
          if (RegExp(r'(\d+)$').firstMatch('$path') case final m?)
            <String, Object?>{'id': m.group(1), 'label': m.group(1)},
    ];
  } on CoreError {
    return <Json>[];
  }
}

Future<ModemStack> detectModem(Rpc rpc) {
  return rpc.session<ModemStack>('modem', () async {
    final metrics = await _metricsModems(rpc);
    if (metrics != null) return ModemStack('5gmodem', metrics);
    if (await rpc.has('qmodem', strict: true)) {
      return ModemStack('qmodem', await _qmodemDevices(rpc));
    }
    if (await rpc.exists('/usr/share/qmodem/modem_ctrl.sh', strict: true)) {
      final devices = await _qmodemDevices(rpc);
      if (devices.isNotEmpty) return ModemStack('qmodem_script', devices);
    }
    if (await rpc.exists('/usr/bin/mmcli', strict: true)) {
      return ModemStack('modemmanager', await _mmcliModems(rpc));
    }
    return ModemStack('none', <Json>[]);
  });
}

Future<List<String>> _presentUbus(Rpc rpc, Set<String>? objects) async {
  if (objects != null) {
    return <String>[
      for (final name in watchUbus)
        if (objects.contains(name)) name,
      if (objects.any((o) => o.startsWith('hostapd.'))) 'hostapd',
    ];
  }
  final checks = await Future.wait(watchUbus.map(rpc.has));
  final present = <String>[
    for (var i = 0; i < watchUbus.length; i++)
      if (checks[i]) watchUbus[i],
  ];
  final status = await rpc.opt(() => wirelessStatus(rpc));
  final ifnames = <String>[];
  for (final radio in status?.values ?? const <Object?>[]) {
    final list = readMap(radio)?['interfaces'];
    if (list is! List) continue;
    for (final iface in list) {
      final name = readString(readMap(iface)?['ifname']);
      if (name != null) ifnames.add(name);
    }
  }
  final hostapd = await Future.wait(ifnames.map((i) => rpc.has('hostapd.$i')));
  if (hostapd.any((h) => h)) present.add('hostapd');
  return present;
}

Future<Json> buildInfo(Rpc rpc) async {
  final configs = rpc.src('configs', () => rpc.call('uci', 'configs'));
  final board = rpc.src('board', () => rpc.sysBoard());
  final all = rpc.src('ubus', () => rpc.allObjects());
  final engine = rpc.src('pkg', () => pkgEngine(rpc));
  final firewall = rpc.src('firewall', () => firewallKind(rpc));
  final stack = rpc.src('modem', () => detectModem(rpc));
  final network = rpc.opt(() => rpc.uci('network'));
  final bins = rpc.src(
    'bins',
    () => Future.wait(
      watchBins.map(
        (name) async => await findBin(rpc, name) == null ? null : name,
      ),
    ),
  );

  await Future.wait<Object?>([
    configs,
    board,
    all,
    engine,
    firewall,
    stack,
    network,
    bins,
  ]);
  final present = await _presentUbus(rpc, await all);
  final configNames = readStrings((await configs)?['configs']).toSet();
  final presentConfigs = <String>[
    for (final name in watchConfigs)
      if (configNames.contains(name)) name,
  ];
  if (!presentConfigs.contains('wireguard') &&
      uciSections(
        await network,
        type: 'interface',
      ).any((s) => s['proto'] == 'wireguard')) {
    presentConfigs.add('wireguard');
  }
  final stackValue = await stack;
  return <String, Object?>{
    'api': <int>[],
    'methods': <String>[],
    ...releaseBoard(await board),
    'pkg': await engine ?? 'none',
    'firewall': await firewall ?? 'fw3',
    'modem': stackValue?.source ?? 'none',
    'modems': stackValue?.modems ?? <Json>[],
    'ubus': present,
    'configs': presentConfigs,
    'bins': (await bins)?.whereType<String>().toList() ?? <String>[],
  };
}
