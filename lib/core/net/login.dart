import 'dart:async';
import 'dart:convert';

import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/net/transport.dart';
import 'package:keystone/core/routers/router_store.dart';

sealed class LoginOutcome {
  const LoginOutcome();
}

final class SignedIn extends LoginOutcome {
  const SignedIn(this.token, this.https);

  final String token;
  final bool https;
}

final class WrongPassword extends LoginOutcome {
  const WrongPassword();
}

final class CertProblem extends LoginOutcome {
  const CertProblem(this.error);

  final CoreError error;
}

final class Unreachable extends LoginOutcome {
  const Unreachable();
}

enum _Kind { token, cert, refusal, conn, failed }

class _R {
  const _R(this.kind, {this.token, this.error});

  final _Kind kind;
  final String? token;
  final CoreError? error;

  bool get decisive => kind == _Kind.token || kind == _Kind.cert;
}

class Login {
  Login({
    required TlsGuard guard,
    Duration stepLimit = const Duration(seconds: 7),
  }) : _guard = guard,
       _stepLimit = stepLimit;

  static const List<String> _formPaths = <String>[
    '/cgi-bin/luci/',
    '/cgi-bin/luci',
    '/cgi-bin/luci/admin/',
  ];

  static const Set<int> _redirects = <int>{301, 302, 307, 308};

  final TlsGuard _guard;
  final Duration _stepLimit;

  Future<LoginOutcome> signIn(
    RouterTarget target, {
    String? workingEndpoint,
  }) async {
    try {
      await _guard.primePins();
    } catch (_) {
      return const Unreachable();
    }
    final runs = target.https && target.httpsWorked ? 1 : 2;
    for (var run = 0; run < runs; run++) {
      final https = run == 0 ? target.https : !target.https;
      final result = await _runScheme(target, https, workingEndpoint);
      switch (result.kind) {
        case _Kind.token:
          return SignedIn(result.token!, https);
        case _Kind.cert:
          return CertProblem(result.error!);
        case _Kind.refusal:
          return const WrongPassword();
        case _Kind.failed:
          return const Unreachable();
        case _Kind.conn:
          break;
      }
    }
    return const Unreachable();
  }

  Future<_R> _runScheme(
    RouterTarget target,
    bool https,
    String? workingEndpoint,
  ) async {
    final transport = Transport(
      host: target.host,
      https: https,
      guard: _guard,
      connectTimeout: _stepLimit,
      receiveTimeout: _stepLimit,
    );
    transport.workingEndpoint = workingEndpoint;
    try {
      return await _sequence(<Future<_R> Function()>[
        () => _limited(() => _ubusLogin(transport, target, https)),
        () => _limited(() => _formLogin(transport, target, https)),
        () => _limited(() => _rpcLogin(transport, target, https)),
      ]);
    } finally {
      transport.clearCertError();
      transport.close();
    }
  }

  Future<_R> _sequence(List<Future<_R> Function()> attempts) async {
    var refusal = false;
    var conn = true;
    for (final attempt in attempts) {
      final result = await attempt();
      if (result.decisive) return result;
      if (result.kind == _Kind.refusal) refusal = true;
      if (result.kind != _Kind.conn) conn = false;
    }
    if (refusal) return const _R(_Kind.refusal);
    return conn ? const _R(_Kind.conn) : const _R(_Kind.failed);
  }

  Future<_R> _limited(Future<_R> Function() action) =>
      _guarded(() => action().timeout(_stepLimit));

  Future<_R> _guarded(Future<_R> Function() action) async {
    try {
      return await action();
    } on TimeoutException {
      return const _R(_Kind.conn);
    } on CoreError catch (error) {
      return _fromError(error);
    } catch (_) {
      return const _R(_Kind.failed);
    }
  }

  _R _fromError(CoreError error) {
    switch (error.kind) {
      case CoreErrorKind.certUntrusted:
      case CoreErrorKind.certChanged:
        return _R(_Kind.cert, error: error);
      case CoreErrorKind.unreachable:
      case CoreErrorKind.timeout:
        return const _R(_Kind.conn);
      default:
        return const _R(_Kind.failed);
    }
  }

  bool _toOtherScheme(RawResponse response, bool https) {
    if (!_redirects.contains(response.statusCode)) return false;
    final other = https ? 'http://' : 'https://';
    for (final value in _headerValues(response, 'location')) {
      if (value.toLowerCase().startsWith(other)) return true;
    }
    return false;
  }

  Future<_R> _ubusLogin(
    Transport transport,
    RouterTarget target,
    bool https,
  ) async {
    final UbusResult result;
    try {
      result = await transport.call(
        Transport.anonymousSession,
        'session',
        'login',
        <String, Object?>{
          'username': target.username,
          'password': target.password,
          'timeout': 3600,
        },
      );
    } on CoreError catch (error) {
      final location = error.location;
      if (error.kind == CoreErrorKind.badReply &&
          _redirects.contains(error.httpCode) &&
          location != null &&
          location.toLowerCase().startsWith(https ? 'http://' : 'https://')) {
        return const _R(_Kind.conn);
      }
      rethrow;
    }
    if (result.status == 0) {
      final token = result.data['ubus_rpc_session'];
      if (token is String && token.isNotEmpty) {
        return _R(_Kind.token, token: token);
      }
      return const _R(_Kind.failed);
    }
    if (result.status == 6) return const _R(_Kind.refusal);
    return const _R(_Kind.failed);
  }

  Future<_R> _formLogin(Transport transport, RouterTarget target, bool https) {
    return _sequence(<Future<_R> Function()>[
      for (final path in _formPaths)
        () => _guarded(() async {
          final response = await transport.postRaw(
            path,
            form: <String, String>{
              'luci_username': target.username,
              'luci_password': target.password,
              'username': target.username,
              'password': target.password,
            },
          );
          if (_toOtherScheme(response, https)) return const _R(_Kind.conn);
          final code = response.statusCode;
          if (code == 401 || code == 403) return const _R(_Kind.refusal);
          if (code == 200 && response.body.contains('luci_password')) {
            return const _R(_Kind.refusal);
          }
          final token = _tokenFromResponse(response);
          if (token != null && await _verified(transport, token)) {
            return _R(_Kind.token, token: token);
          }
          return const _R(_Kind.failed);
        }),
    ]);
  }

  Future<_R> _rpcLogin(Transport transport, RouterTarget target, bool https) {
    return _guarded(() async {
      final response = await transport.postRaw(
        '/cgi-bin/luci/rpc/auth',
        json: jsonEncode(<String, Object?>{
          'id': 1,
          'method': 'login',
          'params': <Object?>[target.username, target.password],
        }),
      );
      if (_toOtherScheme(response, https)) return const _R(_Kind.conn);
      final code = response.statusCode;
      if (code == 401 || code == 403) return const _R(_Kind.refusal);
      final result = _json(response.body)?['result'];
      if (result is String &&
          result.isNotEmpty &&
          await _verified(transport, result)) {
        return _R(_Kind.token, token: result);
      }
      return const _R(_Kind.failed);
    });
  }

  Future<bool> _verified(Transport transport, String token) async {
    final result = await transport.call(
      token,
      'session',
      'access',
      <String, Object?>{
        'scope': 'ubus',
        'object': 'session',
        'function': 'access',
      },
    );
    return result.status == 0 && result.data['access'] == true;
  }

  Map<String, Object?>? _json(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } catch (_) {}
    return null;
  }

  String? _tokenFromResponse(RawResponse response) {
    for (final cookie in _headerValues(response, 'set-cookie')) {
      final trimmed = cookie.split(';').first.trim();
      final index = trimmed.indexOf('=');
      if (index <= 0) continue;
      final name = trimmed.substring(0, index).trim().toLowerCase();
      if (name != 'sysauth' &&
          name != 'sysauth_http' &&
          name != 'sysauth_https') {
        continue;
      }
      var value = trimmed.substring(index + 1).trim();
      if (value.length > 1 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1).trim();
      }
      if (value.isEmpty ||
          value == 'deleted' ||
          value == 'expired' ||
          value == 'null') {
        continue;
      }
      return value;
    }
    for (final value in _headerValues(response, 'location')) {
      final token = _stokFrom(value);
      if (token != null) return token;
    }
    final fromUrl = _stokFrom(response.finalUrl);
    if (fromUrl != null) return fromUrl;
    final body = _json(response.body);
    final stok = body?['stok'];
    if (stok is String && stok.isNotEmpty) return stok;
    final result = body?['result'];
    if (result is String && result.isNotEmpty) return result;
    return null;
  }

  String? _stokFrom(String value) {
    final match = RegExp(r'stok=([A-Za-z0-9]{16,})').firstMatch(value);
    return match?.group(1);
  }

  List<String> _headerValues(RawResponse response, String name) {
    return response.headers[name.toLowerCase()] ?? const <String>[];
  }
}
