import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/speed/speed_screen.dart';
import 'support/reviewer.dart';

const _start =
    '{"type":"testStart","isp":"Isp","interface":{"externalIp":"1.2.3.4"},'
    '"server":{"name":"Jio","location":"Colombo"}}\n';
const _ping =
    '{"type":"ping","ping":{"jitter":2.1,"latency":31.4,"progress":1.0}}\n';
const _down =
    '{"type":"download","download":{"bandwidth":5000000,"progress":0.4}}\n';
const _result =
    '{"type":"result","ping":{"jitter":2.1,"latency":31.4},'
    '"download":{"bandwidth":5350000},"upload":{"bandwidth":1150000},'
    '"server":{"name":"Jio","location":"Colombo"}}\n';

class _FakeSession extends Session {
  _FakeSession._(RouterTarget target, TlsGuard guard)
    : super(
        target: target,
        login: Login(guard: guard),
        guard: guard,
      );

  factory _FakeSession() {
    final guard = TlsGuard(PinStore(MemoryKeyValueStore()));
    return _FakeSession._(
      const RouterTarget(
        id: 'r1',
        host: '10.0.0.1',
        username: 'root',
        password: '',
        https: false,
      ),
      guard,
    );
  }

  final List<String> scripts = <String>[];
  int reads = 0;
  bool installed = true;
  bool running = false;
  String out = '';
  String err = '';

  @override
  Future<Map<String, Object?>> call(
    String object,
    String method,
    Map<String, Object?> params, {
    Duration? timeout,
  }) async {
    if (method == 'read') {
      reads++;
      final path = params['path'] as String;
      if (path.endsWith('.err') && err.isEmpty) throw StateError('empty');
      return {'data': path.endsWith('.err') ? err : out};
    }
    final script = (params['params'] as List).last as String;
    scripts.add(script);
    if (script.contains('echo yes')) {
      return {
        'stdout': '${installed ? 'yes\n' : ''}${running ? '4242\n' : ''}',
      };
    }
    return {'stdout': ''};
  }
}

class _Foreground extends ForegroundNotifier {
  @override
  bool build() => true;

  void put(bool value) => state = value;
}

final _routerId = StateProvider<String?>((ref) => 'r1');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeSession session;
  late Directory dir;

  setUp(() {
    session = _FakeSession();
    dir = Directory.systemTemp.createTempSync('speed');
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<ProviderContainer> open(
    WidgetTester t, {
    Duration limit = const Duration(minutes: 2),
  }) async {
    t.view.physicalSize = const Size(390, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          activeSessionProvider.overrideWithValue(session),
          activeRouterIdProvider.overrideWith((ref) => ref.watch(_routerId)),
          writeQueueProvider.overrideWith((ref) => WriteQueue()),
          foregroundProvider.overrideWith(_Foreground.new),
          replyCacheProvider.overrideWithValue(
            ReplyCache(root: () async => dir),
          ),
          reviewerAs(false),
        ],
        child: MaterialApp(
          theme: keystoneDark(),
          home: SpeedScreen(
            pollEvery: const Duration(milliseconds: 100),
            limit: limit,
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    return ProviderScope.containerOf(t.element(find.byType(SpeedScreen)));
  }

  testWidgets('a router without the speed test says so', (t) async {
    session.installed = false;
    await open(t);
    expect(
      find.text("This router doesn't have a speed test installed."),
      findsOneWidget,
    );
    expect(find.text('Start test'), findsNothing);
  });

  testWidgets('a test that is already running is followed', (t) async {
    session.running = true;
    session.out = _start + _ping + _down;
    await open(t);
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('40.0'), findsWidgets);
    expect(find.text('Testing download'), findsOneWidget);
  });

  testWidgets('start, progress, done: one history entry with the router', (
    t,
  ) async {
    await open(t);
    expect(find.text('Start test'), findsOneWidget);
    await t.tap(find.text('Start test'));
    await t.pump();
    expect(
      session.scripts.any(
        (s) => s.contains('--accept-license') && s.contains('--format=jsonl'),
      ),
      isTrue,
    );
    session.out = _start + _ping + _down;
    await t.pump(const Duration(milliseconds: 150));
    expect(find.text('Testing download'), findsOneWidget);
    session.out = _start + _ping + _down + _result;
    await t.pump(const Duration(milliseconds: 150));
    await t.pump(const Duration(milliseconds: 150));
    expect(find.text('Test again'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final entries = prefs.getStringList('speed_history')!;
    expect(entries, hasLength(1));
    expect((jsonDecode(entries.single) as Map)['router'], 'r1');
    final reads = session.reads;
    await t.pump(const Duration(seconds: 1));
    expect(session.reads, reads);
  });

  testWidgets('a complete result needs neither stderr nor a trailing newline', (
    t,
  ) async {
    session.running = true;
    session.out = _result.trimRight();
    await open(t);
    await t.pump(const Duration(milliseconds: 150));
    expect(find.text('Test again'), findsOneWidget);
  });

  testWidgets('a test that never ends fails after the limit', (t) async {
    session.out = _start;
    await open(t, limit: const Duration(seconds: 1));
    await t.tap(find.text('Start test'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Cancel'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 200));
    expect(
      find.text('The router stopped answering during the test.'),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('Cancel stops the test on the router', (t) async {
    session.out = _start;
    await open(t);
    await t.tap(find.text('Start test'));
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('Cancel'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    expect(session.scripts.any((s) => s.contains('killall')), isTrue);
    expect(find.text('Start test'), findsOneWidget);
  });

  testWidgets('nothing is read while the app is in the background', (t) async {
    session.out = _start;
    final container = await open(t);
    await t.tap(find.text('Start test'));
    await t.pump(const Duration(milliseconds: 250));
    final fg = container.read(foregroundProvider.notifier) as _Foreground;
    fg.put(false);
    await t.pump(const Duration(milliseconds: 150));
    final frozen = session.reads;
    await t.pump(const Duration(seconds: 3));
    expect(session.reads, frozen);
    fg.put(true);
    await t.pump(const Duration(milliseconds: 50));
    expect(session.reads, greaterThan(frozen));
  });

  testWidgets('another router means checking again', (t) async {
    final container = await open(t);
    final first = session.scripts.where((s) => s.contains('echo yes')).length;
    expect(first, 1);
    session.installed = false;
    container.read(_routerId.notifier).state = 'r2';
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(session.scripts.where((s) => s.contains('echo yes')).length, 2);
    expect(
      find.text("This router doesn't have a speed test installed."),
      findsOneWidget,
    );
  });
}
