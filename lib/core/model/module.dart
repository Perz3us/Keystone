import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class UciSection {
  const UciSection({
    required this.type,
    required this.name,
    required this.anonymous,
    required this.index,
    required this.options,
    required this.raw,
  });

  factory UciSection.fromJson(Map<String, Object?> json) {
    final options = <String, Object?>{};
    for (final entry in json.entries) {
      if (entry.key.startsWith('.')) continue;
      final value = entry.value;
      if (value is String) {
        options[entry.key] = value;
      } else if (value is List) {
        options[entry.key] = readStrings(value);
      }
    }
    return UciSection(
      type: readString(json['.type']),
      name: readString(json['.name']),
      anonymous: readBool(json['.anonymous']),
      index: readInt(json['.index']),
      options: options,
      raw: json,
    );
  }

  final String? type;
  final String? name;
  final bool? anonymous;
  final int? index;
  final Map<String, Object?> options;
  final Map<String, Object?> raw;

  String? option(String name) {
    final value = options[name];
    if (value is String) return value;
    return null;
  }

  List<String> list(String name) {
    final value = options[name];
    if (value is List) return readStrings(value);
    if (value is String) return <String>[value];
    return <String>[];
  }
}

class LogLine {
  const LogLine({
    required this.ts,
    required this.level,
    required this.source,
    required this.text,
    required this.raw,
  });

  factory LogLine.fromJson(Map<String, Object?> json) {
    return LogLine(
      ts: readInt(json['ts']),
      level: readString(json['level']),
      source: readString(json['source']),
      text: readString(json['text']),
      raw: json,
    );
  }

  final int? ts;
  final String? level;
  final String? source;
  final String? text;
  final Map<String, Object?> raw;
}

class PackageEntry {
  const PackageEntry({
    required this.name,
    required this.version,
    required this.raw,
  });

  factory PackageEntry.fromJson(Map<String, Object?> json) {
    return PackageEntry(
      name: readString(json['name']),
      version: readString(json['version']),
      raw: json,
    );
  }

  final String? name;
  final String? version;
  final Map<String, Object?> raw;
}

class PackagesStatus {
  const PackagesStatus({
    required this.engine,
    required this.freeBytes,
    required this.installed,
    required this.raw,
  });

  factory PackagesStatus.fromJson(Map<String, Object?> json) {
    return PackagesStatus(
      engine: PkgEngine.from(json['engine']),
      freeBytes: readInt(json['free_bytes']),
      installed: readList(json['installed'], PackageEntry.fromJson),
      raw: json,
    );
  }

  final PkgEngine engine;
  final int? freeBytes;
  final List<PackageEntry> installed;
  final Map<String, Object?> raw;
}

class ModuleData {
  const ModuleData({
    required this.id,
    required this.configs,
    required this.status,
    required this.logLines,
    required this.packages,
    required this.raw,
  });

  factory ModuleData.fromJson(Map<String, Object?> json) {
    final id = ModuleId.from(json['id']);
    final statusMap = readMap(json['status']) ?? <String, Object?>{};
    final configsMap = readMap(json['configs']);
    final configs = <String, Map<String, UciSection>>{};
    if (configsMap != null) {
      for (final entry in configsMap.entries) {
        final sectionsMap = readMap(entry.value);
        if (sectionsMap == null) continue;
        final sections = <String, UciSection>{};
        for (final section in sectionsMap.entries) {
          final sectionMap = readMap(section.value);
          if (sectionMap == null) continue;
          sections[section.key] = UciSection.fromJson(sectionMap);
        }
        configs[entry.key] = sections;
      }
    }
    final logLines = id == ModuleId.logs
        ? readList(statusMap['lines'], LogLine.fromJson)
        : <LogLine>[];
    final packages = id == ModuleId.packages
        ? PackagesStatus.fromJson(statusMap)
        : null;
    return ModuleData(
      id: id,
      configs: configs,
      status: statusMap,
      logLines: logLines,
      packages: packages,
      raw: json,
    );
  }

  final ModuleId id;
  final Map<String, Map<String, UciSection>> configs;
  final Map<String, Object?> status;
  final List<LogLine> logLines;
  final PackagesStatus? packages;
  final Map<String, Object?> raw;
}
