import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class NetPort {
  const NetPort({
    required this.name,
    required this.up,
    required this.speed,
    required this.duplex,
    required this.raw,
  });

  factory NetPort.fromJson(Map<String, Object?> json) {
    return NetPort(
      name: readString(json['name']),
      up: readBool(json['up']),
      speed: readInt(json['speed']),
      duplex: Duplex.from(json['duplex']),
      raw: json,
    );
  }

  final String? name;
  final bool? up;
  final int? speed;
  final Duplex duplex;
  final Map<String, Object?> raw;
}

class NetInterface {
  const NetInterface({
    required this.name,
    required this.proto,
    required this.up,
    required this.device,
    required this.ipv4,
    required this.ipv6,
    required this.dns,
    required this.gateway,
    required this.uptime,
    required this.rx,
    required this.tx,
    required this.wan,
    required this.kind,
    required this.ports,
    required this.raw,
  });

  factory NetInterface.fromJson(Map<String, Object?> json) {
    return NetInterface(
      name: readString(json['name']),
      proto: readString(json['proto']),
      up: readBool(json['up']),
      device: readString(json['device']),
      ipv4: readStrings(json['ipv4']),
      ipv6: readStrings(json['ipv6']),
      dns: readStrings(json['dns']),
      gateway: readString(json['gateway']),
      uptime: readInt(json['uptime']),
      rx: readInt(json['rx']),
      tx: readInt(json['tx']),
      wan: readBool(json['wan']),
      kind: IfaceKind.from(json['kind']),
      ports: readList(json['ports'], NetPort.fromJson),
      raw: json,
    );
  }

  final String? name;
  final String? proto;
  final bool? up;
  final String? device;
  final List<String> ipv4;
  final List<String> ipv6;
  final List<String> dns;
  final String? gateway;
  final int? uptime;
  final int? rx;
  final int? tx;
  final bool? wan;
  final IfaceKind kind;
  final List<NetPort> ports;
  final Map<String, Object?> raw;
}

class NetworkData {
  const NetworkData({required this.interfaces, required this.raw});

  factory NetworkData.fromJson(Map<String, Object?> json) {
    return NetworkData(
      interfaces: readList(json['interfaces'], NetInterface.fromJson),
      raw: json,
    );
  }

  final List<NetInterface> interfaces;
  final Map<String, Object?> raw;
}
