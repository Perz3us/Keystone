import 'package:keystone/core/model/read.dart';

class Rates {
  const Rates({required this.down, required this.up, required this.raw});

  factory Rates.fromJson(Map<String, Object?> json) {
    return Rates(
      down: readDouble(json['down']),
      up: readDouble(json['up']),
      raw: json,
    );
  }

  final double? down;
  final double? up;
  final Map<String, Object?> raw;
}

class ByteCounts {
  const ByteCounts({required this.rx, required this.tx, required this.raw});

  factory ByteCounts.fromJson(Map<String, Object?> json) {
    return ByteCounts(
      rx: readInt(json['rx']),
      tx: readInt(json['tx']),
      raw: json,
    );
  }

  final int? rx;
  final int? tx;
  final Map<String, Object?> raw;
}

class Release {
  const Release({
    required this.version,
    required this.revision,
    required this.target,
    required this.distribution,
    required this.raw,
  });

  factory Release.fromJson(Map<String, Object?> json) {
    return Release(
      version: readString(json['version']),
      revision: readString(json['revision']),
      target: readString(json['target']),
      distribution: readString(json['distribution']),
      raw: json,
    );
  }

  final String? version;
  final String? revision;
  final String? target;
  final String? distribution;
  final Map<String, Object?> raw;
}

class Board {
  const Board({
    required this.model,
    required this.name,
    required this.hostname,
    required this.kernel,
    required this.raw,
  });

  factory Board.fromJson(Map<String, Object?> json) {
    return Board(
      model: readString(json['model']),
      name: readString(json['name']),
      hostname: readString(json['hostname']),
      kernel: readString(json['kernel']),
      raw: json,
    );
  }

  final String? model;
  final String? name;
  final String? hostname;
  final String? kernel;
  final Map<String, Object?> raw;
}
