import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/net/transport.dart';
import 'package:keystone/core/routers/kv.dart';

import '../support/fake_router.dart';

const anon = '00000000000000000000000000000000';

FakeResponse raw(String body, {int status = 200}) =>
    FakeResponse(status: status, body: body);

void main() {
  late FakeRouter fake;
  final transports = <Transport>[];

  setUp(() async {
    fake = await FakeRouter.start();
  });

  tearDown(() async {
    for (final transport in transports) {
      transport.close();
    }
    transports.clear();
    await fake.close();
  });

  Transport open({
    String? host,
    Duration receiveTimeout = const Duration(seconds: 5),
  }) {
    final transport = Transport(
      host: host ?? fake.host,
      https: false,
      guard: TlsGuard(PinStore(MemoryKeyValueStore())),
      receiveTimeout: receiveTimeout,
    );
    transports.add(transport);
    return transport;
  }

  Future<CoreError> failure(Future<Object?> future) async {
    try {
      await future;
    } on CoreError catch (error) {
      return error;
    }
    fail('expected a CoreError');
  }

  test('result [0, data]', () async {
    fake.script((_) => ubusOk({'a': 1}));
    final result = await open().call(anon, 'o', 'm', {});
    expect(result.status, 0);
    expect(result.data, {'a': 1});
  });

  test('result [0] has empty data', () async {
    fake.script((_) => ubusStatus(0));
    final result = await open().call(anon, 'o', 'm', {});
    expect(result.status, 0);
    expect(result.data, isEmpty);
  });

  test('result [0, not a map] has empty data', () async {
    fake.script((_) => raw('{"jsonrpc":"2.0","id":1,"result":[0,"x"]}'));
    expect((await open().call(anon, 'o', 'm', {})).data, isEmpty);
  });

  test('result [4] is status 4', () async {
    fake.script((_) => ubusStatus(4));
    final result = await open().call(anon, 'o', 'm', {});
    expect(result.status, 4);
    expect(result.data, isEmpty);
  });

  test('result [6, ...] is status 6', () async {
    fake.script((_) => raw('{"jsonrpc":"2.0","id":1,"result":[6,{"x":1}]}'));
    expect((await open().call(anon, 'o', 'm', {})).status, 6);
  });

  test('json-rpc error -32002 is status 6', () async {
    fake.script((_) => ubusError(-32002, 'Access denied'));
    expect((await open().call(anon, 'o', 'm', {})).status, 6);
  });

  test('json-rpc error mentioning access denied is status 6', () async {
    fake.script((_) => ubusError(-32000, 'ACCESS DENIED for you'));
    expect((await open().call(anon, 'o', 'm', {})).status, 6);
  });

  test('a missing object or method is status 3', () async {
    for (final (code, text) in [
      (-32000, 'Object not found'),
      (-32601, 'Method not found'),
    ]) {
      fake.script((_) => ubusError(code, text));
      expect((await open().call(anon, 'o', 'm', {})).status, 3);
    }
  });

  test('other json-rpc error is badReply', () async {
    fake.script((_) => ubusError(-32700, 'Parse error'));
    final error = await failure(open().call(anon, 'o', 'm', {}));
    expect(error.kind, CoreErrorKind.badReply);
  });

  test('HTTP 401 and 403 are status 6', () async {
    for (final code in [401, 403]) {
      fake.script((_) => raw('no', status: code));
      expect((await open().call(anon, 'o', 'm', {})).status, 6);
    }
  });

  test('HTTP 500, 302 and non-JSON 200 are badReply with the code', () async {
    final cases = <int, FakeResponse>{
      500: raw('x', status: 500),
      302: raw('x', status: 302),
      200: raw('<html>'),
    };
    for (final entry in cases.entries) {
      fake.script((_) => entry.value);
      final error = await failure(open().call(anon, 'o', 'm', {}));
      expect(error.kind, CoreErrorKind.badReply);
      expect(error.httpCode, entry.key);
    }
  });

  test('a body without result or error is badReply', () async {
    fake.script((_) => raw('{"jsonrpc":"2.0","id":1}'));
    final error = await failure(open().call(anon, 'o', 'm', {}));
    expect(error.kind, CoreErrorKind.badReply);
    expect(error.httpCode, 200);
  });

  test('404 on every endpoint is badReply 404', () async {
    final error = await failure(open().call(anon, 'o', 'm', {}));
    expect(error.kind, CoreErrorKind.badReply);
    expect(error.httpCode, 404);
    expect(fake.paths, ['/ubus', '/cgi-bin/luci/admin/ubus']);
  });

  test('a closed port is unreachable', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    final error = await failure(
      open(host: '127.0.0.1:$port').call(anon, 'o', 'm', {}),
    );
    expect(error.kind, CoreErrorKind.unreachable);
  });

  test('a slow server times out and the next call works', () async {
    var slow = true;
    fake.script(
      (_) => FakeResponse(
        body: ubusOk({'a': 1}).body,
        delay: slow ? const Duration(milliseconds: 600) : null,
      ),
    );
    final transport = open(receiveTimeout: const Duration(milliseconds: 150));
    final error = await failure(transport.call(anon, 'o', 'm', {}));
    expect(error.kind, CoreErrorKind.timeout);
    slow = false;
    expect((await transport.call(anon, 'o', 'm', {})).status, 0);
    expect((await transport.call(anon, 'o', 'm', {})).status, 0);
    final ports = fake.requests.map((r) => r.remotePort).toList();
    expect(ports[1], isNot(ports[0]));
    expect(ports[2], ports[1]);
  });

  test('a per-call timeout replaces the receive timeout', () async {
    fake.script(
      (_) => FakeResponse(
        body: ubusOk({}).body,
        delay: const Duration(milliseconds: 600),
      ),
    );
    final error = await failure(
      open().call(
        anon,
        'o',
        'm',
        {},
        timeout: const Duration(milliseconds: 150),
      ),
    );
    expect(error.kind, CoreErrorKind.timeout);
  });

  test('malformed UTF-8 is read without throwing', () async {
    final bytes = <int>[
      ...utf8.encode('{"jsonrpc":"2.0","id":1,"result":[0,{"s":"a'),
      0xff,
      0xfe,
      ...utf8.encode('b"}]}'),
    ];
    fake.script((_) => FakeResponse(body: bytes));
    final result = await open().call(anon, 'o', 'm', {});
    final text = result.data['s'] as String;
    expect(text.startsWith('a'), true);
    expect(text.endsWith('b'), true);
  });

  test('request body and cookies', () async {
    fake.script((_) => ubusOk({}));
    await open().call('tok123', 'obj', 'meth', {'k': 'v'});
    final request = fake.requests.single;
    expect(request.path, '/ubus');
    expect(request.json['jsonrpc'], '2.0');
    expect(request.json['method'], 'call');
    expect(request.rpc, [
      'tok123',
      'obj',
      'meth',
      {'k': 'v'},
    ]);
    final cookie = request.header('cookie')!;
    expect(cookie, contains('sysauth=tok123'));
    expect(cookie, contains('sysauth_http=tok123'));
    expect(cookie, contains('sysauth_https=tok123'));
  });

  test('the anonymous token sends no cookie', () async {
    fake.script((_) => ubusOk({}));
    await open().call(anon, 'o', 'm', {});
    expect(fake.requests.single.header('cookie'), isNull);
  });

  test('404 on /ubus moves to the proxy path and is remembered', () async {
    fake.script(
      (request) => request.path == '/ubus' ? raw('x', status: 404) : ubusOk({}),
    );
    final transport = open();
    await transport.call(anon, 'o', 'm', {});
    await transport.call(anon, 'o', 'm', {});
    expect(transport.workingEndpoint, '/cgi-bin/luci/admin/ubus');
    expect(fake.paths, [
      '/ubus',
      '/cgi-bin/luci/admin/ubus',
      '/cgi-bin/luci/admin/ubus',
    ]);
  });

  test('clearCertError drops a stale certificate error', () async {
    final secure = await FakeRouter.secure();
    final client = HttpClient();
    X509Certificate? cert;
    client.badCertificateCallback = (c, host, port) {
      cert = c;
      return true;
    };
    final probe = await client.getUrl(
      Uri.parse('https://127.0.0.1:${secure.port}/'),
    );
    await (await probe.close()).drain<void>();
    client.close(force: true);
    await secure.close();
    fake.script(
      (_) => FakeResponse(
        body: ubusOk({}).body,
        delay: const Duration(milliseconds: 600),
      ),
    );
    final guard = TlsGuard(
      PinStore(
        MemoryKeyValueStore({
          'accepted_certificates': jsonEncode({
            '127.0.0.1:${fake.port}': 'abc',
          }),
        }),
      ),
    );
    await guard.primePins();
    expect(guard.check(cert!, '127.0.0.1', fake.port), false);
    final transport = Transport(
      host: fake.host,
      https: false,
      guard: guard,
      receiveTimeout: const Duration(milliseconds: 150),
    );
    transports.add(transport);
    transport.clearCertError();
    final error = await failure(transport.call(anon, 'o', 'm', {}));
    expect(error.kind, CoreErrorKind.timeout);
  });

  test('list sends method list', () async {
    fake.script((_) => ubusOk({'read': {}}));
    final result = await open().list('tok', 'uci');
    expect(result.data, {'read': {}});
    final request = fake.requests.single;
    expect(request.json['method'], 'list');
    expect(request.rpc, ['tok', 'uci']);
  });

  test('list reads the plain object map uhttpd sends', () async {
    fake.script(
      (_) => raw(
        '{"jsonrpc":"2.0","id":1,"result":{"luci.bandix":{"getStatus":{}}}}',
      ),
    );
    final result = await open().list('tok', '*');
    expect(result.status, 0);
    expect(result.data.keys, ['luci.bandix']);
  });

  test('postRaw returns status, headers, body and url', () async {
    fake.script(
      (_) => FakeResponse(
        status: 302,
        headers: {
          'Set-Cookie': ['a=1', 'b=2'],
          'Location': ['/x'],
        },
        body: 'hi',
      ),
    );
    final response = await open().postRaw('/p', form: {'a': 'b c'});
    expect(response.statusCode, 302);
    expect(response.body, 'hi');
    expect(response.headers['set-cookie'], ['a=1', 'b=2']);
    expect(response.finalUrl, endsWith('/p'));
    expect(fake.requests.single.bodyText, 'a=b+c');
  });

  test('download posts to cgi-download and returns the bytes', () async {
    fake.script((_) => raw('abc'));
    final bytes = await open().download('tok', '/dev/mtdblock2');
    expect(bytes, utf8.encode('abc'));
    expect(fake.requests.single.path, '/cgi-bin/cgi-download');
    expect(
      fake.requests.single.bodyText,
      'sessionid=tok&path=%2Fdev%2Fmtdblock2',
    );
  });

  test('download answers null when the router refuses', () async {
    fake.script((_) => raw('denied', status: 403));
    expect(await open().download('tok', '/dev/mtdblock2'), isNull);
  });
}
