import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/rpcd/wan.dart';

const List<String> _leaseFiles = <String>[
  '/tmp/dhcp.leases',
  '/var/dhcp.leases',
  '/tmp/dnsmasq.leases',
  '/var/lib/misc/dnsmasq.leases',
];

const Set<String> _liveStates = <String>{
  'REACHABLE',
  'DELAY',
  'PROBE',
  'PERMANENT',
  'ARP',
};

const Set<String> _allStates = <String>{
  'REACHABLE',
  'DELAY',
  'PROBE',
  'STALE',
  'FAILED',
  'INCOMPLETE',
  'PERMANENT',
  'NOARP',
  'ARP',
};

class Lease {
  Lease(this.mac);

  final String mac;
  String? v4;
  final List<String> v6 = <String>[];
  String? hostname;
  int? expires;
}

class Neigh {
  Neigh(this.mac, this.addr, this.state, this.used, this.dev);

  final String mac;
  final String addr;
  final String state;
  final int? used;
  final String? dev;
}

class Station {
  Station(this.mac, this.ifname);

  final String mac;
  final String ifname;
  String? section;
  String? ssid;
  String? band;
  int? signal;
  int? noise;
  int? rxRate;
  int? txRate;
  int? rxBytes;
  int? txBytes;
  int? connected;
}

class DhcpInfo {
  DhcpInfo(this.statics, this.apMode);

  final Map<String, Json> statics;
  final bool apMode;
}

class Merged {
  Merged(this.devices, this.apMode, this.usable);

  final List<Json> devices;
  final bool? apMode;
  final bool usable;

  int get online => devices.where((d) => d['online'] == true).length;
}

Future<Json> wirelessStatus(Rpc rpc) =>
    rpc.memo<Json>('wireless.status', () async {
      try {
        return await rpc.call('network.wireless', 'status');
      } on CoreError catch (e) {
        if (e.kind != CoreErrorKind.denied) rethrow;
        return rpc.call('luci-rpc', 'getWirelessDevices');
      }
    });

String? bandOf(String? band, {int? channel, int? freq}) {
  final value = band?.toLowerCase();
  if (value == '2g' || value == '5g' || value == '6g' || value == '60g') {
    return value;
  }
  if (channel != null && channel <= 14) return '2g';
  if (freq != null) {
    if (freq < 3000) return '2g';
    if (freq >= 5925) return '6g';
  }
  if (channel != null || freq != null) return '5g';
  return null;
}

List<Json> apInterfaces(Json status) {
  final out = <Json>[];
  for (final radio in status.values) {
    final map = readMap(radio);
    if (map == null) continue;
    final config = readMap(map['config']);
    final interfaces = map['interfaces'];
    if (interfaces is! List) continue;
    for (final entry in interfaces) {
      final iface = readMap(entry);
      final ifaceConfig = readMap(iface?['config']);
      final ifname = readString(iface?['ifname']);
      if (iface == null || ifname == null || ifaceConfig?['mode'] != 'ap') {
        continue;
      }
      out.add(<String, Object?>{
        'ifname': ifname,
        'section': readString(iface['section']),
        'ssid': readString(ifaceConfig?['ssid']),
        'band': bandOf(
          readString(config?['band']),
          channel: readInt(config?['channel']),
        ),
        'up': map['up'] == true,
      });
    }
  }
  return out;
}

List<Lease> _parseLeaseFile(String text) {
  final out = <Lease>[];
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 3) continue;
    final mac = normMac(parts[1]);
    if (mac == null) continue;
    final lease = Lease(mac);
    final ip = parts[2];
    if (ip.contains(':')) {
      lease.v6.add(ip);
    } else {
      lease.v4 = ip;
    }
    if (parts.length > 3 && parts[3] != '*') lease.hostname = parts[3];
    final expiry = int.tryParse(parts[0]);
    if (expiry != null && expiry > 0) lease.expires = expiry;
    out.add(lease);
  }
  return out;
}

Future<List<Lease>> loadLeases(Rpc rpc) async {
  CoreError? error;
  final known = rpc.state.winners['lease'];
  for (final path in <String>[
    ?known,
    ..._leaseFiles.where((p) => p != known),
  ]) {
    final (text, failure) = await rpc.attempt(() => rpc.read(path));
    if (text != null) {
      rpc.state.winners['lease'] = path;
      return _parseLeaseFile(text);
    }
    error ??= failure;
  }
  if (!await rpc.has('luci-rpc')) throw error ?? CoreError.notFound();
  final reply = await rpc.call('luci-rpc', 'getDHCPLeases');
  final out = <String, Lease>{};
  final v4 = reply['dhcp_leases'];
  if (v4 is List) {
    for (final entry in v4) {
      final map = readMap(entry);
      final mac = normMac(map?['macaddr']);
      if (map == null || mac == null) continue;
      final lease = out.putIfAbsent(mac, () => Lease(mac));
      lease.v4 = readString(map['ipaddr']);
      lease.hostname = readString(map['hostname']);
      final left = readInt(map['expires']);
      if (left != null && left >= 0) {
        lease.expires = rpc.clock().millisecondsSinceEpoch ~/ 1000 + left;
      }
    }
  }
  final v6 = reply['dhcp6_leases'];
  if (v6 is List) {
    for (final entry in v6) {
      final map = readMap(entry);
      final mac = normMac(map?['mac'] ?? map?['macaddr']);
      if (map == null || mac == null) continue;
      final lease = out.putIfAbsent(mac, () => Lease(mac));
      lease.v6.addAll(stringList(map['ip6addrs'] ?? map['ip6addr']));
      lease.hostname ??= readString(map['hostname']);
    }
  }
  return out.values.toList();
}

Future<Map<String, Json>?> loadHints(Rpc rpc) async {
  if (!await rpc.has('luci-rpc')) return null;
  final reply = await rpc.call('luci-rpc', 'getHostHints');
  final out = <String, Json>{};
  for (final entry in reply.entries) {
    final mac = normMac(entry.key);
    final map = readMap(entry.value);
    if (mac != null && map != null) out[mac] = map;
  }
  return out;
}

Future<DhcpInfo?> loadDhcp(Rpc rpc) async {
  final values = await rpc.uci('dhcp');
  final statics = <String, Json>{};
  for (final host in uciSections(values, type: 'host')) {
    for (final raw in stringList(host['mac'])) {
      final mac = normMac(raw);
      if (mac != null) statics[mac] = host;
    }
  }
  final lan = uciSections(
    values,
    type: 'dhcp',
  ).where((s) => s['.name'] == 'lan' || s['interface'] == 'lan');
  return DhcpInfo(statics, lan.isEmpty || flag(lan.first['ignore']));
}

Future<Map<String, String>> loadEthers(Rpc rpc) async {
  final text = await rpc.read('/etc/ethers');
  final out = <String, String>{};
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('#')) continue;
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length < 2) continue;
    final mac = normMac(parts[0]);
    if (mac == null) continue;
    if (!RegExp(r'^[\d.]+$').hasMatch(parts[1]) && !parts[1].contains(':')) {
      out[mac] = parts[1];
    }
  }
  return out;
}

List<Neigh> parseNeighbours(String text) {
  final out = <Neigh>[];
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    final at = parts.indexOf('lladdr');
    if (parts.length < 4 || at < 0 || at + 1 >= parts.length) continue;
    final mac = normMac(parts[at + 1]);
    if (mac == null) continue;
    final dev = parts.indexOf('dev');
    final used = RegExp(r'used (\d+)/(\d+)/(\d+)').firstMatch(line);
    int? smallest;
    if (used != null) {
      smallest = [
        1,
        2,
        3,
      ].map((i) => int.parse(used.group(i)!)).reduce((a, b) => a < b ? a : b);
    }
    final states = parts.where((p) => _allStates.contains(p));
    out.add(
      Neigh(
        mac,
        parts[0],
        states.isEmpty ? '' : states.last,
        smallest,
        dev >= 0 && dev + 1 < parts.length ? parts[dev + 1] : null,
      ),
    );
  }
  return out;
}

List<Neigh> parseArp(String text) {
  final out = <Neigh>[];
  final lines = text.split('\n');
  for (var i = 1; i < lines.length; i++) {
    final parts = lines[i].trim().split(RegExp(r'\s+'));
    if (parts.length < 6) continue;
    final mac = normMac(parts[3]);
    if (mac == null) continue;
    out.add(
      Neigh(
        mac,
        parts[0],
        ((int.tryParse(parts[2].replaceFirst('0x', ''), radix: 16) ?? 0) & 2) !=
                0
            ? 'ARP'
            : 'FAILED',
        null,
        parts[5],
      ),
    );
  }
  return out;
}

bool _wanLike(Json iface) {
  final name = readString(iface['interface']) ?? '';
  if (name == 'loopback' || name == 'lan') return false;
  if (isVpnProto(readString(iface['proto']))) return false;
  const protos = {'dhcp', 'dhcpv6', 'pppoe', 'qmi', 'mbim', 'ncm', '3g'};
  return defaultRoute(iface) != null ||
      isMobileIface(iface) ||
      protos.contains(readString(iface['proto']));
}

Future<bool Function(Neigh)> _lanFilter(Rpc rpc) async {
  final dump = await rpc.opt(() => rpc.ifaceDump());
  if (dump == null) {
    final wan = RegExp(r'^(wan|pppoe-|wwan|rmnet|usb|3g-|qmi|mhi)');
    return (n) => n.dev == null || !wan.hasMatch(n.dev!);
  }
  Iterable<String> devsOf(Json iface) => [
    ?readString(iface['l3_device']),
    ?readString(iface['device']),
  ];
  final all = interfaces(dump);
  final lan = <String>{
    for (final iface in all)
      for (final dev in devsOf(iface))
        if (!_wanLike(iface) &&
            (readString(iface['interface']) == 'lan' || dev.startsWith('br-')))
          dev,
  };
  final blocked = <String>{
    for (final iface in all)
      if (_wanLike(iface)) ...devsOf(iface),
  }.difference(lan);
  return (n) => n.dev == null || !blocked.contains(n.dev);
}

Future<List<Neigh>> loadNeighbours(Rpc rpc) async {
  CoreError? error;
  final known = rpc.state.winners['ip'];
  const paths = ['/sbin/ip', '/usr/sbin/ip', '/bin/ip'];
  for (final path in <String>[?known, ...paths.where((p) => p != known)]) {
    final (text, failure) = await rpc.attempt(
      () => rpc.exec(path, const ['-s', 'neigh', 'show']),
    );
    if (text != null) {
      rpc.state.winners['ip'] = path;
      return parseNeighbours(text).where(await _lanFilter(rpc)).toList();
    }
    error ??= failure;
  }
  final (arp, failure) = await rpc.attempt(() => rpc.read('/proc/net/arp'));
  if (arp != null) return parseArp(arp).where(await _lanFilter(rpc)).toList();
  throw failure ?? error ?? CoreError.notFound();
}

List<Station> _fromHostapd(Json reply, Json ap) {
  final clients = readMap(reply['clients']);
  final out = <Station>[];
  if (clients == null) return out;
  for (final entry in clients.entries) {
    final mac = normMac(entry.key);
    final map = readMap(entry.value);
    if (mac == null || map == null) continue;
    final station = Station(mac, ap['ifname'] as String);
    final rate = readMap(map['rate']);
    final bytes = readMap(map['bytes']);
    station
      ..signal = readInt(map['signal'])
      ..rxRate = (readInt(rate?['rx']) ?? 0) ~/ 100
      ..txRate = (readInt(rate?['tx']) ?? 0) ~/ 100
      ..rxBytes = readInt(bytes?['rx'])
      ..txBytes = readInt(bytes?['tx']);
    if (station.rxRate == 0) station.rxRate = null;
    if (station.txRate == 0) station.txRate = null;
    out.add(station);
  }
  return out;
}

List<Station> _fromIwinfo(Json reply, Json ap) {
  final results = reply['results'];
  final out = <Station>[];
  if (results is! List) return out;
  for (final entry in results) {
    final map = readMap(entry);
    final mac = normMac(map?['mac']);
    if (map == null || mac == null) continue;
    final rx = readMap(map['rx']);
    final tx = readMap(map['tx']);
    out.add(
      Station(mac, ap['ifname'] as String)
        ..signal = readInt(map['signal'])
        ..noise = readInt(map['noise'])
        ..connected = readInt(map['connected_time'])
        ..rxRate = readInt(rx?['rate'])
        ..txRate = readInt(tx?['rate'])
        ..rxBytes = readInt(rx?['bytes'])
        ..txBytes = readInt(tx?['bytes']),
    );
  }
  return out;
}

List<Station> _fromIwinfoText(String text, Json ap) {
  final out = <Station>[];
  Station? current;
  for (final line in text.split('\n')) {
    final head = RegExp(
      r'^([0-9A-Fa-f:]{17})\s+(-?\d+) dBm / (-?\d+) dBm',
    ).firstMatch(line.trim());
    if (head != null) {
      final mac = normMac(head.group(1));
      current = mac == null ? null : Station(mac, ap['ifname'] as String);
      if (current != null) {
        current
          ..signal = int.parse(head.group(2)!)
          ..noise = int.parse(head.group(3)!);
        out.add(current);
      }
      continue;
    }
    final rate = RegExp(r'^(RX|TX):\s*([\d.]+) MBit/s').firstMatch(line.trim());
    if (rate != null && current != null) {
      final kbit = (double.parse(rate.group(2)!) * 1000).round();
      if (rate.group(1) == 'RX') {
        current.rxRate = kbit;
      } else {
        current.txRate = kbit;
      }
    }
  }
  return out;
}

Future<List<Station>> _stationsOf(Rpc rpc, Json ap) async {
  final ifname = ap['ifname'] as String;
  CoreError? error;
  if (await rpc.has('hostapd.$ifname')) {
    final (reply, failure) = await rpc.attempt(
      () => rpc.call('hostapd.$ifname', 'get_clients'),
    );
    if (reply != null) return _fromHostapd(reply, ap);
    error ??= failure;
  }
  if (await rpc.has('iwinfo')) {
    final (reply, failure) = await rpc.attempt(
      () => rpc.call('iwinfo', 'assoclist', {'device': ifname}),
    );
    if (reply != null) return _fromIwinfo(reply, ap);
    error ??= failure;
  }
  final (text, failure) = await rpc.attempt(
    () => rpc.exec('/usr/bin/iwinfo', [ifname, 'assoclist']),
  );
  if (text != null) return _fromIwinfoText(text, ap);
  throw error ?? failure ?? CoreError.notFound();
}

Future<List<Station>> loadStations(Rpc rpc) {
  return rpc.memo<List<Station>>('stations', () async {
    final aps = apInterfaces(await wirelessStatus(rpc));
    final lists = await Future.wait(
      aps.map((ap) async {
        final (stations, error) = await rpc.attempt(() => _stationsOf(rpc, ap));
        if (stations != null) {
          for (final station in stations) {
            station
              ..section = ap['section'] as String?
              ..ssid = ap['ssid'] as String?
              ..band = ap['band'] as String?;
          }
        }
        return (stations, error);
      }),
    );
    final failed = lists.where((r) => r.$1 == null).toList();
    if (aps.isNotEmpty && failed.length == lists.length) {
      throw failed.first.$2!;
    }
    return <Station>[for (final result in lists) ...?result.$1];
  });
}

String stopDate(DateTime end) => end.toUtc().toIso8601String().substring(0, 19);

bool blockEnded(Object? stop, DateTime now) {
  final text = readString(stop)?.trim() ?? '';
  if (text.isEmpty) return false;
  final at = DateTime.tryParse(
    '${text.length == 10 ? '${text}T00:00:00' : text.replaceFirst(' ', 'T')}Z',
  );
  return at != null && !at.isAfter(now.toUtc());
}

Future<Set<String>> loadPaused(Rpc rpc) async {
  final values = await rpc.uci('firewall');
  final out = <String>{};
  for (final rule in uciSections(values, type: 'rule')) {
    final name = readString(rule['name']) ?? '';
    final target = (readString(rule['target']) ?? '').toUpperCase();
    if (rule['enabled'] == '0') continue;
    if (blockEnded(rule['stop_date'], DateTime.now())) continue;
    if (!name.startsWith('Pause_Internet_') &&
        !const {'DROP', 'REJECT', 'STOP'}.contains(target)) {
      continue;
    }
    for (final raw in stringList(rule['src_mac'])) {
      final mac = normMac(raw);
      if (mac != null) out.add(mac);
    }
  }
  return out;
}

Future<Set<String>> loadBanned(Rpc rpc) async {
  final values = await rpc.uci('wireless');
  final out = <String>{};
  for (final iface in uciSections(values, type: 'wifi-iface')) {
    if (iface['macfilter'] != 'deny') continue;
    for (final raw in stringList(iface['maclist'])) {
      final mac = normMac(raw);
      if (mac != null) out.add(mac);
    }
  }
  return out;
}

Future<List<Json>?> loadBandix(Rpc rpc) async {
  if (!await rpc.has('luci.bandix')) return null;
  return rpc.memo<List<Json>>('bandix', () async {
    final reply = await rpc.call('luci.bandix', 'getStatus');
    final list = reply['d'];
    if (list is! List) throw CoreError.badReply();
    return <Json>[
      for (final entry in list)
        if (readMap(entry) case final map?)
          if (normMac(map['mac']) != null) map,
    ];
  });
}

Future<Map<String, String>> loadNames(Rpc rpc) async {
  final results = await Future.wait<Object?>([
    rpc.opt<List<Lease>>(() => loadLeases(rpc)),
    rpc.opt<Map<String, Json>?>(() => loadHints(rpc)),
    rpc.opt<DhcpInfo?>(() => loadDhcp(rpc)),
  ]);
  final names = <String, String>{};
  final hints = results[1] as Map<String, Json>?;
  hints?.forEach((mac, hint) {
    final name = readString(hint['name']);
    if (name != null) names[mac] = name;
  });
  for (final lease in (results[0] as List<Lease>?) ?? const <Lease>[]) {
    if (lease.hostname != null) names[lease.mac] = lease.hostname!;
  }
  final dhcp = results[2] as DhcpInfo?;
  dhcp?.statics.forEach((mac, host) {
    final name = readString(host['name']);
    if (name != null) names[mac] = name;
  });
  return names;
}

int? _lastSeen(Object? value) {
  final raw = readInt(value);
  if (raw == null || raw <= 0) return null;
  return raw > 100000000000 ? raw ~/ 1000 : raw;
}

Future<Merged> mergeDevices(Rpc rpc, {bool record = true}) async {
  String? sec(String name) => record ? name : null;
  final results = await Future.wait<Object?>([
    rpc.src(sec('leases'), () => loadLeases(rpc)),
    rpc.opt<Map<String, Json>?>(() => loadHints(rpc)),
    rpc.opt<DhcpInfo?>(() => loadDhcp(rpc)),
    record
        ? rpc.opt(() => loadEthers(rpc))
        : Future<Map<String, String>?>.value(),
    rpc.src(sec('neighbours'), () => loadNeighbours(rpc)),
    rpc.src(sec('wifi'), () => loadStations(rpc)),
    record ? rpc.opt(() => loadPaused(rpc)) : Future<Set<String>?>.value(),
    record ? rpc.opt(() => loadBanned(rpc)) : Future<Set<String>?>.value(),
    rpc.opt<List<Json>?>(() => loadBandix(rpc)),
  ]);
  final leases = results[0] as List<Lease>?;
  final hints = results[1] as Map<String, Json>?;
  final dhcp = results[2] as DhcpInfo?;
  final ethers = results[3] as Map<String, String>?;
  final neighbours = results[4] as List<Neigh>?;
  final stations = results[5] as List<Station>?;
  final paused = results[6] as Set<String>?;
  final banned = results[7] as Set<String>?;
  final bandix = results[8] as List<Json>?;

  final leaseOf = <String, Lease>{
    for (final lease in leases ?? const <Lease>[]) lease.mac: lease,
  };
  final neighOf = <String, List<Neigh>>{};
  for (final neigh in neighbours ?? const <Neigh>[]) {
    neighOf.putIfAbsent(neigh.mac, () => <Neigh>[]).add(neigh);
  }
  final stationOf = <String, Station>{
    for (final station in stations ?? const <Station>[]) station.mac: station,
  };
  final bandixOf = <String, Json>{
    for (final entry in bandix ?? const <Json>[])
      if (entry['conn'] != 'router') normMac(entry['mac'])!: entry,
  };

  final known = <String>{
    ...leaseOf.keys,
    ...?dhcp?.statics.keys,
    ...bandixOf.keys,
    ...stationOf.keys,
    for (final entry in neighOf.entries)
      if (entry.value.any(
        (n) => n.state != 'FAILED' && n.state != 'INCOMPLETE',
      ))
        entry.key,
  };

  final devices = <Json>[];
  for (final mac in known) {
    final lease = leaseOf[mac];
    final host = dhcp?.statics[mac];
    final hint = hints?[mac];
    final station = stationOf[mac];
    final flow = bandixOf[mac];
    final neighs = neighOf[mac] ?? const <Neigh>[];
    final staticName = host == null ? null : readString(host['name']);
    final name =
        staticName ??
        lease?.hostname ??
        readString(hint?['name']) ??
        ethers?[mac];

    final v4 = <String>[
      ?lease?.v4,
      ?readString(host?['ip']),
      for (final n in neighs)
        if (!n.addr.contains(':')) n.addr,
      ?readString(flow?['ip4']),
      ...readStrings(hint?['ipaddrs']),
    ];
    final v6 = <String>{
      ...?lease?.v6.where(isGlobalV6),
      for (final n in neighs)
        if (isGlobalV6(n.addr)) n.addr,
      ...readStrings(flow?['ip6']).where(isGlobalV6),
      ...readStrings(hint?['ip6addrs']).where(isGlobalV6),
    };

    final rateDown = readDouble(flow?['t_rx_r']);
    final rateUp = readDouble(flow?['t_tx_r']);
    final staleUsed = neighs
        .where((n) => n.state == 'STALE' && n.used != null)
        .map((n) => n.used!)
        .toList();
    final neighOnline =
        neighs.any((n) => _liveStates.contains(n.state)) ||
        (staleUsed.isNotEmpty &&
            staleUsed.reduce((a, b) => a < b ? a : b) <= 300);
    final online =
        station != null ||
        neighOnline ||
        (rateDown ?? 0) > 0 ||
        (rateUp ?? 0) > 0;
    final wired =
        neighOnline && station == null && neighs.any((n) => n.dev != null);

    final entry = <String, Object?>{
      'mac': mac,
      'ipv4': v4.isEmpty ? null : v4.first,
      'ipv6': v6.isEmpty ? null : v6.toList(),
      'name': name,
      'hostname': lease?.hostname,
      'online': online,
      'conn': station != null ? 'wifi' : (wired ? 'wired' : 'unknown'),
    };
    if (station != null) {
      entry
        ..['ssid'] = station.ssid
        ..['iface'] = station.section
        ..['band'] = station.band
        ..['signal'] = station.signal
        ..['noise'] = station.noise
        ..['rx_rate'] = station.rxRate
        ..['tx_rate'] = station.txRate
        ..['connected'] = station.connected;
    }
    final rx = station?.rxBytes ?? readInt(flow?['t_rx_b']);
    final tx = station?.txBytes ?? readInt(flow?['t_tx_b']);
    if (rx != null && tx != null) {
      entry['bytes'] = <String, Object?>{'rx': rx, 'tx': tx};
    }
    if (rateDown != null && rateUp != null) {
      entry['rates'] = <String, Object?>{'down': rateDown, 'up': rateUp};
    }
    if (host != null) {
      entry['lease'] = prune(<String, Object?>{
        'static': true,
        'static_name': staticName,
      });
    } else if (lease?.expires != null) {
      entry['lease'] = <String, Object?>{'expires': lease!.expires};
    }
    if (paused != null) entry['paused'] = paused.contains(mac);
    if (banned != null) entry['banned'] = banned.contains(mac);
    if (!online) entry['last_seen'] = _lastSeen(flow?['last']);
    devices.add(prune(entry));
  }

  devices.sort((a, b) {
    final onlineA = a['online'] == true;
    if (onlineA != (b['online'] == true)) return onlineA ? -1 : 1;
    final nameA = (a['name'] as String?)?.toLowerCase();
    final nameB = (b['name'] as String?)?.toLowerCase();
    if (nameA != nameB) {
      if (nameA == null) return 1;
      if (nameB == null) return -1;
      final byName = nameA.compareTo(nameB);
      if (byName != 0) return byName;
    }
    return (a['mac'] as String).compareTo(b['mac'] as String);
  });

  return Merged(
    devices,
    dhcp?.apMode,
    leases != null || neighbours != null || stations != null || bandix != null,
  );
}

Future<Json> buildDevices(Rpc rpc, {required bool offline}) async {
  final merged = await mergeDevices(rpc);
  var list = merged.devices;
  if (!offline) list = list.where((d) => d['online'] == true).toList();
  if (list.length > 512) list = list.sublist(0, 512);
  return prune(<String, Object?>{'devices': list, 'ap_mode': merged.apMode});
}

final RegExp macParam = RegExp(r'^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$');

Future<Json> buildDevice(Rpc rpc, String mac) async {
  final wanted = mac.toLowerCase();
  final merged = await mergeDevices(rpc);
  if (rpc.allFailed) throw rpc.firstError!;
  final found = merged.devices.where((d) => d['mac'] == wanted);
  if (found.isEmpty) {
    throw CoreError.notFound(agentCode: AgentErrorCode.notFound);
  }
  final device = Json.of(found.first);
  device['vendor_oui'] = wanted.substring(0, 8);
  if (await rpc.has('keystone.devices')) {
    final usage = await rpc.opt(() => rpc.call('keystone.devices', 'usage'));
    final rows = usage?['devices'];
    if (rows is List) {
      for (final row in rows) {
        final map = readMap(row);
        if (map == null || normMac(map['mac']) != wanted) continue;
        device['usage'] = prune(<String, Object?>{
          'period_start': readString(usage?['period_start']),
          'down': readInt(map['down']),
          'up': readInt(map['up']),
          'days': map['days'] is List ? map['days'] : null,
        });
      }
    }
  }
  return device;
}
