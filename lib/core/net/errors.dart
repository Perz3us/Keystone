import 'package:keystone/core/model/enums.dart';

enum CoreErrorKind {
  unreachable,
  timeout,
  wrongPassword,
  sessionLost,
  denied,
  notFound,
  methodMissing,
  certUntrusted,
  certChanged,
  agent,
  badReply,
  ubus,
}

class CertInfo {
  const CertInfo({
    required this.host,
    required this.port,
    required this.subject,
    required this.issuer,
    required this.validFrom,
    required this.validTo,
    required this.fingerprint,
  });

  final String host;
  final int port;
  final String subject;
  final String issuer;
  final DateTime validFrom;
  final DateTime validTo;
  final String fingerprint;
}

class CoreError implements Exception {
  const CoreError({
    required this.kind,
    required this.message,
    this.httpCode,
    this.ubusStatus,
    this.agentCode,
    this.agentMessage,
    this.certInfo,
    this.oldFingerprint,
    this.location,
  });

  final CoreErrorKind kind;
  final String message;
  final int? httpCode;
  final int? ubusStatus;
  final AgentErrorCode? agentCode;
  final String? agentMessage;
  final CertInfo? certInfo;
  final String? oldFingerprint;
  final String? location;

  factory CoreError.unreachable() => const CoreError(
    kind: CoreErrorKind.unreachable,
    message: "Can't reach the router.",
  );

  factory CoreError.timeout() => const CoreError(
    kind: CoreErrorKind.timeout,
    message: 'The router took too long to answer.',
  );

  factory CoreError.wrongPassword() => const CoreError(
    kind: CoreErrorKind.wrongPassword,
    message: 'Wrong username or password.',
  );

  factory CoreError.sessionLost() => const CoreError(
    kind: CoreErrorKind.sessionLost,
    message: 'Signed out of the router. Sign in again.',
  );

  factory CoreError.denied() => const CoreError(
    kind: CoreErrorKind.denied,
    message: 'The router refused this request.',
  );

  factory CoreError.notFound({
    String? agentMessage,
    AgentErrorCode? agentCode,
  }) => CoreError(
    kind: CoreErrorKind.notFound,
    message: 'Not found on the router.',
    agentMessage: agentMessage,
    agentCode: agentCode,
  );

  factory CoreError.methodMissing() => const CoreError(
    kind: CoreErrorKind.methodMissing,
    message: "The router doesn't support this.",
  );

  factory CoreError.certUntrusted(CertInfo info) => CoreError(
    kind: CoreErrorKind.certUntrusted,
    message: "The router's certificate isn't trusted yet.",
    certInfo: info,
  );

  factory CoreError.certChanged(CertInfo info, String oldFingerprint) =>
      CoreError(
        kind: CoreErrorKind.certChanged,
        message: "The router's certificate has changed.",
        certInfo: info,
        oldFingerprint: oldFingerprint,
      );

  factory CoreError.agent(AgentErrorCode code, String? message) {
    final text = _cleanText(message);
    return CoreError(
      kind: CoreErrorKind.agent,
      message: text ?? 'The router reported an error.',
      agentCode: code,
      agentMessage: text,
    );
  }

  factory CoreError.badReply({int? httpCode, String? location}) => CoreError(
    kind: CoreErrorKind.badReply,
    message: httpCode == null
        ? "The router sent a reply the app can't read."
        : "The router sent a reply the app can't read. (HTTP $httpCode)",
    httpCode: httpCode,
    location: location,
  );

  factory CoreError.ubus(int status) => CoreError(
    kind: CoreErrorKind.ubus,
    message: 'The router returned error $status.',
    ubusStatus: status,
  );

  static CoreError fromUbusStatus(int status) {
    switch (status) {
      case 3:
        return CoreError.methodMissing();
      case 4:
        return CoreError.notFound();
      case 6:
        return CoreError.denied();
      case 7:
        return CoreError.timeout();
      default:
        return CoreError.ubus(status);
    }
  }

  static String? _cleanText(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length <= 200) return trimmed;
    return trimmed.substring(0, 200);
  }

  @override
  String toString() => 'CoreError($kind): $message';
}
