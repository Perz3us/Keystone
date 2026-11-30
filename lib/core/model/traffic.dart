import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class WanTraffic {
  const WanTraffic({
    required this.rx,
    required this.tx,
    required this.periodDown,
    required this.periodUp,
    required this.raw,
  });

  factory WanTraffic.fromJson(Map<String, Object?> json) {
    return WanTraffic(
      rx: readInt(json['rx']),
      tx: readInt(json['tx']),
      periodDown: readInt(json['period_down']),
      periodUp: readInt(json['period_up']),
      raw: json,
    );
  }

  final int? rx;
  final int? tx;
  final int? periodDown;
  final int? periodUp;
  final Map<String, Object?> raw;
}

class DeviceTraffic {
  const DeviceTraffic({
    required this.mac,
    required this.name,
    required this.down,
    required this.up,
    required this.raw,
  });

  factory DeviceTraffic.fromJson(Map<String, Object?> json) {
    return DeviceTraffic(
      mac: readString(json['mac']),
      name: readString(json['name']),
      down: readDouble(json['down']),
      up: readDouble(json['up']),
      raw: json,
    );
  }

  final String? mac;
  final String? name;
  final double? down;
  final double? up;
  final Map<String, Object?> raw;
}

class TrafficData {
  const TrafficData({
    required this.sources,
    required this.wan,
    required this.devices,
    required this.periodStart,
    required this.periodEnd,
    required this.raw,
  });

  factory TrafficData.fromJson(Map<String, Object?> json) {
    final wanMap = readMap(json['wan']);
    return TrafficData(
      sources: readEnumList(json['sources'], TrafficSource.from),
      wan: wanMap == null ? null : WanTraffic.fromJson(wanMap),
      devices: readList(json['devices'], DeviceTraffic.fromJson),
      periodStart: readString(json['period_start']),
      periodEnd: readString(json['period_end']),
      raw: json,
    );
  }

  final List<TrafficSource> sources;
  final WanTraffic? wan;
  final List<DeviceTraffic> devices;
  final String? periodStart;
  final String? periodEnd;
  final Map<String, Object?> raw;
}
