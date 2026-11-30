import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class ModemSummary {
  const ModemSummary({
    required this.operatorName,
    required this.mcc,
    required this.mnc,
    required this.roaming,
    required this.mode,
    required this.signalPct,
    required this.rsrp,
    required this.rsrq,
    required this.sinr,
    required this.rssi,
    required this.bands,
    required this.connected,
    required this.connTime,
    required this.ipv4,
    required this.apn,
    required this.temp,
    required this.raw,
  });

  factory ModemSummary.fromJson(Map<String, Object?> json) {
    return ModemSummary(
      operatorName: readString(json['operator']),
      mcc: readString(json['mcc']),
      mnc: readString(json['mnc']),
      roaming: readBool(json['roaming']),
      mode: ModemMode.from(json['mode']),
      signalPct: readDouble(json['signal_pct']),
      rsrp: readDouble(json['rsrp']),
      rsrq: readDouble(json['rsrq']),
      sinr: readDouble(json['sinr']),
      rssi: readDouble(json['rssi']),
      bands: readStrings(json['bands']),
      connected: readBool(json['connected']),
      connTime: readInt(json['conn_time']),
      ipv4: readString(json['ipv4']),
      apn: readString(json['apn']),
      temp: readDouble(json['temp']),
      raw: json,
    );
  }

  final String? operatorName;
  final String? mcc;
  final String? mnc;
  final bool? roaming;
  final ModemMode mode;
  final double? signalPct;
  final double? rsrp;
  final double? rsrq;
  final double? sinr;
  final double? rssi;
  final List<String> bands;
  final bool? connected;
  final int? connTime;
  final String? ipv4;
  final String? apn;
  final double? temp;
  final Map<String, Object?> raw;
}

class Cell {
  const Cell({
    required this.role,
    required this.rat,
    required this.band,
    required this.earfcn,
    required this.pci,
    required this.bandwidthMhz,
    required this.rsrp,
    required this.rsrq,
    required this.sinr,
    required this.rssi,
    required this.raw,
  });

  factory Cell.fromJson(Map<String, Object?> json) {
    return Cell(
      role: CellRole.from(json['role']),
      rat: Rat.from(json['rat']),
      band: readString(json['band']),
      earfcn: readInt(json['earfcn']),
      pci: readInt(json['pci']),
      bandwidthMhz: readDouble(json['bandwidth_mhz']),
      rsrp: readDouble(json['rsrp']),
      rsrq: readDouble(json['rsrq']),
      sinr: readDouble(json['sinr']),
      rssi: readDouble(json['rssi']),
      raw: json,
    );
  }

  final CellRole role;
  final Rat rat;
  final String? band;
  final int? earfcn;
  final int? pci;
  final double? bandwidthMhz;
  final double? rsrp;
  final double? rsrq;
  final double? sinr;
  final double? rssi;
  final Map<String, Object?> raw;
}

class SimInfo {
  const SimInfo({
    required this.slot,
    required this.iccid,
    required this.state,
    required this.raw,
  });

  factory SimInfo.fromJson(Map<String, Object?> json) {
    return SimInfo(
      slot: readInt(json['slot']),
      iccid: readString(json['iccid']),
      state: readString(json['state']),
      raw: json,
    );
  }

  final int? slot;
  final String? iccid;
  final String? state;
  final Map<String, Object?> raw;
}

class CellLock {
  const CellLock({required this.earfcn, required this.pci, required this.raw});

  factory CellLock.fromJson(Map<String, Object?> json) {
    return CellLock(
      earfcn: readInt(json['earfcn']),
      pci: readInt(json['pci']),
      raw: json,
    );
  }

  final int? earfcn;
  final int? pci;
  final Map<String, Object?> raw;
}

class ModemLocks {
  const ModemLocks({
    required this.bands,
    required this.cells,
    required this.raw,
  });

  factory ModemLocks.fromJson(Map<String, Object?> json) {
    return ModemLocks(
      bands: readStrings(json['bands']),
      cells: readList(json['cells'], CellLock.fromJson),
      raw: json,
    );
  }

  final List<String> bands;
  final List<CellLock> cells;
  final Map<String, Object?> raw;
}

class Modem {
  const Modem({
    required this.source,
    required this.id,
    required this.name,
    required this.firmware,
    required this.imei,
    required this.summary,
    required this.cells,
    required this.sim,
    required this.locks,
    required this.values,
    required this.raw,
  });

  factory Modem.fromJson(Map<String, Object?> json) {
    final summaryMap = readMap(json['summary']);
    final simMap = readMap(json['sim']);
    final locksMap = readMap(json['locks']);
    final rawValues = readMap(json['raw']);
    final values = <String, Object?>{};
    if (rawValues != null) {
      for (final entry in rawValues.entries) {
        final value = entry.value;
        if (value is String || value is num || value is bool) {
          values[entry.key] = value;
        }
      }
    }
    return Modem(
      source: ModemSource.from(json['source']),
      id: readString(json['id']),
      name: readString(json['name']),
      firmware: readString(json['firmware']),
      imei: readString(json['imei']),
      summary: summaryMap == null ? null : ModemSummary.fromJson(summaryMap),
      cells: readList(json['cells'], Cell.fromJson),
      sim: simMap == null ? null : SimInfo.fromJson(simMap),
      locks: locksMap == null ? null : ModemLocks.fromJson(locksMap),
      values: values,
      raw: json,
    );
  }

  final ModemSource source;
  final String? id;
  final String? name;
  final String? firmware;
  final String? imei;
  final ModemSummary? summary;
  final List<Cell> cells;
  final SimInfo? sim;
  final ModemLocks? locks;
  final Map<String, Object?> values;
  final Map<String, Object?> raw;
}
