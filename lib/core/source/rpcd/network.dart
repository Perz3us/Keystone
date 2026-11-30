import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/rpcd/wan.dart';

String _kind(Json iface, Json devices) {
  final name = readString(iface['interface']) ?? '';
  final device = readMap(devices[ifaceDevice(iface)]);
  final members = readStrings(device?['bridge-members']);
  if (name == 'lan' || members.any((m) => m.startsWith('lan'))) return 'lan';
  if (isMobileIface(iface)) return 'mobile';
  if (isVpnProto(readString(iface['proto']))) return 'vpn';
  if (defaultRoute(iface) != null || name.startsWith('wan')) return 'wan';
  return 'other';
}

Json _port(String name, Json devices) {
  final device = readMap(devices[name]);
  if (device == null) return <String, Object?>{'name': name, 'up': false};
  final speed = RegExp(
    r'^(\d+)([FHfh])?',
  ).firstMatch(readString(device['speed']) ?? '');
  return prune(<String, Object?>{
    'name': name,
    'up': device['up'] == true && device['carrier'] != false,
    'speed': speed == null ? null : int.parse(speed.group(1)!),
    'duplex': speed?.group(2) == null
        ? null
        : (speed!.group(2)!.toLowerCase() == 'f' ? 'full' : 'half'),
  });
}

Future<List<Json>> swconfigPorts(Rpc rpc) async {
  final model = await rpc.switchModel();
  if (model == 'dsa' || !await rpc.has('luci')) return <Json>[];
  final reply = await rpc.opt(
    () => rpc.call('luci', 'getSwconfigPortState', {'switch': 'switch0'}),
  );
  final list = reply?['result'] ?? reply?['ports'];
  final out = <Json>[];
  if (list is! List) return out;
  for (final entry in list) {
    final map = readMap(entry);
    final port = readInt(map?['port']);
    if (map == null || port == null) continue;
    final duplex = map['duplex'];
    out.add(
      prune(<String, Object?>{
        'name': 'port$port',
        'up': flag(map['link']),
        'speed': readInt(map['speed']),
        'duplex': duplex == null ? null : (flag(duplex) ? 'full' : 'half'),
      }),
    );
  }
  return out;
}

Future<Json> buildNetwork(Rpc rpc) async {
  final portsF = swconfigPorts(
    rpc,
  ).then<List<Json>>((ports) => ports, onError: (Object _) => <Json>[]);
  final results = await Future.wait<Json?>([
    rpc.src('interfaces', () => rpc.ifaceDump()),
    rpc.src('devices', () => rpc.call('network.device', 'status')),
  ]);
  final dump = results[0];
  final devices = results[1] ?? <String, Object?>{};
  final all = dump == null ? <Json>[] : interfaces(dump);
  final wan = chooseWan(all);
  final switchPorts = await portsF;
  final out = <Json>[];
  for (final iface in all) {
    final name = readString(iface['interface']);
    if (name == null || name == 'loopback') continue;
    final deviceName = ifaceDevice(iface);
    final device = readMap(devices[deviceName]);
    final stats = readMap(device?['statistics']);
    final dns = readStrings(iface['dns-server']);
    final members = readStrings(device?['bridge-members']);
    final kind = _kind(iface, devices);
    final ports = members.isNotEmpty
        ? <Json>[for (final m in members) _port(m, devices)]
        : (kind == 'lan' ? switchPorts : <Json>[]);
    out.add(
      prune(<String, Object?>{
        'name': name,
        'proto': readString(iface['proto']),
        'up': iface['up'] == true,
        'device': deviceName,
        'ipv4': addressList(iface['ipv4-address']),
        'ipv6': addressList(iface['ipv6-address']),
        'gateway': readString(defaultRoute(iface)?['nexthop']),
        'dns': dns.isEmpty ? null : dns,
        'uptime': readInt(iface['uptime']),
        'rx': readInt(stats?['rx_bytes']),
        'tx': readInt(stats?['tx_bytes']),
        'wan': identical(iface, wan),
        'kind': kind,
        'ports': ports.isEmpty ? null : ports,
      }),
    );
  }
  return <String, Object?>{'interfaces': out};
}
