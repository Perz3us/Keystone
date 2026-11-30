import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class AgentError {
  const AgentError({
    required this.code,
    required this.message,
    required this.raw,
  });

  factory AgentError.fromJson(Map<String, Object?> json) {
    return AgentError(
      code: AgentErrorCode.from(json['code']),
      message: readString(json['message']),
      raw: json,
    );
  }

  final AgentErrorCode code;
  final String? message;
  final Map<String, Object?> raw;
}

class Envelope {
  const Envelope({
    required this.v,
    required this.agent,
    required this.up,
    required this.rev,
    required this.same,
    required this.data,
    required this.errors,
    required this.error,
    required this.raw,
  });

  factory Envelope.fromJson(Map<String, Object?> json) {
    final errorMap = readMap(json['error']);
    final errorMapValue = readMap(json['errors']);
    final errors = <String, SectionError>{};
    if (errorMapValue != null) {
      for (final entry in errorMapValue.entries) {
        errors[entry.key] = SectionError.from(entry.value);
      }
    }
    return Envelope(
      v: readInt(json['v']),
      agent: readString(json['agent']),
      up: readDouble(json['up']),
      rev: readString(json['rev']),
      same: readBool(json['same']) ?? false,
      data: readMap(json['data']),
      errors: errors,
      error: errorMap == null ? null : AgentError.fromJson(errorMap),
      raw: json,
    );
  }

  final int? v;
  final String? agent;
  final double? up;
  final String? rev;
  final bool same;
  final Map<String, Object?>? data;
  final Map<String, SectionError> errors;
  final AgentError? error;
  final Map<String, Object?> raw;

  bool get failed => error != null;
}
