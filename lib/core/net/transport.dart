import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:keystone/core/decode.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/tls.dart';

typedef _Obj = Map<String, Object?>;

class UbusResult {
  const UbusResult({required this.status, required this.data});

  final int status;
  final Map<String, Object?> data;
}

class RawResponse {
  const RawResponse({
    required this.statusCode,
    required this.body,
    required this.headers,
    required this.finalUrl,
  });

  final int statusCode;
  final String body;
  final Map<String, List<String>> headers;
  final String finalUrl;
}

class Transport {
  Transport({
    required this.host,
    required this.https,
    required this.guard,
    this.connectTimeout = const Duration(milliseconds: 8000),
    this.receiveTimeout = const Duration(milliseconds: 15000),
  });

  static final String anonymousSession = '0' * 32;

  static const List<String> endpoints = <String>[
    '/ubus',
    '/cgi-bin/luci/admin'
        '/ubus',
  ];

  final String host;
  final bool https;
  final TlsGuard guard;
  final Duration connectTimeout;
  final Duration receiveTimeout;

  String? workingEndpoint;

  Dio? _client;
  int _seq = 0;

  Dio get _dio => _client ??= _newClient();

  Dio _newClient() {
    final options = BaseOptions(
      followRedirects: false,
      validateStatus: (_) => true,
      responseType: ResponseType.bytes,
      sendTimeout: connectTimeout,
      receiveTimeout: receiveTimeout + Duration.zero,
      connectTimeout: connectTimeout,
    );
    return Dio(options)
      ..httpClientAdapter = (IOHttpClientAdapter()
        ..createHttpClient = () => HttpClient()
          ..connectionTimeout = connectTimeout
          ..badCertificateCallback = guard.check);
  }

  Uri _uri(String path) =>
      Uri.parse('${https ? 'https' : 'http'}://$host$path');

  Map<String, String> _cookies(String token) {
    if (token.isEmpty || token == anonymousSession) return const {};
    return {
      'Cookie': [
        'sysauth',
        'sysauth_http',
        'sysauth_https',
      ].map((name) => '$name=$token').join('; '),
    };
  }

  Future<UbusResult> call(
    String token,
    String object,
    String method,
    Map<String, Object?> params, {
    Duration? timeout,
  }) => _rpc('call', <Object?>[token, object, method, params], token, timeout);

  Future<UbusResult> list(String token, String object) =>
      _rpc('list', <Object?>[token, object], token, null);

  Future<UbusResult> _rpc(
    String verb,
    List<Object?> params,
    String token,
    Duration? timeout,
  ) async {
    final body = <String, Object?>{
      'jsonrpc': '2.0',
      'id': ++_seq,
      'method': verb,
      'params': params,
    };
    final remembered = workingEndpoint;
    final paths = <String>[
      ?remembered,
      ...endpoints.where((path) => path != remembered),
    ];
    for (final path in paths) {
      try {
        return await _post(path, body, token, timeout);
      } on CoreError catch (error) {
        final missing =
            error.kind == CoreErrorKind.badReply && error.httpCode == 404;
        if (!missing || path == paths.last) rethrow;
      }
    }
    throw CoreError.badReply(httpCode: 404);
  }

  Future<UbusResult> _post(
    String path,
    _Obj body,
    String token,
    Duration? timeout,
  ) async {
    final dio = await _prepared();
    try {
      final response = await dio.postUri(
        _uri(path),
        data: jsonEncode(body),
        options: Options(headers: _cookies(token), receiveTimeout: timeout),
      );
      return await _unwrap(response);
    } on DioException catch (err) {
      throw _failed(err, dio);
    }
  }

  Future<Dio> _prepared() async {
    try {
      await guard.ready();
    } catch (_) {
      throw CoreError.unreachable();
    }
    return _dio;
  }

  static const UbusResult _denied = UbusResult(
    status: 6,
    data: <String, Object?>{},
  );

  Future<UbusResult> _unwrap(Response<dynamic> response) async {
    final int code = response.statusCode ?? 0;
    final path = response.requestOptions.uri.path;
    if (code == 401 || code == 403) {
      workingEndpoint = path;
      return _denied;
    }
    if (code != 200) {
      throw CoreError.badReply(
        httpCode: code,
        location: response.headers.value('location'),
      );
    }
    final Object? decoded;
    try {
      decoded = await decodeJson(_text(response.data));
    } catch (_) {
      throw CoreError.badReply(httpCode: code);
    }
    final CoreError bad = CoreError.badReply(httpCode: code);
    if (decoded is! _Obj) throw bad;
    final failure = decoded['error'];
    if (failure is Map) {
      final message = '${failure['message']}'.toLowerCase();
      final refused =
          failure['code'] == -32002 ||
          failure['code'] == 6 ||
          message.contains('access denied');
      if (refused) return _denied;
      if (message == 'object not found' || message == 'method not found') {
        return const UbusResult(status: 3, data: <String, Object?>{});
      }
      throw bad;
    }
    final result = decoded['result'];
    if (result is _Obj) {
      workingEndpoint = path;
      return UbusResult(status: 0, data: result);
    }
    if (result is! List || result.isEmpty || result[0] is! int) throw bad;
    workingEndpoint = path;
    final status = result[0] as int;
    if (status != 0) {
      return UbusResult(status: status, data: const <String, Object?>{});
    }
    final payload = result.length > 1 ? result[1] : null;
    return UbusResult(status: 0, data: payload is _Obj ? payload : const {});
  }

  Future<RawResponse> postRaw(
    String path, {
    Map<String, String>? form,
    String? json,
    bool followRedirects = false,
    Duration? timeout,
  }) async {
    final dio = await _prepared();
    final String? payload = json ?? (form == null ? null : _formBody(form));
    final String? mime = json != null
        ? Headers.jsonContentType
        : form != null
        ? Headers.formUrlEncodedContentType
        : null;
    try {
      final response = await dio.postUri(
        _uri(path),
        data: payload,
        options: Options(
          contentType: mime,
          receiveTimeout: timeout,
          followRedirects: followRedirects,
        ),
      );
      return RawResponse(
        statusCode: response.statusCode ?? 0,
        body: _text(response.data),
        headers: {
          for (final entry in response.headers.map.entries)
            entry.key.toLowerCase(): List<String>.of(entry.value),
        },
        finalUrl: response.realUri.toString(),
      );
    } on DioException catch (err) {
      throw _failed(err, dio);
    }
  }

  Future<Uint8List?> download(String token, String path) async {
    final dio = await _prepared();
    try {
      final response = await dio.postUri(
        _uri('/cgi-bin/cgi-download'),
        data: _formBody({'sessionid': token, 'path': path}),
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          receiveTimeout: const Duration(minutes: 5),
        ),
      );
      final data = response.data;
      if (response.statusCode != 200 || data is! List<int> || data.isEmpty) {
        return null;
      }
      return data is Uint8List ? data : Uint8List.fromList(data);
    } on DioException catch (err) {
      throw _failed(err, dio);
    }
  }

  String _formBody(Map<String, String> fields) => fields.entries
      .map(
        (e) =>
            '${Uri.encodeQueryComponent(e.key)}='
            '${Uri.encodeQueryComponent(e.value)}',
      )
      .join('&');

  String _text(dynamic data) =>
      data is List<int> ? utf8.decode(data, allowMalformed: true) : '';

  void clearCertError() {
    final root = _uri('/');
    guard.takeError(root.host, root.port);
  }

  CoreError _failed(DioException error, Dio used) {
    final mapped = _classify(error);
    final dropped = {CoreErrorKind.timeout, CoreErrorKind.unreachable};
    if (dropped.contains(mapped.kind)) {
      if (identical(_client, used)) _client = null;
      used.close(force: false);
    }
    return mapped;
  }

  CoreError _classify(DioException error) {
    final root = _uri('/');
    final cert = guard.takeError(root.host, root.port);
    if (cert != null) return cert;
    final type = error.type;
    if (_slow.contains(type)) return CoreError.timeout();
    if (type == DioExceptionType.badResponse) {
      return CoreError.badReply(httpCode: error.response?.statusCode);
    }
    final stalled =
        type == DioExceptionType.unknown && error.error is TimeoutException;
    return stalled ? CoreError.timeout() : CoreError.unreachable();
  }

  static const Set<DioExceptionType> _slow = {
    DioExceptionType.connectionTimeout,
    DioExceptionType.sendTimeout,
    DioExceptionType.receiveTimeout,
    DioExceptionType.transformTimeout,
  };

  void close({bool force = true}) {
    final old = _client;
    _client = null;
    old?.close(force: force);
  }
}
