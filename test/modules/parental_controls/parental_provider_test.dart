// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/parental_controls/parental_models.dart';
import 'package:keystone/modules/parental_controls/parental_provider.dart';
import 'package:keystone/modules/parental_controls/parental_writer.dart';

import '../diagnostics/fakes.dart' show FakeSource, reply;
import '../system_backup_upgrade/support.dart' show FakeUbus;
import '../../support/reviewer.dart';

class Stub implements KeyValueStore {
  Stub({this.reviewer = false});

  final bool reviewer;
  final Map<String, String> store = {};

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> write(String key, String value) async => store[key] = value;

  @override
  Future<void> delete(String key) async => store.remove(key);
}

class ParentalSource extends FakeSource {
  ParentalSource(this.configs);

  Map<String, Object?> configs;

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    calls.add('module $id');
    if (id != 'parental') throw CoreError.notFound();
    await gate?.future;
    return reply(ModuleData.fromJson({'id': 'parental', 'configs': configs}));
  }
}

const sam = {
  '.type': 'profile',
  'name': 'Sam',
  'is_paused': '0',
  'is_enabled': '1',
  'mac': ['aa:bb:cc:dd:ee:01'],
};

typedef Rig = ({
  ProviderContainer c,
  FakeUbus ubus,
  Stub app,
  ParentalSource source,
  ReplyCache cache,
});

Rig rig({
  Map<String, Object?>? configs,
  bool reviewer = false,
  Object? Function(String name, Json params)? handler,
}) {
  final ubus = FakeUbus((name, params) {
    final h = handler?.call(name, params);
    if (h != null) return h;
    if (name.startsWith('uci.') || name.startsWith('rc.')) {
      return <String, Object?>{};
    }
    if (name == 'file.read' && params['path'] == guardPath) {
      return {'data': guardScript};
    }
    if (name == 'file.stat' && params['path'] == '/etc/config/parental') {
      return {'type': 'file'};
    }
    if (name == 'file.read' && params['path'] == '/etc/crontabs/root') {
      return {'data': '$guardCron\n'};
    }
    return CoreError.notFound();
  });
  final dir = Directory.systemTemp.createTempSync('parental');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final app = Stub(reviewer: reviewer);
  final cache = ReplyCache(root: () async => dir);
  final source = ParentalSource(
    configs ??
        {
          'parental': {'s1': sam},
          'firewall': <String, Object?>{},
          'dhcp': <String, Object?>{},
        },
  );
  final c = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(app),
      reviewerAs(reviewer),
      replyCacheProvider.overrideWithValue(cache),
      sourceProvider.overrideWithValue(source),
      activeSessionProvider.overrideWithValue(null),
      activeRouterIdProvider.overrideWithValue('r1'),
      writeQueueProvider.overrideWithValue(WriteQueue()),
    ],
  );
  addTearDown(c.dispose);
  return (c: c, ubus: ubus, app: app, source: source, cache: cache);
}

ParentalNotifier notifier(Rig r) {
  final n = r.c.read(parentalProvider('r1').notifier);
  n.writerFor = () => ParentalWriter(
    null,
    WriteQueue(),
    r.app.reviewer,
    r.source,
    ubus: r.ubus,
    safe: () => SafeApply(
      ubus: r.ubus,
      pin: () {},
      unpin: () {},
      signIn: () async {},
      sleep: (_) async {},
    ),
  );
  return n;
}

Future<ParentalState> loaded(Rig r) async {
  final sub = r.c.listen(parentalProvider('r1'), (_, _) {});
  addTearDown(sub.close);
  for (var i = 0; i < 50 && r.c.read(parentalProvider('r1')).loading; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  await pumpEventQueue();
  return r.c.read(parentalProvider('r1'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('people come from the parental config of the module reply', () async {
    final r = rig();
    final s = await loaded(r);
    expect(s.loading, isFalse);
    expect(s.people.single.name, 'Sam');
    expect(r.source.calls, ['module parental']);
  });

  test('agent reply without the parental config falls back to uci', () async {
    final r = rig(configs: {'firewall': <String, Object?>{}});
    final sub = r.c.listen(parentalProvider('r1'), (_, _) {});
    addTearDown(sub.close);
    final n = r.c.read(parentalProvider('r1').notifier);
    n.busFor = () => r.ubus;
    await loaded(r);
    for (var i = 0; i < 20; i++) {
      await pumpEventQueue();
    }
    expect(r.ubus.names, contains('uci.get'));
    expect(r.c.read(parentalProvider('r1')).people, isEmpty);
  });

  test('a pause writes, logs the activity and stores it', () async {
    final r = rig();
    await loaded(r);
    final n = notifier(r);
    final p = r.c.read(parentalProvider('r1')).people.single;
    expect(await n.pause(p, PauseDuration.oneHour), isNull);
    expect(r.ubus.names, contains('uci.apply'));
    final s = r.c.read(parentalProvider('r1'));
    expect(s.activity.first.kind, ProfileEventKind.paused);
    expect(r.app.store[storeKey('r1')], contains('paused'));
    expect(r.app.store[storeKey('r1')], isNot(contains('profiles')));
  });

  test('a second write for the same person is refused while busy', () async {
    final gate = Completer<void>();
    final r = rig(
      handler: (name, _) => name == 'uci.add'
          ? gate.future.then((_) => <String, Object?>{})
          : null,
    );
    await loaded(r);
    final n = notifier(r);
    final p = r.c.read(parentalProvider('r1')).people.single;
    final first = n.pause(p, PauseDuration.indefinite);
    await pumpEventQueue();
    expect(r.c.read(parentalProvider('r1')).pending, {'s1'});
    expect(await n.resume(p), busyText);
    gate.complete();
    expect(await first, isNull);
    expect(r.c.read(parentalProvider('r1')).pending, isEmpty);
  });

  test('failure texts name the person and the action', () async {
    final r = rig(
      handler: (name, _) => name == 'uci.add' ? CoreError.timeout() : null,
    );
    await loaded(r);
    final n = notifier(r);
    final p = r.c.read(parentalProvider('r1')).people.single;
    expect(
      await n.pause(p, PauseDuration.oneHour),
      startsWith("Couldn't pause Sam: "),
    );
    expect(
      await n.resume(p.copyWith(paused: true)),
      startsWith("Couldn't turn Sam's internet back on: "),
    );
    expect(
      await n.setEnabled(p, false),
      startsWith("Couldn't turn Sam's rules on or off: "),
    );
    expect(await n.remove(p), isNull);
    final denied = rig(
      handler: (name, _) => name == 'uci.add' ? CoreError.denied() : null,
    );
    await loaded(denied);
    final d = notifier(denied);
    expect(
      await d.pause(
        denied.c.read(parentalProvider('r1')).people.single,
        PauseDuration.oneHour,
      ),
      "This router login can't change the firewall.",
    );
  });

  test('a person no longer listed gives the gone text', () async {
    final r = rig();
    await loaded(r);
    final n = notifier(r);
    const ghost = KidProfile(
      id: 'ghost',
      name: 'Kim',
      icon: '',
      color: '',
      macs: [],
    );
    expect(
      await n.setEnabled(ghost, false),
      'Kim is gone. Pull down to refresh.',
    );
  });

  test(
    'old local people move to the router once, then only activity stays',
    () async {
      final r = rig(
        configs: {
          'parental': <String, Object?>{},
          'firewall': <String, Object?>{},
          'dhcp': <String, Object?>{},
        },
      );
      r.app.store[storeKey('r1')] =
          '{"profiles":[{"id":"abc123","name":"Kid","mac_addresses":["AA:BB:CC:DD:EE:05"]}],'
          '"activity_log":[{"profile_id":"abc123","profile_name":"Kid","event_type":"paused","timestamp":"2026-01-01T10:00:00Z"}]}';
      final sub = r.c.listen(parentalProvider('r1'), (_, _) {});
      addTearDown(sub.close);
      notifier(r);
      await loaded(r);
      for (var i = 0; i < 20; i++) {
        await pumpEventQueue();
      }
      final adds = [
        for (final c in r.ubus.log)
          if (c.name == 'uci.add') c.params['name'],
      ];
      expect(adds, contains('abc123'));
      expect(r.app.store[storeKey('r1')], isNot(contains('profiles')));
      expect(r.c.read(parentalProvider('r1')).activity.single.ownerName, 'Kid');
    },
  );

  test('reviewer mode changes the screen and sends nothing', () async {
    final r = rig(reviewer: true);
    await loaded(r);
    final n = notifier(r);
    final p = r.c.read(parentalProvider('r1')).people.single;
    expect(await n.pause(p, PauseDuration.indefinite), isNull);
    expect(r.c.read(parentalProvider('r1')).people.single.paused, isTrue);
    expect(r.ubus.log, isEmpty);
    expect(r.app.store, isEmpty);
  });

  test('held devices are those of people blocked now', () async {
    final r = rig(
      configs: {
        'parental': {
          's1': {...sam, 'is_paused': '1'},
          's2': {
            ...sam,
            'mac': ['aa:bb:cc:dd:ee:02'],
          },
          's3': {
            ...sam,
            'is_paused': '1',
            'is_enabled': '0',
            'mac': ['aa:bb:cc:dd:ee:03'],
          },
        },
      },
    );
    await loaded(r);
    expect(r.c.read(parentalHeldProvider('r1')), {'aa:bb:cc:dd:ee:01'});
  });

  test('used minutes follow the router date, not the phone date', () async {
    final routerNow = DateTime.utc(2020, 5, 1, 23, 30);
    final phoneDay = DateTime.now();
    final phoneStamp =
        '${phoneDay.year}${phoneDay.month.toString().padLeft(2, '0')}${phoneDay.day.toString().padLeft(2, '0')}';
    final r = rig(
      configs: {
        'parental': {
          's1': {...sam, 'daily_time_limit_minutes': '60'},
          's2': {...sam, 'daily_time_limit_minutes': '60'},
          's3': {...sam, 'daily_time_limit_minutes': '60'},
        },
      },
      handler: (name, params) => switch ((name, params['path'])) {
        ('system.info', _) => {
          'localtime': routerNow.millisecondsSinceEpoch ~/ 1000,
        },
        ('file.read', '/tmp/parental_used_s1') => {'data': '20200501:30\n'},
        ('file.read', '/tmp/parental_used_s2') => {'data': '$phoneStamp:50\n'},
        ('file.read', '/etc/parental_used_s3') => {'data': '20200501:60\n'},
        _ => null,
      },
    );
    final sub = r.c.listen(parentalProvider('r1'), (_, _) {});
    addTearDown(sub.close);
    r.c.read(parentalProvider('r1').notifier).busFor = () => r.ubus;
    await loaded(r);
    for (var i = 0; i < 20; i++) {
      await pumpEventQueue();
    }
    expect(r.c.read(parentalProvider('r1')).used, {'s1': 30, 's3': 60});
  });

  test('the cached reply shows before the router answers', () async {
    final r = rig();
    r.source.gate = Completer<void>();
    await r.cache.put(
      'r1',
      ReplyCache.key('module', {'id': 'parental'}),
      CachedReply(
        text:
            '{"id":"parental","configs":{"parental":{"c1":{".type":"profile","name":"Cached"}}}}',
        rev: 'x',
        at: DateTime.now(),
        origin: Origin.agent,
      ),
    );
    final s = await loaded(r);
    expect(s.loading, isFalse);
    expect(s.people.single.name, 'Cached');
    r.source.gate!.complete();
    for (var i = 0; i < 20; i++) {
      await pumpEventQueue();
    }
    expect(r.c.read(parentalProvider('r1')).people.single.name, 'Sam');
  });

  test('activity is kept per router', () async {
    final r = rig();
    r.app.store[storeKey('r1')] =
        '{"activity_log":[{"profile_id":"a","profile_name":"One","event_type":"paused","timestamp":"2026-01-01T10:00:00Z"}]}';
    r.app.store[storeKey('r2')] =
        '{"activity_log":[{"profile_id":"b","profile_name":"Two","event_type":"resumed","timestamp":"2026-01-01T10:00:00Z"}]}';
    final s1 = r.c.listen(parentalProvider('r1'), (_, _) {});
    final s2 = r.c.listen(parentalProvider('r2'), (_, _) {});
    addTearDown(s1.close);
    addTearDown(s2.close);
    for (var i = 0; i < 20; i++) {
      await pumpEventQueue();
    }
    expect(r.c.read(parentalProvider('r1')).activity.single.ownerName, 'One');
    expect(r.c.read(parentalProvider('r2')).activity.single.ownerName, 'Two');
    await loaded(r);
    final n = notifier(r);
    await n.pause(
      r.c.read(parentalProvider('r1')).people.single,
      PauseDuration.oneHour,
    );
    expect(r.app.store[storeKey('r1')], contains('"paused"'));
    expect(r.app.store[storeKey('r1')], contains('Sam'));
    expect(r.app.store[storeKey('r2')], isNot(contains('Sam')));
  });
}
