import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';

import '../support/fake_router.dart';

FakeResponse notFound() => FakeResponse(status: 404, body: 'no');

FakeHandler script({
  FakeResponse Function(FakeRequest)? ubusLogin,
  FakeResponse Function(FakeRequest)? form,
  FakeResponse Function(FakeRequest)? rpc,
  Set<String> good = const {},
}) {
  return (request) {
    if (request.path == '/ubus' || request.path == '/cgi-bin/luci/admin/ubus') {
      final params = request.rpc;
      if (params[2] == 'login') return ubusLogin?.call(request) ?? notFound();
      if (params[2] == 'access') {
        return ubusOk({'access': good.contains(params[0])});
      }
      return ubusStatus(4);
    }
    if (request.path == '/cgi-bin/luci/rpc/auth') {
      return rpc?.call(request) ?? notFound();
    }
    return form?.call(request) ?? notFound();
  };
}

FakeResponse cookie(String value, {String name = 'sysauth'}) => FakeResponse(
  status: 302,
  headers: {
    'Set-Cookie': ['$name=$value; path=/'],
    'Location': ['/cgi-bin/luci/'],
  },
);

class Mux {
  Mux._(this._server);

  final ServerSocket _server;

  int get port => _server.port;

  static Future<Mux> start(int plainPort, int securePort) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final mux = Mux._(server);
    server.listen((client) async {
      final chunks = StreamIterator<List<int>>(client);
      if (!await chunks.moveNext()) return;
      final head = chunks.current;
      final backend = await Socket.connect(
        InternetAddress.loopbackIPv4,
        head.first == 0x16 ? securePort : plainPort,
      );
      backend.add(head);
      backend.listen(client.add, onDone: client.destroy);
      while (await chunks.moveNext()) {
        backend.add(chunks.current);
      }
      backend.destroy();
    });
    return mux;
  }

  Future<void> close() => _server.close();
}

void main() {
  final fakes = <FakeRouter>[];
  final guards = <TlsGuard>[];
  Mux? mux;

  tearDown(() async {
    for (final fake in fakes) {
      await fake.close();
    }
    fakes.clear();
    guards.clear();
    await mux?.close();
    mux = null;
  });

  Future<FakeRouter> start(FakeHandler handler) async {
    final fake = await FakeRouter.start(handler: handler);
    fakes.add(fake);
    return fake;
  }

  Future<FakeRouter> startSecure(FakeHandler handler) async {
    final fake = await FakeRouter.secure(handler: handler);
    fakes.add(fake);
    return fake;
  }

  TlsGuard newGuard([KeyValueStore? store]) {
    final guard = TlsGuard(PinStore(store ?? MemoryKeyValueStore()));
    guards.add(guard);
    return guard;
  }

  RouterTarget target(String host, {bool https = false, bool worked = false}) =>
      RouterTarget(
        id: 'r',
        host: host,
        username: 'root',
        password: 'p w&1',
        https: https,
        httpsWorked: worked,
      );

  Future<LoginOutcome> signIn(
    String host, {
    bool https = false,
    bool worked = false,
    Duration stepLimit = const Duration(seconds: 3),
    TlsGuard? guard,
  }) async {
    final login = Login(guard: guard ?? newGuard(), stepLimit: stepLimit);
    return login.signIn(target(host, https: https, worked: worked));
  }

  String tokenOf(LoginOutcome outcome) {
    expect(outcome, isA<SignedIn>());
    return (outcome as SignedIn).token;
  }

  test('steps run in order', () async {
    final fake = await start(
      script(
        ubusLogin: (_) => ubusStatus(2),
        rpc: (_) => FakeResponse(body: '{"id":1,"result":"rtok"}'),
        good: {'rtok'},
      ),
    );
    final outcome = await signIn(fake.host);
    expect(tokenOf(outcome), 'rtok');
    expect(fake.paths, [
      '/ubus',
      '/cgi-bin/luci/',
      '/cgi-bin/luci',
      '/cgi-bin/luci/admin/',
      '/cgi-bin/luci/rpc/auth',
      '/ubus',
    ]);
  });

  test('token from the ubus reply', () async {
    final fake = await start(
      script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'utok'})),
    );
    final outcome = await signIn(fake.host);
    expect(tokenOf(outcome), 'utok');
    expect((outcome as SignedIn).https, false);
    final login = fake.requests.single.rpc;
    expect(login[0], '0' * 32);
    expect(login[3], {
      'username': 'root',
      'password': 'p w&1',
      'timeout': 3600,
    });
  });

  test('token from sysauth, sysauth_https and quoted cookies', () async {
    for (final (name, value, expected) in [
      ('sysauth', 'abc123', 'abc123'),
      ('sysauth_https', 'def456', 'def456'),
      ('sysauth', '"quoted1"', 'quoted1'),
    ]) {
      final fake = await start(
        script(
          form: (_) => cookie(value, name: name),
          good: {expected},
        ),
      );
      expect(tokenOf(await signIn(fake.host)), expected);
    }
  });

  test('deleted and empty cookies are ignored', () async {
    for (final value in ['deleted', '', 'expired', 'null']) {
      final fake = await start(
        script(
          form: (_) => cookie(value),
          good: {'deleted', 'expired', 'null'},
        ),
      );
      expect(await signIn(fake.host), isA<Unreachable>(), reason: value);
    }
  });

  test('stok in Location, short stok ignored', () async {
    var fake = await start(
      script(
        form: (_) => FakeResponse(
          status: 302,
          headers: {
            'Location': ['/cgi-bin/luci/;stok=0123456789abcdef/admin'],
          },
        ),
        good: {'0123456789abcdef'},
      ),
    );
    expect(tokenOf(await signIn(fake.host)), '0123456789abcdef');
    fake = await start(
      script(
        form: (_) => FakeResponse(
          status: 302,
          headers: {
            'Location': ['/cgi-bin/luci/;stok=short/admin'],
          },
        ),
        good: {'short'},
      ),
    );
    expect(await signIn(fake.host), isA<Unreachable>());
  });

  test('JSON form reply with stok gives the token', () async {
    final fake = await start(
      script(
        form: (_) => FakeResponse(body: '{"stok":"jsontok"}'),
        good: {'jsontok'},
      ),
    );
    expect(tokenOf(await signIn(fake.host)), 'jsontok');
  });

  test('the form carries all four fields', () async {
    final fake = await start(script(form: (_) => cookie('t1'), good: {'t1'}));
    await signIn(fake.host);
    final form = fake.requests.firstWhere((r) => r.path == '/cgi-bin/luci/');
    final fields = Uri.splitQueryString(form.bodyText);
    expect(fields, {
      'luci_username': 'root',
      'luci_password': 'p w&1',
      'username': 'root',
      'password': 'p w&1',
    });
  });

  test('a form token failing session access moves on', () async {
    final fake = await start(
      script(
        form: (_) => cookie('ftok'),
        rpc: (_) => FakeResponse(body: '{"result":"rtok"}'),
        good: {'rtok'},
      ),
    );
    expect(tokenOf(await signIn(fake.host)), 'rtok');
  });

  test('access false rejects a form token', () async {
    final fake = await start(script(form: (_) => cookie('ftok')));
    expect(await signIn(fake.host), isA<Unreachable>());
  });

  test('credentials refusals', () async {
    final cases = <String, FakeHandler>{
      'login form': script(
        form: (_) => FakeResponse(body: '<input name="luci_password">'),
      ),
      'form 401': script(form: (_) => FakeResponse(status: 401)),
      'form 403': script(form: (_) => FakeResponse(status: 403)),
      'rpc 403': script(rpc: (_) => FakeResponse(status: 403)),
      'ubus 6': script(ubusLogin: (_) => ubusStatus(6)),
    };
    for (final entry in cases.entries) {
      final fake = await start(entry.value);
      expect(await signIn(fake.host), isA<WrongPassword>(), reason: entry.key);
    }
  });

  test('everything refused and nothing reachable is unreachable', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    expect(await signIn('127.0.0.1:$port'), isA<Unreachable>());
  });

  test('a stalled step counts as unreachable', () async {
    final fake = await start(
      (_) => FakeResponse(body: '{}', delay: const Duration(seconds: 2)),
    );
    final outcome = await signIn(
      fake.host,
      stepLimit: const Duration(milliseconds: 100),
    );
    expect(outcome, isA<Unreachable>());
  });

  group('schemes', () {
    test('https target against plain http falls back to http', () async {
      final fake = await start(
        script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'ptok'})),
      );
      final outcome = await signIn(fake.host, https: true);
      expect(tokenOf(outcome), 'ptok');
      expect((outcome as SignedIn).https, false);
    });

    test('http target against https falls back and pins', () async {
      final fake = await startSecure(
        script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'stok1'})),
      );
      final store = MemoryKeyValueStore();
      final outcome = await signIn(fake.host, guard: newGuard(store));
      expect((outcome as SignedIn).https, true);
      for (var i = 0; i < 100; i++) {
        if (store.values.containsKey('accepted_certificates')) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect((jsonDecode(store.values['accepted_certificates']!) as Map).keys, [
        '127.0.0.1:${fake.port}',
      ]);
    });

    test('a redirect to the other scheme triggers the fallback', () async {
      final plain = await start(
        (_) => FakeResponse(
          status: 302,
          headers: {
            'Location': ['https://127.0.0.1/'],
          },
        ),
      );
      final secure = await startSecure(
        script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'rtok'})),
      );
      mux = await Mux.start(plain.port, secure.port);
      final outcome = await signIn('127.0.0.1:${mux!.port}');
      expect(tokenOf(outcome), 'rtok');
      expect((outcome as SignedIn).https, true);
      expect(plain.requests, hasLength(5));
    });

    test('https that worked before never falls back to http', () async {
      final fake = await start(
        script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'ptok'})),
      );
      final outcome = await signIn(fake.host, https: true, worked: true);
      expect(outcome, isA<Unreachable>());
      expect(fake.requests, isEmpty);
    });

    test('a redirect to http counts as a failure once https worked', () async {
      final secure = await startSecure(
        (_) => FakeResponse(
          status: 302,
          headers: {
            'Location': ['http://127.0.0.1/'],
          },
        ),
      );
      final plain = await start(
        script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'x'})),
      );
      mux = await Mux.start(plain.port, secure.port);
      final host = '127.0.0.1:${mux!.port}';
      expect(await signIn(host, https: true, worked: true), isA<Unreachable>());
      expect(plain.requests, isEmpty);
      final open = await signIn(host, https: true);
      expect(tokenOf(open), 'x');
      expect((open as SignedIn).https, false);
    });

    test('a same-scheme redirect does not trigger the fallback', () async {
      final plain = await start(
        (_) => FakeResponse(
          status: 302,
          headers: {
            'Location': ['/elsewhere'],
          },
        ),
      );
      final secure = await startSecure(
        script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'x'})),
      );
      mux = await Mux.start(plain.port, secure.port);
      expect(await signIn('127.0.0.1:${mux!.port}'), isA<Unreachable>());
      expect(secure.requests, isEmpty);
    });

    test('a refusal stops the fallback', () async {
      final plain = await start(script(ubusLogin: (_) => ubusStatus(6)));
      final secure = await startSecure(
        script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'x'})),
      );
      mux = await Mux.start(plain.port, secure.port);
      expect(await signIn('127.0.0.1:${mux!.port}'), isA<WrongPassword>());
      expect(secure.requests, isEmpty);
    });

    test(
      'a refusal on the https run after an http redirect is WrongPassword',
      () async {
        final plain = await start(
          (_) => FakeResponse(
            status: 302,
            headers: {
              'Location': ['https://127.0.0.1/'],
            },
          ),
        );
        final secure = await startSecure(
          script(ubusLogin: (_) => ubusStatus(6)),
        );
        mux = await Mux.start(plain.port, secure.port);
        expect(await signIn('127.0.0.1:${mux!.port}'), isA<WrongPassword>());
      },
    );
  });

  test('a cleared pin is picked up by the next sign-in', () async {
    final fake = await startSecure(
      script(ubusLogin: (_) => ubusOk({'ubus_rpc_session': 'ctok'})),
    );
    final store = MemoryKeyValueStore({
      'accepted_certificates': jsonEncode({'127.0.0.1:${fake.port}': 'abc'}),
    });
    final login = Login(guard: newGuard(store));
    final router = target(fake.host, https: true);
    expect(await login.signIn(router), isA<CertProblem>());
    await PinStore(store).clearFor('127.0.0.1', fake.port);
    expect(await login.signIn(router), isA<SignedIn>());
  });

  test('a changed pin is loaded by sign-in and ends it at once', () async {
    final fake = await startSecure(script());
    final store = MemoryKeyValueStore({
      'accepted_certificates': jsonEncode({'127.0.0.1:${fake.port}': 'abc'}),
    });
    final guard = newGuard(store);
    final outcome = await signIn(fake.host, https: true, guard: guard);
    expect(outcome, isA<CertProblem>());
    expect((outcome as CertProblem).error.kind, CoreErrorKind.certChanged);
    expect(fake.requests, isEmpty);
  });
}
