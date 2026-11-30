import 'package:keystone/core/model/common.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class Lease {
  const Lease({
    required this.expires,
    required this.isStatic,
    required this.staticName,
    required this.raw,
  });

  factory Lease.fromJson(Map<String, Object?> json) {
    return Lease(
      expires: readInt(json['expires']),
      isStatic: readBool(json['static']),
      staticName: readString(json['static_name']),
      raw: json,
    );
  }

  final int? expires;
  final bool? isStatic;
  final String? staticName;
  final Map<String, Object?> raw;
}

class Device {
  const Device({
    required this.mac,
    required this.ipv4,
    required this.ipv6,
    required this.name,
    required this.hostname,
    required this.online,
    required this.conn,
    required this.ssid,
    required this.iface,
    required this.band,
    required this.signal,
    required this.noise,
    required this.rxRate,
    required this.txRate,
    required this.connected,
    required this.bytes,
    required this.rates,
    required this.lease,
    required this.paused,
    required this.banned,
    required this.lastSeen,
    required this.raw,
  });

  factory Device.fromJson(Map<String, Object?> json) {
    final bytesMap = readMap(json['bytes']);
    final ratesMap = readMap(json['rates']);
    final leaseMap = readMap(json['lease']);
    return Device(
      mac: readString(json['mac']),
      ipv4: readString(json['ipv4']),
      ipv6: readStrings(json['ipv6']),
      name: readString(json['name']),
      hostname: readString(json['hostname']),
      online: readBool(json['online']),
      conn: ConnKind.from(json['conn']),
      ssid: readString(json['ssid']),
      iface: readString(json['iface']),
      band: Band.from(json['band']),
      signal: readDouble(json['signal']),
      noise: readDouble(json['noise']),
      rxRate: readInt(json['rx_rate']),
      txRate: readInt(json['tx_rate']),
      connected: readInt(json['connected']),
      bytes: bytesMap == null ? null : ByteCounts.fromJson(bytesMap),
      rates: ratesMap == null ? null : Rates.fromJson(ratesMap),
      lease: leaseMap == null ? null : Lease.fromJson(leaseMap),
      paused: readBool(json['paused']),
      banned: readBool(json['banned']),
      lastSeen: readInt(json['last_seen']),
      raw: json,
    );
  }

  final String? mac;
  final String? ipv4;
  final List<String> ipv6;
  final String? name;
  final String? hostname;
  final bool? online;
  final ConnKind conn;
  final String? ssid;
  final String? iface;
  final Band band;
  final double? signal;
  final double? noise;
  final int? rxRate;
  final int? txRate;
  final int? connected;
  final ByteCounts? bytes;
  final Rates? rates;
  final Lease? lease;
  final bool? paused;
  final bool? banned;
  final int? lastSeen;
  final Map<String, Object?> raw;
}

class DevicesData {
  const DevicesData({
    required this.devices,
    required this.apMode,
    required this.raw,
  });

  factory DevicesData.fromJson(Map<String, Object?> json) {
    return DevicesData(
      devices: readList(json['devices'], Device.fromJson),
      apMode: readBool(json['ap_mode']),
      raw: json,
    );
  }

  final List<Device> devices;
  final bool? apMode;
  final Map<String, Object?> raw;
}

class UsageDay {
  const UsageDay({
    required this.date,
    required this.down,
    required this.up,
    required this.raw,
  });

  factory UsageDay.fromJson(Map<String, Object?> json) {
    return UsageDay(
      date: readString(json['date']),
      down: readInt(json['down']),
      up: readInt(json['up']),
      raw: json,
    );
  }

  final String? date;
  final int? down;
  final int? up;
  final Map<String, Object?> raw;
}

class DeviceUsage {
  const DeviceUsage({
    required this.periodStart,
    required this.down,
    required this.up,
    required this.days,
    required this.raw,
  });

  factory DeviceUsage.fromJson(Map<String, Object?> json) {
    return DeviceUsage(
      periodStart: readString(json['period_start']),
      down: readInt(json['down']),
      up: readInt(json['up']),
      days: readList(json['days'], UsageDay.fromJson),
      raw: json,
    );
  }

  final String? periodStart;
  final int? down;
  final int? up;
  final List<UsageDay> days;
  final Map<String, Object?> raw;
}

class DeviceDetail {
  const DeviceDetail({
    required this.device,
    required this.vendorOui,
    required this.usage,
    required this.raw,
  });

  factory DeviceDetail.fromJson(Map<String, Object?> json) {
    final usageMap = readMap(json['usage']);
    return DeviceDetail(
      device: Device.fromJson(json),
      vendorOui: readString(json['vendor_oui']),
      usage: usageMap == null ? null : DeviceUsage.fromJson(usageMap),
      raw: json,
    );
  }

  final Device device;
  final String? vendorOui;
  final DeviceUsage? usage;
  final Map<String, Object?> raw;
}
