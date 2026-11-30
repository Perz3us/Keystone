import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/config/app_config.dart';

import 'support/fake_router.dart';

FakeResponse _answer(FakeRequest request) {
  if (request.path != '/ubus') return FakeResponse(status: 404, body: 'no');
  return request.rpc[2] == 'login'
      ? ubusOk({'ubus_rpc_session': 'tok'})
      : ubusStatus(4);
}

void main() {
  late MemoryKeyValueStore kv;
  late Directory dir;
  late ProviderContainer container;
  final fakes = <FakeRouter>[];

  setUp(() {
    kv = MemoryKeyValueStore();
    dir = Directory.systemTemp.createTempSync('session');
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        replyCacheProvider.overrideWithValue(ReplyCache(root: () async => dir)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    for (final fake in fakes) {
      await fake.close();
    }
    fakes.clear();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> seed(
    FakeRouter fake, {
    bool https = false,
    bool worked = false,
  }) => kv.write(
    'routers',
    jsonEncode([
      {
        'id': 'r1',
        'ipAddress': fake.host,
        'username': 'root',
        'password': 'pw',
        'useHttps': https,
        'httpsWorked': worked,
      },
    ]),
  );

  Future<Map<String, Object?>> stored() async =>
      (jsonDecode((await kv.read('routers'))!) as List).single
          as Map<String, Object?>;

  Future<FakeRouter> plain() async {
    final fake = await FakeRouter.start(handler: _answer);
    fakes.add(fake);
    return fake;
  }

  Future<FakeRouter> secure() async {
    final fake = await FakeRouter.secure(handler: _answer);
    fakes.add(fake);
    return fake;
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  SessionNotifier notifier() => container.read(sessionProvider.notifier);

  test('signing in over https remembers that https worked', () async {
    final fake = await secure();
    await seed(fake, https: true);
    await container.read(sessionProvider.future);
    await notifier().signIn(routerId: 'r1');
    final saved = await stored();
    expect(saved['useHttps'], true);
    expect(saved['httpsWorked'], true);
  });

  test('a switch from http to https saves both', () async {
    final fake = await secure();
    await seed(fake);
    await container.read(sessionProvider.future);
    await notifier().signIn(routerId: 'r1');
    final saved = await stored();
    expect(saved['useHttps'], true);
    expect(saved['httpsWorked'], true);
  });

  test('a switch to http saves http and never sets httpsWorked', () async {
    final fake = await plain();
    await seed(fake, https: true);
    await container.read(sessionProvider.future);
    await notifier().signIn(routerId: 'r1');
    final saved = await stored();
    expect(saved['useHttps'], false);
    expect(saved['httpsWorked'], false);
  });

  test('a router that worked over https keeps the flag', () async {
    final fake = await secure();
    await seed(fake, https: true, worked: true);
    await container.read(sessionProvider.future);
    await notifier().signIn(routerId: 'r1');
    expect((await stored())['httpsWorked'], true);
  });

  group('demo mode', () {
    Future<void> openCore() async {
      final fake = await plain();
      await seed(fake);
      await container.read(sessionProvider.future);
      await notifier().signIn(routerId: 'r1');
      expect(container.read(sessionProvider).value, isA<SessionSignedIn>());
    }

    test('turning it on closes the session and shows the demo', () async {
      await openCore();
      await container.read(reviewerProvider.notifier).set(true);
      await settle();
      expect(container.read(sessionProvider).value, isA<SessionSignedOut>());
      expect(container.read(sourceProvider), isA<DemoSource>());
      expect(await kv.read(AppConfig.demoModeStoreKey), 'true');
    });

    test('the saved flag is read back at start', () async {
      await kv.write(AppConfig.demoModeStoreKey, 'true');
      expect(await container.read(reviewerProvider.notifier).load(), isTrue);
      expect(container.read(shownRouterProvider)?.host, '192.168.1.1');
    });

    test('leaving it saves false and needs a sign-in', () async {
      final reviewer = container.read(reviewerProvider.notifier);
      await reviewer.set(true);
      reviewer.noticeShown = true;
      await reviewer.set(false);
      expect(await kv.read(AppConfig.demoModeStoreKey), 'false');
      expect(container.read(sessionProvider).value, isA<SessionSignedOut>());
      await reviewer.set(true);
      expect(reviewer.noticeShown, isFalse);
    });
  });
}
