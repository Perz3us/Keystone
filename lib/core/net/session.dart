import 'dart:convert';
import 'dart:typed_data';

import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/net/transport.dart';
import 'package:keystone/core/routers/router_store.dart';

class Session {
  Session({
    required RouterTarget target,
    required Login login,
    required TlsGuard guard,
    Future<void> Function(bool https)? onSchemeChanged,
  }) : _target = target,
       _login = login,
       _guard = guard,
       _onSchemeChanged = onSchemeChanged;

  RouterTarget _target;
  final Login _login;
  final TlsGuard _guard;
  final Future<void> Function(bool https)? _onSchemeChanged;

  String? _token;
  Transport? _transport;
  int _pins = 0;
  int _epoch = 0;
  Future<void>? _flight;
  String? _deniedToken;
  final Set<String> _denied = <String>{};

  bool get signedIn => _token != null;

  Future<void> signIn() async {
    if (!await _signInOnce()) throw CoreError.sessionLost();
  }

  Future<bool> _signInOnce() async {
    final epoch = _epoch;
    final outcome = await _login.signIn(
      _target,
      workingEndpoint: _transport?.workingEndpoint,
    );
    if (epoch != _epoch) return false;
    switch (outcome) {
      case SignedIn(:final token, :final https):
        final changed = https != _target.https;
        _token = token;
        _useTransport(https);
        if (changed) {
          _target = _withScheme(_target, https);
          try {
            await _onSchemeChanged?.call(https);
          } catch (_) {}
        }
      case WrongPassword():
        throw CoreError.wrongPassword();
      case CertProblem(:final error):
        throw error;
      case Unreachable():
        throw CoreError.unreachable();
    }
    return true;
  }

  void _useTransport(bool https) {
    final previous = _transport;
    if (previous != null &&
        previous.https == https &&
        previous.host == _target.host) {
      return;
    }
    _transport = Transport(host: _target.host, https: https, guard: _guard);
    previous?.close(force: false);
  }

  Future<Map<String, Object?>> call(
    String object,
    String method,
    Map<String, Object?> params, {
    Duration? timeout,
  }) {
    return _execute(
      '$object.$method ${jsonEncode(params)}',
      (token, transport) =>
          transport.call(token, object, method, params, timeout: timeout),
    );
  }

  Future<Map<String, Object?>> list(String object) {
    return _execute(
      'list:$object',
      (token, transport) => transport.list(token, object),
    );
  }

  Future<Uint8List?> download(String path) {
    final token = _token;
    final transport = _transport;
    if (token == null || transport == null) throw CoreError.sessionLost();
    return transport.download(token, path);
  }

  Future<void> signOut() async {
    _epoch++;
    final token = _token;
    final transport = _transport;
    if (token != null && transport != null) {
      try {
        await transport.call(token, 'session', 'destroy', <String, Object?>{});
      } catch (_) {}
    }
    _token = null;
    _transport?.close();
    _transport = null;
  }

  void pinSession() {
    _pins++;
  }

  void unpinSession() {
    if (_pins > 0) _pins--;
  }

  void replaceCredentials(RouterTarget target, {String? token}) {
    _epoch++;
    _target = target;
    if (token != null) _token = token;
    if (token != null || _transport != null) _useTransport(target.https);
  }

  void close() {
    _epoch++;
    _token = null;
    _transport?.close();
    _transport = null;
  }

  RouterTarget _withScheme(RouterTarget target, bool https) {
    return RouterTarget(
      id: target.id,
      host: target.host,
      username: target.username,
      password: target.password,
      https: https,
      httpsWorked: target.httpsWorked,
      name: target.name,
      hostname: target.hostname,
      model: target.model,
      raw: target.raw,
    );
  }

  Future<Map<String, Object?>> _execute(
    String key,
    Future<UbusResult> Function(String token, Transport transport) run,
  ) async {
    final pending = _flight;
    if (pending != null) await pending;
    var token = _token;
    var transport = _transport;
    if (token == null || transport == null) throw CoreError.sessionLost();
    if (_deniedToken != token) {
      _denied.clear();
      _deniedToken = token;
    }
    if (_denied.contains(key)) throw CoreError.denied();
    var result = await run(token, transport);
    if (result.status == 6) {
      if (_pins > 0) throw CoreError.sessionLost();
      if (_token == token) await _relogin();
      token = _token;
      transport = _transport;
      if (token == null || transport == null) throw CoreError.sessionLost();
      result = await run(token, transport);
      if (result.status == 6) {
        if (_deniedToken != token) _denied.clear();
        _deniedToken = token;
        _denied.add(key);
      }
    }
    if (result.status != 0) throw CoreError.fromUbusStatus(result.status);
    return result.data;
  }

  Future<void> _relogin() {
    final existing = _flight;
    if (existing != null) return existing;
    late final Future<void> flight;
    flight = _performRelogin().whenComplete(() {
      if (identical(_flight, flight)) _flight = null;
    });
    _flight = flight;
    return flight;
  }

  Future<void> _performRelogin() async {
    try {
      await _signInOnce();
    } on CoreError catch (error) {
      if (error.kind == CoreErrorKind.wrongPassword ||
          error.kind == CoreErrorKind.unreachable ||
          error.kind == CoreErrorKind.timeout) {
        _token = null;
        throw CoreError.sessionLost();
      }
      rethrow;
    }
  }
}
