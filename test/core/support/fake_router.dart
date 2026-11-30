import 'dart:async';
import 'dart:convert';
import 'dart:io';

class FakeRequest {
  FakeRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
    this.remotePort = 0,
  });

  final String method;
  final String path;
  final Map<String, List<String>> headers;
  final List<int> body;
  final int remotePort;

  String get bodyText => utf8.decode(body, allowMalformed: true);

  Map<String, Object?> get json {
    final decoded = jsonDecode(bodyText);
    if (decoded is! Map) return <String, Object?>{};
    final out = <String, Object?>{};
    decoded.forEach((key, value) => out[key.toString()] = value);
    return out;
  }

  List<Object?> get rpc {
    final params = json['params'];
    return params is List ? params : <Object?>[];
  }

  String? header(String name) {
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower && entry.value.isNotEmpty) {
        return entry.value.first;
      }
    }
    return null;
  }
}

class FakeResponse {
  FakeResponse({
    this.status = 200,
    this.headers = const <String, List<String>>{},
    this.body = '',
    this.delay,
  });

  final int status;
  final Map<String, List<String>> headers;
  final Object body;
  final Duration? delay;
}

typedef FakeHandler = FutureOr<FakeResponse> Function(FakeRequest request);

FakeResponse ubusOk(Map<String, Object?> data) {
  return FakeResponse(
    body: jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'result': <Object?>[0, data],
    }),
  );
}

FakeResponse ubusStatus(int status) {
  return FakeResponse(
    body: jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'result': <Object?>[status],
    }),
  );
}

FakeResponse ubusError(int code, String message) {
  return FakeResponse(
    body: jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'error': <String, Object?>{'code': code, 'message': message},
    }),
  );
}

class FakeRouter {
  FakeRouter._(this._server, this._handler);

  final HttpServer _server;
  FakeHandler _handler;
  final List<FakeRequest> _requests = <FakeRequest>[];

  static Future<FakeRouter> start({FakeHandler? handler}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _open(server, handler);
  }

  static Future<FakeRouter> secure({FakeHandler? handler}) async {
    final context = SecurityContext();
    context.useCertificateChain('test/fixtures/tls/cert.pem');
    context.usePrivateKey('test/fixtures/tls/key.pem');
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    return _open(server, handler);
  }

  static FakeRouter _open(HttpServer server, FakeHandler? handler) {
    final router = FakeRouter._(server, handler ?? _notFound);
    server.listen(router._serve);
    return router;
  }

  static FakeResponse _notFound(FakeRequest request) {
    return FakeResponse(status: 404, body: 'not found');
  }

  int get port => _server.port;

  String get host => '127.0.0.1:$port';

  List<FakeRequest> get requests => List<FakeRequest>.unmodifiable(_requests);

  List<String> get paths =>
      _requests.map((request) => request.path).toList(growable: false);

  void script(FakeHandler handler) {
    _handler = handler;
  }

  Future<void> close() => _server.close(force: true);

  static Map<String, List<String>> _headers(HttpHeaders headers) {
    final out = <String, List<String>>{};
    headers.forEach((name, values) => out[name] = List<String>.from(values));
    return out;
  }

  Future<void> _serve(HttpRequest request) async {
    final chunks = <int>[];
    try {
      await for (final chunk in request) {
        chunks.addAll(chunk);
      }
    } catch (_) {
      return;
    }
    final record = FakeRequest(
      method: request.method,
      path: request.uri.path,
      headers: _headers(request.headers),
      body: chunks,
      remotePort: request.connectionInfo?.remotePort ?? 0,
    );
    _requests.add(record);
    FakeResponse response;
    try {
      response = await _handler(record);
    } catch (_) {
      response = FakeResponse(status: 500, body: 'handler failed');
    }
    final delay = response.delay;
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    final out = request.response;
    try {
      out.statusCode = response.status;
      response.headers.forEach((name, values) {
        for (final value in values) {
          out.headers.add(name, value);
        }
      });
      final body = response.body;
      if (body is String) {
        out.add(utf8.encode(body));
      } else if (body is List<int>) {
        out.add(body);
      }
      await out.close();
    } catch (_) {}
  }
}
