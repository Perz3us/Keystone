import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

const Set<String> _mobileProtos = <String>{
  'qmi',
  'qmiraw',
  'mbim',
  'ncm',
  '3g',
  'modemmanager',
  'qmodem',
  'wwan',
};

const Set<String> _vpnProtos = <String>{
  'wireguard',
  'openvpn',
  'vpnc',
  'pptp',
  'l2tp',
  '6in4',
  '6to4',
  '6rd',
  'tailscale',
  'zerotier',
};

bool isMobileIface(Json iface) {
  final proto = readString(iface['proto']) ?? '';
  final name = readString(iface['interface']) ?? '';
  return _mobileProtos.contains(proto) ||
      RegExp(r'^(wwan|mobile|modem|5g|lte)').hasMatch(name);
}

bool isVpnProto(String? proto) {
  if (proto == null) return false;
  return _vpnProtos.contains(proto) ||
      proto.startsWith('gre') ||
      proto.startsWith('vti');
}

List<Json> interfaces(Json dump) {
  final list = dump['interface'];
  if (list is! List) return <Json>[];
  return <Json>[for (final entry in list) ?readMap(entry)];
}

Json? defaultRoute(Json iface) {
  final routes = iface['route'];
  if (routes is! List) return null;
  for (final route in routes) {
    final map = readMap(route);
    if (map != null &&
        map['target'] == '0.0.0.0' &&
        readInt(map['mask']) == 0) {
      return map;
    }
  }
  return null;
}

Json? chooseWan(List<Json> all) {
  final usable = all
      .where(
        (iface) =>
            !isVpnProto(readString(iface['proto'])) &&
            readString(iface['interface']) != 'loopback',
      )
      .toList();
  for (final iface in usable) {
    if (iface['up'] == true && isMobileIface(iface)) return iface;
  }
  for (final iface in usable) {
    if (iface['up'] != false && defaultRoute(iface) != null) return iface;
  }
  return null;
}

String? ifaceDevice(Json iface) =>
    readString(iface['l3_device']) ?? readString(iface['device']);

String? firstV4(Json iface) {
  final list = iface['ipv4-address'];
  if (list is! List) return null;
  for (final entry in list) {
    final address = readString(readMap(entry)?['address']);
    if (address != null) return address;
  }
  return null;
}

String? firstGlobalV6(Json iface) {
  final candidates = <String>[];
  final addresses = iface['ipv6-address'];
  if (addresses is List) {
    for (final entry in addresses) {
      final address = readString(readMap(entry)?['address']);
      if (address != null) candidates.add(address);
    }
  }
  final prefixes = iface['ipv6-prefix-assignment'];
  if (prefixes is List) {
    for (final entry in prefixes) {
      final local = readMap(readMap(entry)?['local-address']);
      final address = readString(local?['address']);
      if (address != null) candidates.add(address);
    }
  }
  for (final address in candidates) {
    if (isGlobalV6(address)) return address;
  }
  return null;
}

List<String> addressList(Object? value, {bool v6 = false}) {
  final out = <String>[];
  if (value is! List) return out;
  for (final entry in value) {
    final map = readMap(entry);
    final address = readString(map?['address']);
    final mask = readInt(map?['mask']);
    if (address == null) continue;
    out.add(mask == null ? address : '$address/$mask');
  }
  return out;
}

Json internetOf(Json? wan) {
  if (wan == null) return <String, Object?>{'up': false};
  return prune(<String, Object?>{
    'up': wan['up'] == true,
    'iface': readString(wan['interface']),
    'device': ifaceDevice(wan),
    'proto': readString(wan['proto']),
    'ipv4': firstV4(wan),
    'ipv6': firstGlobalV6(wan),
    'gateway': readString(defaultRoute(wan)?['nexthop']),
    'dns': readStrings(wan['dns-server']).isEmpty
        ? null
        : readStrings(wan['dns-server']),
    'uptime': readInt(wan['uptime']),
  });
}

Json? wanBytes(Json? wan, Json devices) {
  if (wan == null) return null;
  final device = ifaceDevice(wan);
  final stats = readMap(readMap(devices[device])?['statistics']);
  final rx = readInt(stats?['rx_bytes']);
  final tx = readInt(stats?['tx_bytes']);
  if (rx == null || tx == null) return null;
  return <String, Object?>{'rx': rx, 'tx': tx};
}
