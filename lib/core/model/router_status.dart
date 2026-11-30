import 'package:keystone/core/model/common.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class MemoryInfo {
  const MemoryInfo({
    required this.total,
    required this.used,
    required this.cached,
    required this.available,
    required this.raw,
  });

  factory MemoryInfo.fromJson(Map<String, Object?> json) {
    return MemoryInfo(
      total: readInt(json['total']),
      used: readInt(json['used']),
      cached: readInt(json['cached']),
      available: readInt(json['available']),
      raw: json,
    );
  }

  final int? total;
  final int? used;
  final int? cached;
  final int? available;
  final Map<String, Object?> raw;
}

class DiskUsage {
  const DiskUsage({
    required this.total,
    required this.used,
    required this.mount,
    required this.fs,
    required this.label,
    required this.raw,
  });

  factory DiskUsage.fromJson(Map<String, Object?> json) {
    return DiskUsage(
      total: readInt(json['total']),
      used: readInt(json['used']),
      mount: readString(json['mount']),
      fs: readString(json['fs']),
      label: readString(json['label']),
      raw: json,
    );
  }

  final int? total;
  final int? used;
  final String? mount;
  final String? fs;
  final String? label;
  final Map<String, Object?> raw;
}

class StorageInfo {
  const StorageInfo({
    required this.overlay,
    required this.tmp,
    required this.external,
    required this.raw,
  });

  factory StorageInfo.fromJson(Map<String, Object?> json) {
    final overlayMap = readMap(json['overlay']);
    final tmpMap = readMap(json['tmp']);
    return StorageInfo(
      overlay: overlayMap == null ? null : DiskUsage.fromJson(overlayMap),
      tmp: tmpMap == null ? null : DiskUsage.fromJson(tmpMap),
      external: readList(json['external'], DiskUsage.fromJson),
      raw: json,
    );
  }

  final DiskUsage? overlay;
  final DiskUsage? tmp;
  final List<DiskUsage> external;
  final Map<String, Object?> raw;
}

class TempReading {
  const TempReading({
    required this.name,
    required this.celsius,
    required this.source,
    required this.raw,
  });

  factory TempReading.fromJson(Map<String, Object?> json) {
    return TempReading(
      name: readString(json['name']),
      celsius: readDouble(json['celsius']),
      source: TempSource.from(json['source']),
      raw: json,
    );
  }

  final String? name;
  final double? celsius;
  final TempSource source;
  final Map<String, Object?> raw;
}

class RouterStatus {
  const RouterStatus({
    required this.board,
    required this.release,
    required this.hostname,
    required this.uptime,
    required this.load,
    required this.cpuPct,
    required this.cores,
    required this.mem,
    required this.storage,
    required this.temps,
    required this.lightsOn,
    required this.raw,
  });

  factory RouterStatus.fromJson(Map<String, Object?> json) {
    final boardMap = readMap(json['board']);
    final releaseMap = readMap(json['release']);
    final memMap = readMap(json['mem']);
    final storageMap = readMap(json['storage']);
    final lightsMap = readMap(json['lights']);
    return RouterStatus(
      board: boardMap == null ? null : Board.fromJson(boardMap),
      release: releaseMap == null ? null : Release.fromJson(releaseMap),
      hostname: readString(json['hostname']),
      uptime: readInt(json['uptime']),
      load: readDoubles(json['load']),
      cpuPct: readDouble(json['cpu_pct']),
      cores: readInt(json['cores']),
      mem: memMap == null ? null : MemoryInfo.fromJson(memMap),
      storage: storageMap == null ? null : StorageInfo.fromJson(storageMap),
      temps: readList(json['temps'], TempReading.fromJson),
      lightsOn: lightsMap == null ? null : readBool(lightsMap['on']),
      raw: json,
    );
  }

  final Board? board;
  final Release? release;
  final String? hostname;
  final int? uptime;
  final List<double> load;
  final double? cpuPct;
  final int? cores;
  final MemoryInfo? mem;
  final StorageInfo? storage;
  final List<TempReading> temps;
  final bool? lightsOn;
  final Map<String, Object?> raw;
}
