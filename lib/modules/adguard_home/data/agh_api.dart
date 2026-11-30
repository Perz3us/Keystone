// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';

enum AghErrorKind { unreachable, timeout, busy, auth, notAdGuard, http, bad }

class AghError implements Exception {
  const AghError(this.kind, this.message, [this.code]);

  factory AghError.auth() =>
      const AghError(AghErrorKind.auth, 'AdGuard Home needs its own sign-in.');

  final AghErrorKind kind;
  final String message;
  final int? code;

  @override
  String toString() => 'AghError($kind): $message';
}

class AghCreds {
  const AghCreds(this.username, this.password);

  final String username;
  final String password;

  String get header =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  @override
  String toString() => 'AghCreds($username, ****)';
}

class _Reply {
  const _Reply(this.code, this.text, this.location);

  final int code;
  final String text;
  final String? location;
}

class AghApi {
  AghApi({
    required String host,
    required int port,
    required bool https,
    required TlsGuard guard,
    AghCreds? creds,
    bool tryHttps = false,
    Duration timeout = const Duration(seconds: 5),
  }) : _host = host,
       _port = port,
       _creds = creds,
       _tryHttps = tryHttps,
       _https = https,
       _guard = guard,
       _dio =
           Dio(
               BaseOptions(
                 connectTimeout: timeout,
                 receiveTimeout: timeout,
                 sendTimeout: timeout,
                 followRedirects: false,
                 validateStatus: (_) => true,
                 responseType: ResponseType.plain,
               ),
             )
             ..httpClientAdapter = (IOHttpClientAdapter()
               ..createHttpClient = () =>
                   HttpClient()..badCertificateCallback = guard.check);

  final String _host;
  final int _port;
  final bool _tryHttps;
  final TlsGuard _guard;
  final Dio _dio;

  void close() => _dio.close(force: true);
  AghCreds? _creds;
  bool _https;
  bool _settled = false;
  bool _locked = false;

  bool get https => _https;

  bool get needsSignIn => _locked;

  Uri _uri(String path, [Map<String, String>? query]) => Uri(
    scheme: _https ? 'https' : 'http',
    host: _host,
    port: _port,
    path: path,
    queryParameters: query,
  );

  Future<_Reply> _once(
    String method,
    String path,
    Object? body,
    bool text,
    Map<String, String>? query,
  ) async {
    await _guard.ready();
    final uri = _uri(path, query);
    try {
      final response = await _dio.requestUri<String>(
        uri,
        data: body,
        options: Options(
          method: method,
          contentType: body == null
              ? null
              : text
              ? 'text/plain'
              : Headers.jsonContentType,
          headers: {'Authorization': ?_creds?.header},
        ),
      );
      return _Reply(
        response.statusCode ?? 0,
        response.data ?? '',
        response.headers.value('location'),
      );
    } on DioException catch (e) {
      if (_guard.takeError(uri.host, uri.port) != null) {
        throw const AghError(
          AghErrorKind.bad,
          "AdGuard Home's certificate isn't trusted.",
        );
      }
      final slow = {
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout,
      }.contains(e.type);
      throw slow
          ? const AghError(
              AghErrorKind.timeout,
              "AdGuard Home isn't answering.",
            )
          : const AghError(
              AghErrorKind.unreachable,
              "AdGuard Home isn't answering.",
            );
    }
  }

  Future<_Reply> _raw(
    String method,
    String path, {
    Object? body,
    bool text = false,
    Map<String, String>? query,
  }) async {
    if (_locked) throw AghError.auth();
    _Reply reply;
    try {
      reply = await _once(method, path, body, text, query);
      if (_tryHttps &&
          !_settled &&
          !_https &&
          reply.code == 400 &&
          reply.text.contains('HTTPS')) {
        throw const AghError(
          AghErrorKind.unreachable,
          "AdGuard Home isn't answering.",
        );
      }
    } on AghError catch (e) {
      if (!_tryHttps || _settled || _https || e.kind == AghErrorKind.bad) {
        rethrow;
      }
      _https = true;
      try {
        reply = await _once(method, path, body, text, query);
      } on AghError {
        _https = false;
        rethrow;
      }
    }
    _settled = true;
    return reply;
  }

  Future<String> _send(
    String method,
    String path, {
    Object? body,
    bool text = false,
    Map<String, String>? query,
  }) async {
    final reply = await _raw(
      method,
      path,
      body: body,
      text: text,
      query: query,
    );
    final code = reply.code;
    if (code == 401 || code == 403) {
      _locked = true;
      throw AghError.auth();
    }
    if (code >= 300 && code < 400) {
      if ((reply.location ?? '').toLowerCase().contains('login')) {
        _locked = true;
        throw AghError.auth();
      }
      throw const AghError(
        AghErrorKind.notAdGuard,
        'Something else answers on that port, not AdGuard Home.',
      );
    }
    if (code == 429 || code == 503) {
      throw AghError(AghErrorKind.busy, "AdGuard Home isn't answering.", code);
    }
    if (code < 200 || code >= 300) {
      throw AghError(AghErrorKind.http, _why(reply), code);
    }
    return reply.text;
  }

  static Object? _decoded(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  String _why(_Reply reply) {
    final json = _decoded(reply.text);
    final said = json is Map && json['message'] is String
        ? json['message'] as String
        : reply.text.trim();
    if (said.isEmpty || said.startsWith('<')) {
      return 'AdGuard Home said no (HTTP ${reply.code}).';
    }
    return said.length > 200 ? said.substring(0, 200) : said;
  }

  Object? _json(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const AghError(
        AghErrorKind.notAdGuard,
        'Something else answers on that port, not AdGuard Home.',
      );
    }
  }

  Map<String, Object?> _map(String text) {
    final json = _json(text);
    if (json is! Map) {
      throw const AghError(
        AghErrorKind.notAdGuard,
        'Something else answers on that port, not AdGuard Home.',
      );
    }
    return Map<String, Object?>.from(json);
  }

  Future<AghStatus> status() async {
    final String text;
    try {
      text = await _send('GET', '/control/status');
    } on AghError catch (e) {
      final code = e.code;
      if (e.kind == AghErrorKind.http && code != null && code < 500) {
        throw const AghError(
          AghErrorKind.notAdGuard,
          'Something else answers on that port, not AdGuard Home.',
        );
      }
      rethrow;
    }
    var json = _json(text);
    if (json is String) json = _json(json);
    if (!AghStatus.isGenuine(json)) {
      throw const AghError(
        AghErrorKind.notAdGuard,
        'Something else answers on that port, not AdGuard Home.',
      );
    }
    return AghStatus.fromJson(Map<String, Object?>.from(json as Map));
  }

  Future<void> signIn(AghCreds next) async {
    final before = _creds;
    final wasLocked = _locked;
    _creds = next;
    _locked = false;
    try {
      await status();
    } on AghError {
      _creds = before;
      _locked = wasLocked || _locked;
      rethrow;
    }
  }

  Future<AghStats> stats(AghPeriod period) async {
    final recent = period.recent;
    if (recent == null) {
      return AghStats.fromJson(_map(await _send('GET', '/control/stats')));
    }
    try {
      final text = await _send(
        'GET',
        '/control/stats',
        query: {'recent': '${recent.inMilliseconds}'},
      );
      return AghStats.fromJson(_map(text));
    } on AghError catch (e) {
      if (e.code != 400) rethrow;
      return AghStats.fromJson(_map(await _send('GET', '/control/stats')));
    }
  }

  Future<AghFiltering> filtering() async => AghFiltering.fromJson(
    _map(await _send('GET', '/control/filtering/status')),
  );

  Future<String?> setProtection(bool enabled, {Duration? pause}) async {
    final ms = enabled ? null : (pause?.inMilliseconds ?? 0);
    try {
      await _send(
        'POST',
        '/control/protection',
        body: {'enabled': enabled, 'duration': ?ms},
      );
      return null;
    } on AghError catch (e) {
      if (e.code != 404 && e.code != 405) rethrow;
    }
    try {
      await _send(
        'POST',
        '/control/dns_config',
        body: {'protection_enabled': enabled},
      );
    } on AghError catch (e) {
      if (e.code != 404) rethrow;
      await _send(
        'POST',
        enabled ? '/control/enable_protection' : '/control/disable_protection',
      );
    }
    final timed = ms != null && ms > 0;
    return timed
        ? 'This AdGuard Home can only turn blocking off, not pause it.'
        : null;
  }

  Future<void> setRules(List<String> rules) async {
    try {
      await _send(
        'POST',
        '/control/filtering/set_rules',
        body: {'rules': rules},
      );
    } on AghError catch (e) {
      if (e.code != 400 && e.code != 415) rethrow;
      await _send(
        'POST',
        '/control/filtering/set_rules',
        body: rules.join('\n'),
        text: true,
      );
    }
  }

  Future<void> addFilterList(String name, String url, {required bool allow}) =>
      _send(
        'POST',
        '/control/filtering/add_url',
        body: {'name': name, 'url': url, 'whitelist': allow},
      );

  Future<void> updateFilterList(
    String url, {
    required String name,
    required String newUrl,
    required bool enabled,
    required bool allow,
  }) => _send(
    'POST',
    '/control/filtering/set_url',
    body: {
      'url': url,
      'data': {'name': name, 'url': newUrl, 'enabled': enabled},
      'whitelist': allow,
    },
  );

  Future<void> removeFilterList(String url, {required bool allow}) => _send(
    'POST',
    '/control/filtering/remove_url',
    body: {'url': url, 'whitelist': allow},
  );

  Future<void> refreshFilterLists() async {
    for (final allow in const [false, true]) {
      await _send(
        'POST',
        '/control/filtering/refresh',
        body: {'whitelist': allow},
      );
    }
  }

  Future<List<String>> upstreams() async {
    final value = _map(await _send('GET', '/control/dns_info'))['upstream_dns'];
    final lines = value is String
        ? value.split('\n')
        : value is List
        ? value.whereType<String>()
        : const <String>[];
    return [
      for (final line in lines)
        if (line.trim().isNotEmpty) line.trim(),
    ];
  }
}
