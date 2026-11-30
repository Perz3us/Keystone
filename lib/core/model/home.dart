import 'package:keystone/core/model/common.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/read.dart';

class Internet {
  const Internet({
    required this.up,
    required this.iface,
    required this.device,
    required this.proto,
    required this.ipv4,
    required this.ipv6,
    required this.gateway,
    required this.dns,
    required this.uptime,
    required this.raw,
  });

  factory Internet.fromJson(Map<String, Object?> json) {
    return Internet(
      up: readBool(json['up']),
      iface: readString(json['iface']),
      device: readString(json['device']),
      proto: readString(json['proto']),
      ipv4: readString(json['ipv4']),
      ipv6: readString(json['ipv6']),
      gateway: readString(json['gateway']),
      dns: readStrings(json['dns']),
      uptime: readInt(json['uptime']),
      raw: json,
    );
  }

  final bool? up;
  final String? iface;
  final String? device;
  final String? proto;
  final String? ipv4;
  final String? ipv6;
  final String? gateway;
  final List<String> dns;
  final int? uptime;
  final Map<String, Object?> raw;
}

class DeviceCounts {
  const DeviceCounts({
    required this.online,
    required this.known,
    required this.raw,
  });

  factory DeviceCounts.fromJson(Map<String, Object?> json) {
    return DeviceCounts(
      online: readInt(json['online']),
      known: readInt(json['known']),
      raw: json,
    );
  }

  final int? online;
  final int? known;
  final Map<String, Object?> raw;
}

class TopTalker {
  const TopTalker({
    required this.mac,
    required this.name,
    required this.down,
    required this.up,
    required this.raw,
  });

  factory TopTalker.fromJson(Map<String, Object?> json) {
    return TopTalker(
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

class DataPlan {
  const DataPlan({
    required this.sim,
    required this.plan,
    required this.allowanceGb,
    required this.billingDay,
    required this.periodStart,
    required this.periodEnd,
    required this.down,
    required this.up,
    required this.raw,
  });

  factory DataPlan.fromJson(Map<String, Object?> json) {
    return DataPlan(
      sim: readString(json['sim']),
      plan: PlanKind.from(json['plan']),
      allowanceGb: readInt(json['allowance_gb']),
      billingDay: readInt(json['billing_day']),
      periodStart: readString(json['period_start']),
      periodEnd: readString(json['period_end']),
      down: readInt(json['down']),
      up: readInt(json['up']),
      raw: json,
    );
  }

  final String? sim;
  final PlanKind plan;
  final int? allowanceGb;
  final int? billingDay;
  final String? periodStart;
  final String? periodEnd;
  final int? down;
  final int? up;
  final Map<String, Object?> raw;
}

class SystemSummary {
  const SystemSummary({
    required this.uptime,
    required this.load,
    required this.memUsedPct,
    required this.raw,
  });

  factory SystemSummary.fromJson(Map<String, Object?> json) {
    return SystemSummary(
      uptime: readInt(json['uptime']),
      load: readDouble(json['load']),
      memUsedPct: readDouble(json['mem_used_pct']),
      raw: json,
    );
  }

  final int? uptime;
  final double? load;
  final double? memUsedPct;
  final Map<String, Object?> raw;
}

class WifiSummary {
  const WifiSummary({
    required this.radiosUp,
    required this.radios,
    required this.homeSsid,
    required this.raw,
  });

  factory WifiSummary.fromJson(Map<String, Object?> json) {
    return WifiSummary(
      radiosUp: readInt(json['radios_up']),
      radios: readInt(json['radios']),
      homeSsid: readString(json['home_ssid']),
      raw: json,
    );
  }

  final int? radiosUp;
  final int? radios;
  final String? homeSsid;
  final Map<String, Object?> raw;
}

class Home {
  const Home({
    required this.internet,
    required this.wanBytes,
    required this.modem,
    required this.devices,
    required this.rates,
    required this.top,
    required this.plan,
    required this.system,
    required this.wifi,
    required this.raw,
  });

  factory Home.fromJson(Map<String, Object?> json) {
    final internetMap = readMap(json['internet']);
    final wanBytesMap = readMap(json['wan_bytes']);
    final modemMap = readMap(json['modem']);
    final devicesMap = readMap(json['devices']);
    final ratesMap = readMap(json['rates']);
    final planMap = readMap(json['plan']);
    final systemMap = readMap(json['system']);
    final wifiMap = readMap(json['wifi']);
    return Home(
      internet: internetMap == null ? null : Internet.fromJson(internetMap),
      wanBytes: wanBytesMap == null ? null : ByteCounts.fromJson(wanBytesMap),
      modem: modemMap == null ? null : ModemSummary.fromJson(modemMap),
      devices: devicesMap == null ? null : DeviceCounts.fromJson(devicesMap),
      rates: ratesMap == null ? null : Rates.fromJson(ratesMap),
      top: readList(json['top'], TopTalker.fromJson),
      plan: planMap == null ? null : DataPlan.fromJson(planMap),
      system: systemMap == null ? null : SystemSummary.fromJson(systemMap),
      wifi: wifiMap == null ? null : WifiSummary.fromJson(wifiMap),
      raw: json,
    );
  }

  final Internet? internet;
  final ByteCounts? wanBytes;
  final ModemSummary? modem;
  final DeviceCounts? devices;
  final Rates? rates;
  final List<TopTalker> top;
  final DataPlan? plan;
  final SystemSummary? system;
  final WifiSummary? wifi;
  final Map<String, Object?> raw;
}
