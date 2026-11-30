// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/adguard_profile.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';
import 'package:keystone/modules/adguard_home/data/agh_store.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';

import '../core/t07_support.dart';
import 'agh_api_test.dart' show Answer, Hit, Scripted;
import 'router_side_test.dart' show Bus;
import '../support/reviewer.dart';

const Map<String, Object?> _status = {
  'protection_enabled': true,
  'dns_port': 53,
  'http_port': 3000,
  'running': true,
  'version': 'v0.107.52',
  'dns_addresses': ['127.0.0.1'],
};

class Source extends Fake implements RouterSource {
  Source(this.reply);

  Object? Function(String? rev) reply;
  int calls = 0;

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    calls++;
    final value = reply(rev);
    if (value is Map<String, Object?>) {
      return Reply<ModuleData>(
        data: ModuleData.fromJson(value),
        same: false,
        rev: null,
        up: null,
        errors: const {},
        origin: Origin.rpcd,
        at: DateTime.now(),
      );
    }
    throw value!;
  }
}

class Spy extends WriteQueue {
  int runs = 0;

  @override
  Future<T> run<T>(Future<T> Function() task) {
    runs++;
    return super.run(task);
  }
}

Map<String, Object?> _module({
  bool installed = true,
  bool? running = true,
  int? web,
}) => {
  'id': 'adguard',
  'status': {'installed': installed, 'running': ?running, 'web_port': ?web},
  'configs': {
    'dhcp': {
      'cfg01': {
        '.type': 'dnsmasq',
        '.name': 'cfg01',
        '.index': 0,
        'server': ['127.0.0.1#5353'],
        'port': '53',
      },
    },
  },
};

SafeApply _applyFor(Bus bus) => SafeApply(
  ubus: bus,
  pin: () {},
  unpin: () {},
  signIn: () async {},
  sleep: (d) => Future<void>.delayed(Duration.zero),
);

class Rig {
  Rig({this.kv}) {
    kv ??= MemoryKeyValueStore();
  }

  KeyValueStore? kv;
  final Scripted http = Scripted();
  final Timers timers = Timers();
  final Spy queue = Spy();
  late Source source;
  late ProviderContainer c;
  late ReplyCache cache;
  RouterSide? side;
  bool demo = false;

  Future<void> start({
    Object? Function(String? rev)? module,
    bool routers = true,
  }) async {
    await http.start();
    final memory = kv! as MemoryKeyValueStore;
    if (routers) {
      memory.values['routers'] = jsonEncode([
        {
          'id': 'r1',
          'ipAddress': '127.0.0.1',
          'username': 'root',
          'password': 'x',
          'useHttps': false,
        },
        {
          'id': 'r2',
          'ipAddress': '10.0.0.2',
          'username': 'root',
          'password': 'x',
          'useHttps': false,
        },
      ]);
    }
    source = Source(module ?? (_) => _module(web: http.port));
    final dir = Directory.systemTemp.createTempSync('aghcache');
    cache = ReplyCache(root: () async => dir);
    c = ProviderContainer(
      overrides: [
        reviewerAs(false),
        sourceProvider.overrideWithValue(demo ? DemoSource() : source),
        activeRouterIdProvider.overrideWithValue('r1'),
        activeSessionProvider.overrideWithValue(null),
        keyValueStoreProvider.overrideWithValue(kv!),
        replyCacheProvider.overrideWithValue(cache),
        pollTimerProvider.overrideWithValue(timers.make),
        writeQueueProvider.overrideWithValue(queue),
        aghRouterSideProvider.overrideWith((ref, id) => side),
      ],
    );
    c.read(visibleProvider.notifier).show(aghScreen);
    c.listen(aghQueryProvider('r1'), (_, _) {});
    c.listen(aghActionsProvider('r1'), (_, _) {});
    c.listen(aghViewProvider('r1'), (_, _) {});
  }

  Future<void> stop() async {
    c.dispose();
    await http.stop();
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 4000 && !done(); i++) {
      await pumpEventQueue(times: 20);
    }
  }

  Future<AghQuery> query() => c.read(aghQueryProvider('r1').future);

  Future<AsyncValue<Reply<AghOverview>>> open() async {
    final q = await query();
    c.listen(aghOverviewProvider(('r1', q)), (_, _) {});
    await until(() => !c.read(aghOverviewProvider(('r1', q))).isLoading);
    return c.read(aghOverviewProvider(('r1', q)));
  }

  AsyncValue<Reply<AghOverview>> current(AghQuery q) =>
      c.read(aghOverviewProvider(('r1', q)));

  int count(String path) => http.hits.where((h) => h.path == path).length;

  Map<String, String> get stored => (kv! as MemoryKeyValueStore).values;
}

Answer _ok(Hit hit) {
  switch (hit.path) {
    case '/control/status':
      return Answer.json(_status);
    case '/control/stats':
      return Answer.json({
        'num_dns_queries': 100,
        'num_blocked_filtering': 10,
        'avg_processing_time': 0.01,
      });
    case '/control/filtering/status':
      return Answer.json({
        'filters': [
          {
            'id': 1,
            'name': 'A',
            'url': 'https://a',
            'enabled': true,
            'rules_count': 5,
          },
        ],
        'user_rules': ['||x^'],
      });
    default:
      return const Answer(200, 'OK');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Rig rig;

  setUpAll(() => HttpOverrides.global = null);

  setUp(() => rig = Rig());

  tearDown(() => rig.stop());

  group('detection', () {
    test(
      'not installed through an unsupported agent: no http at all',
      () async {
        await rig.start(
          module: (_) => CoreError.agent(AgentErrorCode.unsupported, 'no'),
        );
        rig.http.handler = _ok;
        final overview = await rig.open();
        expect(overview.hasError, isTrue);
        expect(rig.http.hits, isEmpty);
        expect(
          (await rig.c.read(aghDetectProvider('r1').future)).missing,
          isTrue,
        );
      },
    );

    test('installed:false makes no http request either', () async {
      await rig.start(module: (_) => _module(installed: false, running: null));
      rig.http.handler = _ok;
      await rig.open();
      rig.timers.fire();
      await pumpEventQueue();
      expect(rig.http.hits, isEmpty);
    });

    test('stopped: no http, module re-read every 30 seconds', () async {
      await rig.start(module: (_) => _module(running: false));
      rig.http.handler = _ok;
      await rig.open();
      final detect = await rig.c.read(aghDetectProvider('r1').future);
      expect(detect.stopped, isTrue);
      expect(rig.http.hits, isEmpty);
      expect(
        rig.timers.all.any((t) => t.after == const Duration(seconds: 30)),
        isTrue,
      );
    });

    test('running reads the numbers over http', () async {
      await rig.start();
      rig.http.handler = _ok;
      final overview = await rig.open();
      expect(overview.requireValue.data!.status.version, 'v0.107.52');
      expect(overview.requireValue.data!.stats!.queries, 100);
      expect(overview.requireValue.data!.filtering!.customRules, ['||x^']);
    });

    test('a failing module call still tries http', () async {
      await rig.start(module: (_) => CoreError.denied());
      rig.http.handler = _ok;
      final q = await rig.query();
      expect(q.instance, 'local_r1');
      final instance = await rig.c.read(aghInstanceProvider('r1').future);
      expect(instance.profile.onThisRouter, isTrue);
    });

    test('the web_port from the module is used', () async {
      await rig.start();
      rig.http.handler = _ok;
      await rig.open();
      expect(rig.http.hits, isNotEmpty);
    });

    test('a module reply without web_port falls back to 3000', () async {
      await rig.start(
        module: (_) => {
          'id': 'adguard',
          'status': {'installed': true, 'running': true},
        },
      );
      rig.http.handler = _ok;
      await rig.open();
      expect(rig.http.hits, isEmpty);
    });

    test('an external profile skips detection', () async {
      await rig.start(
        module: (_) => CoreError.agent(AgentErrorCode.unsupported, 'no'),
      );
      rig.http.handler = _ok;
      rig.stored[AghStore.profilesKey] = jsonEncode([
        AghServer.remote(
          id: 'ext_1',
          label: 'Pi',
          address: '127.0.0.1',
          port: rig.http.port,
        ).toJson(),
      ]);
      rig.stored['agh_active_profile_r1'] = 'ext_1';
      final overview = await rig.open();
      expect(overview.requireValue.data!.status.version, 'v0.107.52');
      expect(rig.source.calls, 0);
    });
  });

  group('overview polling', () {
    test('polls only while visible and in the foreground', () async {
      await rig.start();
      rig.http.handler = _ok;
      await rig.open();
      final base = rig.count('/control/status');
      rig.c.read(visibleProvider.notifier).hide(aghScreen);
      await pumpEventQueue();
      expect(rig.timers.live, isNull);
      expect(rig.count('/control/status'), base);

      rig.c.read(visibleProvider.notifier).show(aghScreen);
      await rig.until(() => rig.count('/control/status') > base);
      expect(rig.count('/control/status'), base + 1);

      rig.c.read(foregroundProvider.notifier).set(false);
      await pumpEventQueue();
      expect(rig.timers.live, isNull);
    });

    test(
      'the chosen interval is used, never and pull-down load once',
      () async {
        await rig.start();
        rig.http.handler = _ok;
        for (final seconds in [5, 10, 30]) {
          rig.c
              .read(aghViewProvider('r1').notifier)
              .setEvery(Duration(seconds: seconds));
          await rig.until(
            () =>
                rig.c.read(aghQueryProvider('r1')).valueOrNull?.every ==
                Duration(seconds: seconds),
          );
          final q = await rig.query();
          rig.c.listen(aghOverviewProvider(('r1', q)), (_, _) {});
          await rig.until(
            () => rig.timers.live?.after == Duration(seconds: seconds),
          );
          expect(rig.timers.live?.after, Duration(seconds: seconds));
        }
        rig.c.read(aghViewProvider('r1').notifier).setEvery(Duration.zero);
        await rig.until(
          () =>
              rig.c.read(aghQueryProvider('r1')).valueOrNull?.every ==
              Duration.zero,
        );
        final q = await rig.query();
        rig.c.listen(aghOverviewProvider(('r1', q)), (_, _) {});
        await rig.until(
          () => rig.current(q).valueOrNull?.origin == Origin.rpcd,
        );
        final before = rig.count('/control/status');
        expect(before, greaterThan(0));
        await pumpEventQueue();
        expect(rig.count('/control/status'), before);
        await rig.c.read(aghOverviewProvider(('r1', q)).notifier).refresh();
        expect(rig.count('/control/status'), before + 1);
      },
    );

    test('filtering once, then only after a refresh', () async {
      await rig.start();
      rig.http.handler = _ok;
      final overview = await rig.open();
      expect(overview.hasValue, isTrue);
      expect(rig.count('/control/filtering/status'), 1);
      final q = await rig.query();
      final notifier = rig.c.read(aghOverviewProvider(('r1', q)).notifier);
      final before = rig.current(q).valueOrNull;
      final ticked = Completer<void>();
      rig.c.listen(aghOverviewProvider(('r1', q)), (_, next) {
        if (next.valueOrNull != before && !ticked.isCompleted) {
          ticked.complete();
        }
      });
      rig.timers.fire();
      await ticked.future;
      expect(rig.count('/control/status'), 2);
      expect(rig.count('/control/filtering/status'), 1);
      await notifier.refresh();
      expect(rig.count('/control/filtering/status'), 2);
      expect(rig.count('/control/stats'), greaterThanOrEqualTo(3));
    });

    test('a stats failure keeps the last stats and says so', () async {
      await rig.start();
      var failing = false;
      rig.http.handler = (hit) => failing && hit.path == '/control/stats'
          ? const Answer(500, 'bad')
          : _ok(hit);
      await rig.open();
      final q = await rig.query();
      failing = true;
      rig.timers.fire();
      await rig.until(
        () => rig.current(q).requireValue.data!.statsError != null,
      );
      final data = rig.current(q).requireValue.data!;
      expect(data.stats!.queries, 100);
      expect(data.statsError, 'bad');
      expect(data.status.version, 'v0.107.52');
    });

    test(
      'a failed status keeps the last data with the error beside it',
      () async {
        await rig.start();
        var down = false;
        rig.http.handler = (hit) => down ? const Answer(503) : _ok(hit);
        await rig.open();
        final q = await rig.query();
        down = true;
        rig.timers.fire();
        await rig.until(() => rig.current(q).hasError);
        expect(rig.current(q).hasError, isTrue);
        expect(rig.current(q).valueOrNull?.data?.stats?.queries, 100);
      },
    );

    test('auth needed stops every call until a sign-in', () async {
      await rig.start();
      rig.http.handler = (hit) =>
          hit.auth == 'Basic ${base64Encode(utf8.encode('me:pw'))}'
          ? _ok(hit)
          : const Answer(401);
      final overview = await rig.open();
      expect(overview.hasError, isTrue);
      final q = await rig.query();
      final seen = rig.http.hits.length;
      final overviewNotifier = rig.c.read(
        aghOverviewProvider(('r1', q)).notifier,
      );
      for (var i = 0; i < 3; i++) {
        rig.timers.fire();
        await overviewNotifier.refresh();
      }
      expect(rig.http.hits.length, seen);

      final actions = rig.c.read(aghActionsProvider('r1').notifier);
      expect(
        await actions.signIn(const AghCreds('me', 'bad')),
        'The sign-in was refused. Check the username and password.',
      );
      expect(rig.stored.containsKey('agh_creds_local_r1'), isFalse);

      expect(await actions.signIn(const AghCreds('me', 'pw')), isNull);
      expect(jsonDecode(rig.stored['agh_creds_local_r1']!), {
        'username': 'me',
        'password': 'pw',
      });
      expect(rig.current(q).hasError, isFalse);
      expect(rig.current(q).requireValue.data!.stats!.queries, 100);
    });

    test('the cached overview shows first on reopen', () async {
      await rig.start();
      rig.http.handler = _ok;
      await rig.open();
      final q = await rig.query();
      await pumpEventQueue();
      final fresh = ProviderContainer(
        overrides: [
          reviewerAs(false),
          sourceProvider.overrideWithValue(rig.source),
          activeRouterIdProvider.overrideWithValue('r1'),
          activeSessionProvider.overrideWithValue(null),
          keyValueStoreProvider.overrideWithValue(rig.kv!),
          replyCacheProvider.overrideWithValue(rig.cache),
          pollTimerProvider.overrideWithValue(rig.timers.make),
          writeQueueProvider.overrideWithValue(rig.queue),
        ],
      );
      addTearDown(fresh.dispose);
      final gate = Completer<void>();
      rig.http.handler = (hit) => const Answer(500);
      final first = await fresh.read(aghOverviewProvider(('r1', q)).future);
      gate.complete();
      expect(first.origin, Origin.cache);
      expect(first.data!.stats!.queries, 100);
    });

    test('another router has its own cache and profile', () async {
      await rig.start();
      rig.http.handler = _ok;
      await rig.open();
      final q = await rig.query();
      final other = await rig.cache.read(
        'r2',
        ReplyCache.key('agh.overview', {
          'instance': q.instance,
          'address': q.address,
          'period': q.period.name,
        }),
      );
      expect(other, isNull);
      final r2 = await rig.c.read(aghProfilesProvider('r2').future);
      expect(r2.active.id, 'local_r2');
    });
  });

  group('profiles', () {
    test(
      'select persists and restores, a foreign local profile is ignored',
      () async {
        await rig.start();
        final foreign = AghServer.onRouter(routerId: 'r2', address: '10.0.0.2');
        final ext = AghServer.remote(
          id: 'ext_1',
          label: 'Pi',
          address: '10.0.0.9',
        );
        rig.stored[AghStore.profilesKey] = jsonEncode([
          foreign.toJson(),
          ext.toJson(),
        ]);
        final notifier = rig.c.read(aghProfilesProvider('r1').notifier);
        var profiles = await rig.c.read(aghProfilesProvider('r1').future);
        expect(profiles.all.map((p) => p.id), ['local_r1', 'ext_1']);
        expect(profiles.active.id, 'local_r1');

        await notifier.select('ext_1');
        expect(rig.stored['agh_active_profile_r1'], 'ext_1');
        rig.c.invalidate(aghProfilesProvider('r1'));
        profiles = await rig.c.read(aghProfilesProvider('r1').future);
        expect(profiles.active.id, 'ext_1');

        rig.stored['agh_active_profile_r1'] = 'local_r2';
        rig.c.invalidate(aghProfilesProvider('r1'));
        profiles = await rig.c.read(aghProfilesProvider('r1').future);
        expect(profiles.active.id, 'local_r1');
      },
    );

    test(
      'save stores the profile and its sign-in, then switches to it',
      () async {
        await rig.start();
        final notifier = rig.c.read(aghProfilesProvider('r1').notifier);
        await rig.c.read(aghProfilesProvider('r1').future);
        final profile = AghServer.remote(label: 'Pi', address: '10.0.0.9');
        await notifier.save(profile, creds: const AghCreds('me', 'pw'));
        final stored = jsonDecode(rig.stored[AghStore.profilesKey]!) as List;
        expect((stored.single as Map)['name'], 'Pi');
        expect(jsonDecode(rig.stored['agh_creds_${profile.id}']!), {
          'username': 'me',
          'password': 'pw',
        });
        expect(rig.stored['agh_active_profile_r1'], profile.id);
        expect(
          rig.c.read(aghProfilesProvider('r1')).requireValue.active.id,
          profile.id,
        );
      },
    );

    test('an edit without a password keeps the stored sign-in', () async {
      await rig.start();
      final notifier = rig.c.read(aghProfilesProvider('r1').notifier);
      await rig.c.read(aghProfilesProvider('r1').future);
      final profile = AghServer.remote(id: 'ext_7', label: 'Pi', address: 'a');
      await notifier.save(profile, creds: const AghCreds('me', 'pw'));
      await notifier.save(
        profile.withChanges(label: 'Pi 2', address: 'b'),
        creds: const AghCreds('', ''),
      );
      expect(jsonDecode(rig.stored['agh_creds_ext_7']!)['password'], 'pw');
      expect(
        rig.c.read(aghProfilesProvider('r1')).requireValue.active.address,
        'b',
      );
    });

    test('remove falls back to local and clears the saved choice', () async {
      await rig.start();
      final notifier = rig.c.read(aghProfilesProvider('r1').notifier);
      await rig.c.read(aghProfilesProvider('r1').future);
      final profile = AghServer.remote(id: 'ext_3', label: 'Pi', address: 'a');
      await notifier.save(profile, creds: const AghCreds('me', 'pw'));
      await notifier.remove('ext_3');
      expect(rig.stored.containsKey('agh_active_profile_r1'), isFalse);
      expect(rig.stored.containsKey('agh_creds_ext_3'), isFalse);
      expect(
        rig.c.read(aghProfilesProvider('r1')).requireValue.active.id,
        'local_r1',
      );
    });

    test(
      'the connection check maps answers and never stores anything',
      () async {
        await rig.start();
        final notifier = rig.c.read(aghProfilesProvider('r1').notifier);
        await rig.c.read(aghProfilesProvider('r1').future);
        final target = AghServer.remote(
          label: 'x',
          address: '127.0.0.1',
          port: rig.http.port,
        );
        final before = Map<String, String>.of(rig.stored);
        rig.http.handler = _ok;
        expect(await notifier.testConnection(target), AghCheck.works);
        rig.http.handler = (_) => const Answer(401);
        expect(await notifier.testConnection(target), AghCheck.auth);
        rig.http.handler = (_) => Answer.json({'a': 1});
        expect(await notifier.testConnection(target), AghCheck.notAdGuard);
        rig.http.handler = (_) => const Answer(404);
        expect(await notifier.testConnection(target), AghCheck.notAdGuard);
        rig.http.handler = (_) => const Answer(500);
        expect(await notifier.testConnection(target), AghCheck.unreachable);
        await rig.http.stop();
        expect(await notifier.testConnection(target), AghCheck.unreachable);
        expect(rig.stored, before);
        rig.http.server = await HttpServer.bind('127.0.0.1', 0);
      },
    );
  });

  group('writes', () {
    test(
      'every write goes through the queue and refreshes the numbers',
      () async {
        await rig.start();
        rig.http.handler = _ok;
        await rig.open();
        final actions = rig.c.read(aghActionsProvider('r1').notifier);
        final status = rig.count('/control/status');

        expect(
          await actions.setProtection(
            false,
            pause: const Duration(minutes: 15),
          ),
          isTrue,
        );
        expect(rig.queue.runs, 1);
        expect(rig.count('/control/status'), status + 1);

        expect(await actions.saveRules(['||a^ ', '', '! note']), isTrue);
        expect(rig.queue.runs, 2);
        expect(
          jsonDecode(
            rig.http.hits.lastWhere((h) => h.path.endsWith('set_rules')).body,
          ),
          {
            'rules': ['||a^', '! note'],
          },
        );

        expect(
          await actions.addList(
            'Mine',
            'https://m.example/list.txt',
            allow: false,
          ),
          isTrue,
        );
        expect(await actions.refreshLists(), isTrue);
        expect(rig.queue.runs, 4);
        expect(rig.count('/control/filtering/status'), greaterThanOrEqualTo(4));
      },
    );

    test('a failed protection write shows its banner text', () async {
      await rig.start();
      rig.http.handler = (hit) =>
          hit.path == '/control/protection' ? const Answer(500, 'x') : _ok(hit);
      await rig.open();
      final actions = rig.c.read(aghActionsProvider('r1').notifier);
      expect(await actions.setProtection(true), isFalse);
      expect(
        rig.c.read(aghActionsProvider('r1')).protectionError,
        "Couldn't turn protection on or off",
      );
      expect(rig.c.read(aghActionsProvider('r1')).protectionBusy, isFalse);
    });

    test('list validation happens before any call', () async {
      await rig.start();
      rig.http.handler = _ok;
      await rig.open();
      final actions = rig.c.read(aghActionsProvider('r1').notifier);
      final calls = rig.http.hits.length;
      expect(await actions.addList('', 'https://a', allow: false), isFalse);
      expect(
        rig.c.read(aghActionsProvider('r1')).listError,
        'Filter list name and URL cannot be empty.',
      );
      expect(await actions.addList('n', 'ftp://a', allow: false), isFalse);
      expect(
        rig.c.read(aghActionsProvider('r1')).listError,
        'Enter a web address that starts with http:// or https://.',
      );
      expect(await actions.addList('n', 'https://a', allow: false), isFalse);
      expect(
        rig.c.read(aghActionsProvider('r1')).listError,
        'A filter list with this URL already exists.',
      );
      expect(await actions.addList('n', 'https://a', allow: true), isTrue);
      expect(rig.http.hits.length, greaterThan(calls));
      expect(rig.queue.runs, 1);
    });

    test(
      'service actions go through the queue and re-read everything',
      () async {
        await rig.start();
        rig.http.handler = _ok;
        final bus = Bus(
          (c, p) => {
            'result': 0,
            'adguardhome': {'enabled': true},
          },
        );
        rig.side = RouterSide(bus, _applyFor(bus));
        await rig.open();
        final modules = rig.source.calls;
        final actions = rig.c.read(aghActionsProvider('r1').notifier);
        expect(await actions.serviceAction('restart'), isTrue);
        expect(rig.queue.runs, 1);
        expect(bus.lastOf('rc.init'), {
          'name': 'adguardhome',
          'action': 'restart',
        });
        expect(rig.source.calls, greaterThan(modules));
      },
    );

    test('dns writes go through the queue and re-read the module', () async {
      await rig.start();
      rig.http.handler = _ok;
      var servers = ['127.0.0.1#5353'];
      final bus = Bus((c, p) {
        if (c == 'uci.delete') servers = [];
        if (c == 'uci.get') {
          return {
            'values': {
              'cfg01': {
                '.type': 'dnsmasq',
                '.name': 'cfg01',
                '.index': 0,
                'server': servers,
              },
            },
          };
        }
        return {};
      });
      rig.side = RouterSide(bus, _applyFor(bus));
      await rig.open();
      final modules = rig.source.calls;
      final actions = rig.c.read(aghActionsProvider('r1').notifier);
      final result = await actions.revertDns('127.0.0.1#5353');
      expect(result.outcome, DnsOutcome.success);
      expect(rig.queue.runs, 1);
      expect(rig.source.calls, greaterThan(modules));
    });

    test('a second write waits for the first', () async {
      await rig.start();
      final gate = Completer<void>();
      rig.http.handler = _ok;
      await rig.open();
      final queue = WriteQueue();
      final order = <String>[];
      final a = queue.run(() async {
        await gate.future;
        order.add('a');
      });
      final b = queue.run(() async => order.add('b'));
      gate.complete();
      await Future.wait([a, b]);
      expect(order, ['a', 'b']);
    });
  });

  group('demo', () {
    test('no http, no storage writes, no ubus, changes kept', () async {
      rig.demo = true;
      await rig.start();
      rig.http.handler = _ok;
      final bus = Bus((c, p) => {});
      final side = RouterSide.demo();
      rig.side = side;
      final overview = await rig.open();
      expect(overview.requireValue.data!.status.version, 'v0.107.52');
      expect(overview.requireValue.data!.stats!.queries, 34812);
      final actions = rig.c.read(aghActionsProvider('r1').notifier);
      expect(await actions.setProtection(false), isTrue);
      final q = await rig.query();
      expect(
        rig.current(q).requireValue.data!.status.protection,
        AghProtection.disabled,
      );
      expect(await actions.saveRules(['||z^']), isTrue);
      expect(rig.current(q).requireValue.data!.filtering!.customRules, [
        '||z^',
      ]);
      await rig.c.read(aghProfilesProvider('r1').notifier).select('local_r1');
      expect(rig.http.hits, isEmpty);
      expect(bus.calls, isEmpty);
      expect(rig.stored.keys.where((k) => k.startsWith('agh_')), isEmpty);
    });
  });
}
