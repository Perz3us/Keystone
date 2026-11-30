import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/home/home_tab.dart';

import '../../core/t07_support.dart';
import '../../support/reviewer.dart';
import 'package:keystone/core/reboot.dart';
import 'package:keystone/core/routers/router_store.dart';

class _App extends RebootNotifier {
  bool rebooting = false;
  bool reviewer = false;

  @override
  bool build() => rebooting;

  void notifyListeners() => state = rebooting;
}

class _FailedSession extends SessionNotifier {
  _FailedSession([CoreError? error]) : error = error ?? CoreError.unreachable();

  final CoreError error;
  int signIns = 0;

  @override
  FutureOr<SessionState> build() => SessionFailed(error);

  @override
  Future<void> signIn({String? routerId}) async => signIns++;
}

class _Source extends FakeSource {
  Map<String, Object?> data = fixtureData('home');
  int devicesCalls = 0;
  final DateTime base = DateTime.now();
  Duration extra = Duration.zero;
  final Map<String, Completer<void>> gates = {};

  @override
  Future<Reply<Home>> home({String? rev}) async {
    homeCalls++;
    final wait = gate;
    if (wait != null) await wait.future;
    final failure = failWith;
    if (failure != null) throw failure;
    return Reply<Home>(
      data: Home.fromJson(data),
      same: false,
      rev: 'rev$homeCalls',
      up: 100.0 + homeCalls * 3,
      errors: const {},
      origin: Origin.agent,
      at: base.add(Duration(seconds: homeCalls)).add(extra),
    );
  }

  @override
  Future<Reply<DevicesData>> devices({
    bool offline = false,
    String? rev,
  }) async {
    devicesCalls++;
    return Reply<DevicesData>(
      data: DevicesData.fromJson(fixtureData('devices')),
      same: false,
      rev: 'd$devicesCalls',
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: DateTime.now(),
    );
  }
}

Map<String, Object?> downHome() => {
  ...fixtureData('home'),
  'internet': {'up': false, 'uptime': 5},
  'modem': {'connected': false, 'signal_pct': 60.0},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late ReplyCache cache;
  late _Source source;
  late Timers timers;
  late _App app;
  late StateProvider<String?> routerId;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('hometab');
    cache = ReplyCache(root: () async => dir);
    source = _Source();
    timers = Timers();
    app = _App();
    routerId = StateProvider<String?>((_) => 'r1');
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<ProviderContainer> show(
    WidgetTester t, {
    GlobalKey<NavigatorState>? navigator,
    List<Override> extra = const [],
  }) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          reviewerAs(app.reviewer),
          sourceProvider.overrideWithValue(source),
          activeRouterIdProvider.overrideWith((ref) => ref.watch(routerId)),
          replyCacheProvider.overrideWithValue(cache),
          pollTimerProvider.overrideWithValue(timers.make),
          rebootProvider.overrideWith(() => app),
          shownRouterProvider.overrideWithValue(
            const RouterTarget(
              id: 'r1',
              host: '192.168.1.1',
              username: 'root',
              password: '',
              https: false,
            ),
          ),
          ...extra,
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [coreRouteObserver],
          theme: keystoneLight(),
          home: const Scaffold(body: HomeTab()),
        ),
      ),
    );
    await settleReal(t);
    return ProviderScope.containerOf(t.element(find.byType(HomeTab)));
  }

  Finder text(String s) => find.textContaining(s);

  testWidgets('the cached reply paints first, then the live one replaces it', (
    t,
  ) async {
    await t.runAsync(
      () => cache.put(
        'r1',
        'home',
        CachedReply(
          raw: fixtureData('home'),
          rev: 'c',
          at: DateTime.now().subtract(const Duration(minutes: 5)),
          origin: Origin.agent,
        ),
      ),
    );
    source.gate = Completer<void>();
    source.data = downHome();
    await show(t);
    expect(text('Checking your network'), findsNothing);
    expect(find.text("Everything's working."), findsOneWidget);
    expect(text('Updated 5 minutes ago.'), findsOneWidget);
    source.gate!.complete();
    await settleReal(t);
    expect(find.text('The internet is down.'), findsOneWidget);
    expect(text('Updated'), findsNothing);
  });

  testWidgets('no cache shows checking, then the data', (t) async {
    source.gate = Completer<void>();
    await show(t);
    expect(find.text('Checking your network…'), findsOneWidget);
    expect(text('Talking to the router at 192.168.1.1.'), findsOneWidget);
    source.gate!.complete();
    await settleReal(t);
    expect(find.text("Everything's working."), findsOneWidget);
  });

  testWidgets('a first failure shows unreachable and Try again retries', (
    t,
  ) async {
    source.failWith = CoreError.unreachable();
    await show(t);
    expect(find.text("Can't reach your router."), findsOneWidget);
    final before = source.homeCalls;
    source.failWith = null;
    await t.tap(find.text('Try again'));
    await settleReal(t);
    expect(source.homeCalls, greaterThan(before));
    expect(find.text("Everything's working."), findsOneWidget);
  });

  testWidgets('a failure after data keeps the data and says its age', (
    t,
  ) async {
    await show(t);
    expect(find.text("Everything's working."), findsOneWidget);
    source.failWith = CoreError.timeout();
    fireAll(timers);
    await settleReal(t);
    expect(find.text("Everything's working."), findsOneWidget);
    expect(find.text("Can't reach your router."), findsNothing);
    expect(text('Updated'), findsOneWidget);
  });

  testWidgets('a pushed route stops polling and popping fetches at once', (
    t,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await show(t, navigator: nav);
    expect(source.homeCalls, 1);
    expect(source.devicesCalls, 1);
    nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('over')),
    );
    await t.pumpAndSettle();
    await settleReal(t);
    expect(timers.live, isNull);
    final homes = source.homeCalls;
    final devices = source.devicesCalls;
    await t.pump(const Duration(minutes: 1));
    expect(source.homeCalls, homes);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await settleReal(t);
    expect(source.homeCalls, homes + 1);
    expect(source.devicesCalls, devices + 1);
    expect(timers.live, isNotNull);
  });

  testWidgets('another tab stops polling, back on tab 0 resumes', (t) async {
    final c = await show(t);
    final calls = source.homeCalls;
    c.read(activeTabProvider.notifier).set(2);
    await settleReal(t);
    expect(timers.live, isNull);
    c.read(activeTabProvider.notifier).set(0);
    await settleReal(t);
    expect(source.homeCalls, calls + 1);
    expect(timers.live, isNotNull);
  });

  testWidgets('a rebooting router stops polling', (t) async {
    await show(t);
    expect(timers.live, isNotNull);
    app.rebooting = true;
    app.notifyListeners();
    await settleReal(t);
    expect(timers.live, isNull);
    app.rebooting = false;
    app.notifyListeners();
    await settleReal(t);
    expect(timers.live, isNotNull);
  });

  testWidgets('switching router never shows the old router data', (t) async {
    final c = await show(t);
    expect(find.text("Everything's working."), findsOneWidget);
    source.gate = Completer<void>();
    source.data = downHome();
    c.read(routerId.notifier).state = 'r2';
    await settleReal(t);
    expect(find.text("Everything's working."), findsNothing);
    expect(find.text('Checking your network…'), findsOneWidget);
    source.gate!.complete();
    await settleReal(t);
    expect(find.text('The internet is down.'), findsOneWidget);
  });

  testWidgets('Try again signs in again after a soft session failure', (
    t,
  ) async {
    final session = _FailedSession();
    source.failWith = CoreError.unreachable();
    await show(t, extra: [sessionProvider.overrideWith(() => session)]);
    final before = session.signIns;
    await t.tap(find.text('Try again'));
    await settleReal(t);
    expect(session.signIns, before + 1);
  });

  testWidgets('a soft session failure is retried on show and every 30 s', (
    t,
  ) async {
    final session = _FailedSession();
    source.failWith = CoreError.unreachable();
    await show(t, extra: [sessionProvider.overrideWith(() => session)]);
    expect(session.signIns, 1);
    await t.pump(const Duration(seconds: 31));
    await settleReal(t);
    expect(session.signIns, 2);
  });

  testWidgets('a fatal session failure is never retried', (t) async {
    final session = _FailedSession(CoreError.wrongPassword());
    source.failWith = CoreError.unreachable();
    await show(t, extra: [sessionProvider.overrideWith(() => session)]);
    await t.pump(const Duration(seconds: 61));
    await settleReal(t);
    expect(session.signIns, 0);
  });

  group('widget keys', () {
    Future<Map<String, String>> written() async {
      final p = await SharedPreferences.getInstance();
      return {
        for (final k in p.getKeys())
          if (k.startsWith('widget.')) k: p.getString(k)!,
      };
    }

    testWidgets('written after a live reply', (t) async {
      await show(t);
      final keys = await written();
      expect(keys['widget.online'], '1');
      expect(keys['widget.bars'], '4');
      expect(keys['widget.signal'], 'n78 + n41 · −68 dBm · SINR 18');
      expect(keys['widget.pct'], '14');
      expect(keys['widget.at'], isNotEmpty);
    });

    testWidgets('not written for a cached reply', (t) async {
      await t.runAsync(
        () => cache.put(
          'r1',
          'home',
          CachedReply(
            raw: fixtureData('home'),
            rev: 'c',
            at: DateTime.now(),
            origin: Origin.agent,
          ),
        ),
      );
      source.gate = Completer<void>();
      await show(t);
      expect(find.text("Everything's working."), findsOneWidget);
      expect(await written(), isEmpty);
    });

    testWidgets('not written in reviewer mode', (t) async {
      app.reviewer = true;
      await show(t);
      expect(find.text("Everything's working."), findsOneWidget);
      expect(await written(), isEmpty);
    });

    testWidgets('written again after a minute when nothing changed', (t) async {
      await show(t);
      final first = (await written())['widget.at'];
      source.extra = const Duration(minutes: 2);
      fireAll(timers);
      await settleReal(t);
      expect((await written())['widget.at'], isNot(first));
    });

    testWidgets('not written while the poll is failing', (t) async {
      await show(t);
      final first = (await written())['widget.at'];
      source.failWith = CoreError.timeout();
      source.extra = const Duration(minutes: 2);
      fireAll(timers);
      await settleReal(t);
      expect((await written())['widget.at'], first);
    });

    testWidgets('not again within a minute, again when a value changes', (
      t,
    ) async {
      await show(t);
      final first = (await written())['widget.at'];
      fireAll(timers);
      await settleReal(t);
      expect((await written())['widget.at'], first);
      source.data = downHome();
      fireAll(timers);
      await settleReal(t);
      final changed = await written();
      expect(changed['widget.online'], '0');
      expect(changed['widget.at'], isNot(first));
    });
  });
}

Future<void> settleReal(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
}

void fireAll(Timers timers) {
  for (final timer in timers.all.where((t) => t.active).toList()) {
    timer.active = false;
    timer.run();
  }
}
