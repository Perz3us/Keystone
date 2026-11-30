import 'package:keystone/core/model/read.dart';

class DiagResult {
  const DiagResult({
    required this.output,
    required this.code,
    required this.raw,
  });

  factory DiagResult.fromJson(Map<String, Object?> json) {
    return DiagResult(
      output: readString(json['output']),
      code: readInt(json['code']),
      raw: json,
    );
  }

  final String? output;
  final int? code;
  final Map<String, Object?> raw;
}
