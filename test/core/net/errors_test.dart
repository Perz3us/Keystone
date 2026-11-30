import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';

CertInfo certInfo() => CertInfo(
  host: 'h',
  port: 1,
  subject: 's',
  issuer: 'i',
  validFrom: DateTime(2020),
  validTo: DateTime(2030),
  fingerprint: 'ab',
);

void main() {
  test('ubus status mapping', () {
    expect(CoreError.fromUbusStatus(3).kind, CoreErrorKind.methodMissing);
    expect(CoreError.fromUbusStatus(4).kind, CoreErrorKind.notFound);
    expect(CoreError.fromUbusStatus(6).kind, CoreErrorKind.denied);
    expect(CoreError.fromUbusStatus(7).kind, CoreErrorKind.timeout);
    final five = CoreError.fromUbusStatus(5);
    expect(five.kind, CoreErrorKind.ubus);
    expect(five.ubusStatus, 5);
    expect(CoreError.fromUbusStatus(2).kind, CoreErrorKind.ubus);
  });

  test('factories set kind and default message', () {
    final info = certInfo();
    final cases = <(CoreError, CoreErrorKind, String)>[
      (
        CoreError.unreachable(),
        CoreErrorKind.unreachable,
        "Can't reach the router.",
      ),
      (
        CoreError.timeout(),
        CoreErrorKind.timeout,
        'The router took too long to answer.',
      ),
      (
        CoreError.wrongPassword(),
        CoreErrorKind.wrongPassword,
        'Wrong username or password.',
      ),
      (
        CoreError.sessionLost(),
        CoreErrorKind.sessionLost,
        'Signed out of the router. Sign in again.',
      ),
      (
        CoreError.denied(),
        CoreErrorKind.denied,
        'The router refused this request.',
      ),
      (
        CoreError.notFound(),
        CoreErrorKind.notFound,
        'Not found on the router.',
      ),
      (
        CoreError.methodMissing(),
        CoreErrorKind.methodMissing,
        "The router doesn't support this.",
      ),
      (
        CoreError.certUntrusted(info),
        CoreErrorKind.certUntrusted,
        "The router's certificate isn't trusted yet.",
      ),
      (
        CoreError.certChanged(info, 'old'),
        CoreErrorKind.certChanged,
        "The router's certificate has changed.",
      ),
      (
        CoreError.agent(AgentErrorCode.internal, null),
        CoreErrorKind.agent,
        'The router reported an error.',
      ),
      (
        CoreError.agent(AgentErrorCode.internal, ''),
        CoreErrorKind.agent,
        'The router reported an error.',
      ),
      (
        CoreError.agent(AgentErrorCode.badParam, 'bad id'),
        CoreErrorKind.agent,
        'bad id',
      ),
      (
        CoreError.badReply(),
        CoreErrorKind.badReply,
        "The router sent a reply the app can't read.",
      ),
      (
        CoreError.badReply(httpCode: 500),
        CoreErrorKind.badReply,
        "The router sent a reply the app can't read. (HTTP 500)",
      ),
      (CoreError.ubus(5), CoreErrorKind.ubus, 'The router returned error 5.'),
    ];
    for (final (error, kind, message) in cases) {
      expect(error.kind, kind);
      expect(error.message, message);
      expect(error.toString(), 'CoreError($kind): $message');
    }
  });

  test('details are carried', () {
    final info = certInfo();
    final changed = CoreError.certChanged(info, 'old');
    expect(changed.oldFingerprint, 'old');
    expect(changed.certInfo, same(info));
    expect(CoreError.badReply(httpCode: 404).httpCode, 404);
    final agent = CoreError.agent(AgentErrorCode.badParam, 'x');
    expect(agent.agentCode, AgentErrorCode.badParam);
    expect(agent.agentMessage, 'x');
  });
}
