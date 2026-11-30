import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';

import '../support/fake_router.dart';

class Server {
  int logins = 0;
  int calls = 0;
  int destroys = 0;
  String valid = '';
  bool denyAlways = false;
  bool refuseLogin = false;
  bool answer403 = false;
  bool destroyFails = false;
  int? forceStatus;
  Duration? loginDelay;
  Duration? callDelay;

  FakeResponse handle(FakeRequest request) {
    final params = request.rpc;
    if (params[1] == 'session' && params[2] == 'login') {
      if (refuseLogin) {
        return FakeResponse(body: ubusStatus(6).body, delay: loginDelay);
      }
      logins++;
      valid = 'tok$logins';
      return FakeResponse(
        body: ubusOk({'ubus_rpc_session': valid}).body,
        delay: loginDelay,
      );
    }
    if (params[1] == 'session' && params[2] == 'destroy') {
      destroys++;
      return destroyFails ? FakeResponse(status: 500) : ubusOk({});
    }
    calls++;
    final status = forceStatus;
    final FakeResponse response;
    if (status != null) {
      response = ubusStatus(status);
    } else if (denyAlways || params[0] != valid) {
      response = answer403 ? FakeResponse(status: 403) : ubusStatus(6);
    } else {
      response = ubusOk({'token': params[0]});
    }
    return FakeResponse(
      status: response.status,
      body: response.body,
      delay: callDelay,
    );
  }
}

void main() {
  late FakeRouter fake;
  late Server server;
  late Session session;
  final sessions = <Session>[];

  setUp(() async {
    server = Server();
    fake = await FakeRouter.start(handler: server.handle);
  });

  tearDown(() async {
    for (final s in sessions) {
      s.close();
    }
    sessions.clear();
    await fake.close();
  });

  RouterTarget target({bool https = false, String password = 'pw'}) =>
      RouterTarget(
        id: 'r',
        host: fake.host,
        username: 'root',
        password: password,
        https: https,
      );

  Session build({
    RouterTarget? router,
    Future<void> Function(bool https)? onSchemeChanged,
  }) {
    final guard = TlsGuard(PinStore(MemoryKeyValueStore()));
    final built = Session(
      target: router ?? target(),
      login: Login(guard: guard, stepLimit: const Duration(seconds: 3)),
      guard: guard,
      onSchemeChanged: onSchemeChanged,
    );
    sessions.add(built);
    return built;
  }

  Future<Session> signedIn() async {
    session = build();
    await session.signIn();
    return session;
  }

  Future<CoreError> failure(Future<Object?> future) async {
    try {
      await future;
    } on CoreError catch (error) {
      return error;
    }
    fail('expected a CoreError');
  }

  test('signIn stores the token and calls carry it', () async {
    await signedIn();
    expect(session.signedIn, true);
    final data = await session.call('o', 'm', {});
    expect(data['token'], 'tok1');
    expect(fake.requests.last.rpc[0], 'tok1');
  });

  test('onSchemeChanged is called on fallback only', () async {
    final seen = <bool>[];
    final plain = build(onSchemeChanged: (https) async => seen.add(https));
    await plain.signIn();
    expect(seen, isEmpty);
    final fallback = build(
      router: target(https: true),
      onSchemeChanged: (https) async => seen.add(https),
    );
    await fallback.signIn();
    expect(seen, [false]);
    await fallback.call('o', 'm', {});
    expect(seen, [false]);
  });

  test('status 6 triggers one re-login and one repeat', () async {
    await signedIn();
    server.valid = 'dead';
    final data = await session.call('o', 'm', {});
    expect(data['token'], 'tok2');
    expect(server.logins, 2);
    expect(server.calls, 2);
  });

  test('HTTP 403 does the same', () async {
    await signedIn();
    server.valid = 'dead';
    server.answer403 = true;
    final data = await session.call('o', 'm', {});
    expect(data['token'], 'tok2');
    expect(server.logins, 2);
    expect(server.calls, 2);
  });

  test('five concurrent calls share one re-login', () async {
    await signedIn();
    server.loginDelay = const Duration(milliseconds: 200);
    server.callDelay = const Duration(milliseconds: 100);
    server.valid = 'dead';
    final results = await Future.wait([
      for (var i = 0; i < 5; i++) session.call('o', 'm', {}),
    ]);
    expect(results.map((r) => r['token']).toSet(), {'tok2'});
    expect(server.logins, 2);
    expect(server.calls, 10);
  });

  test('a second status 6 is denied', () async {
    await signedIn();
    server.denyAlways = true;
    final error = await failure(session.call('o', 'm', {}));
    expect(error.kind, CoreErrorKind.denied);
    expect(server.logins, 2);
  });

  test('a denied object does not re-login on every poll', () async {
    await signedIn();
    server.denyAlways = true;
    for (var i = 0; i < 4; i++) {
      final error = await failure(session.call('o', 'm', {}));
      expect(error.kind, CoreErrorKind.denied);
    }
    expect(server.logins, 2);
    expect(server.calls, 2);
    server.denyAlways = false;
    server.valid = 'dead';
    expect((await session.call('o2', 'm', {}))['token'], 'tok3');
  });

  test('a denial is remembered per params, not per method', () async {
    await signedIn();
    server.denyAlways = true;
    final error = await failure(session.call('file', 'read', {'path': '/a'}));
    expect(error.kind, CoreErrorKind.denied);
    server.denyAlways = false;
    expect(
      (await session.call('file', 'read', {'path': '/b'}))['token'],
      isNotNull,
    );
  });

  test('a throwing onSchemeChanged does not escape', () async {
    final fallback = build(
      router: target(https: true),
      onSchemeChanged: (https) async => throw StateError('x'),
    );
    await fallback.signIn();
    expect(fallback.signedIn, true);
  });

  test('re-login reuses the learned endpoint', () async {
    final proxy = await FakeRouter.start(
      handler: (request) => request.path == '/ubus'
          ? FakeResponse(status: 404)
          : server.handle(request),
    );
    final built = build(
      router: RouterTarget(
        id: 'r',
        host: proxy.host,
        username: 'root',
        password: 'pw',
        https: false,
      ),
    );
    await built.signIn();
    await built.call('o', 'm', {});
    final before = proxy.paths.where((p) => p == '/ubus').length;
    server.valid = 'dead';
    await built.call('o', 'm', {});
    final after = proxy.paths.where((p) => p == '/ubus').length;
    await proxy.close();
    expect(after, before);
    expect(server.logins, 2);
  });

  test('pinned session does not re-login', () async {
    await signedIn();
    server.valid = 'dead';
    session.pinSession();
    final error = await failure(session.call('o', 'm', {}));
    expect(error.kind, CoreErrorKind.sessionLost);
    expect(server.logins, 1);
    session.unpinSession();
    expect((await session.call('o', 'm', {}))['token'], 'tok2');
  });

  test('two pins need two unpins', () async {
    await signedIn();
    server.valid = 'dead';
    session.pinSession();
    session.pinSession();
    session.unpinSession();
    final error = await failure(session.call('o', 'm', {}));
    expect(error.kind, CoreErrorKind.sessionLost);
    session.unpinSession();
    expect((await session.call('o', 'm', {}))['token'], 'tok2');
  });

  test('replaceCredentials discards a running re-login', () async {
    await signedIn();
    server.loginDelay = const Duration(milliseconds: 300);
    server.valid = 'dead';
    final pending = session.call('o', 'm', {});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    session.replaceCredentials(target(password: 'new'), token: 'fresh');
    server.valid = 'fresh';
    final data = await pending;
    expect(data['token'], 'fresh');
    expect(fake.requests.last.rpc[0], 'fresh');
  });

  test('a stale re-login refused for the old password is dropped', () async {
    await signedIn();
    server.loginDelay = const Duration(milliseconds: 300);
    server.refuseLogin = true;
    server.valid = 'dead';
    final pending = session.call('o', 'm', {});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    session.replaceCredentials(target(password: 'new'), token: 'fresh');
    server.valid = 'fresh';
    expect((await pending)['token'], 'fresh');
  });

  test('re-login keeps the transport and its connection', () async {
    await signedIn();
    await session.call('o', 'm', {});
    server.valid = 'dead';
    await session.call('o', 'm', {});
    await session.call('o', 'm', {});
    final ports = fake.requests
        .where((r) => r.rpc[1] == 'o')
        .map((r) => r.remotePort)
        .toSet();
    expect(ports, hasLength(1));
  });

  test('a direct sign-in that went stale is sessionLost', () async {
    session = build();
    server.loginDelay = const Duration(milliseconds: 300);
    final pending = session.signIn();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    session.replaceCredentials(target(password: 'new'));
    final error = await failure(pending);
    expect(error.kind, CoreErrorKind.sessionLost);
    expect(session.signedIn, false);
  });

  test('replaceCredentials moves the transport to a new host', () async {
    await signedIn();
    final other = await FakeRouter.start(handler: server.handle);
    final moved = RouterTarget(
      id: 'r',
      host: other.host,
      username: 'root',
      password: 'pw',
      https: false,
    );
    session.replaceCredentials(moved, token: server.valid);
    await session.call('o', 'm', {});
    final hits = other.requests.length;
    await other.close();
    expect(hits, 1);
  });

  test('close forgets the token', () async {
    await signedIn();
    session.close();
    expect(session.signedIn, false);
  });

  test('a failed re-login forgets the token', () async {
    await signedIn();
    server.valid = 'dead';
    server.refuseLogin = true;
    await failure(session.call('o', 'm', {}));
    expect(session.signedIn, false);
  });

  test('a call before sign-in is sessionLost', () async {
    session = build();
    final error = await failure(session.call('o', 'm', {}));
    expect(error.kind, CoreErrorKind.sessionLost);
  });

  test('a refused re-login is sessionLost', () async {
    await signedIn();
    server.valid = 'dead';
    server.refuseLogin = true;
    final error = await failure(session.call('o', 'm', {}));
    expect(error.kind, CoreErrorKind.sessionLost);
  });

  test('signOut destroys the session', () async {
    await signedIn();
    await session.signOut();
    expect(server.destroys, 1);
    expect(session.signedIn, false);
    final error = await failure(session.call('o', 'm', {}));
    expect(error.kind, CoreErrorKind.sessionLost);
  });

  test('a failing destroy is ignored', () async {
    await signedIn();
    server.destroyFails = true;
    await session.signOut();
    expect(session.signedIn, false);
  });

  test('status mapping', () async {
    await signedIn();
    final expected = <int, CoreErrorKind>{
      4: CoreErrorKind.notFound,
      3: CoreErrorKind.methodMissing,
      7: CoreErrorKind.timeout,
      5: CoreErrorKind.ubus,
    };
    for (final entry in expected.entries) {
      server.forceStatus = entry.key;
      final error = await failure(session.call('o', 'm', {}));
      expect(error.kind, entry.value);
      if (entry.key == 5) expect(error.ubusStatus, 5);
    }
  });

  test('list uses the same rules', () async {
    await signedIn();
    expect((await session.list('uci'))['token'], 'tok1');
    expect(fake.requests.last.json['method'], 'list');
  });
}
