import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/router/router_screen.dart';
import 'package:keystone/widgets/keystone/speed_chart.dart';

import 'core/t07_support.dart';
import 'support/reviewer.dart';
import 'package:keystone/core/reboot.dart';

class _App extends RebootNotifier {
  int reboots = 0;

  @override
  Future<bool> reboot() async {
    reboots++;
    return true;
  }
}

class _Source extends FakeSource {
  int routerCalls = 0;
  int wifiCalls = 0;
  bool sameReply = false;
  Map<String, SectionError> errors = const {};
  Map<String, Object?> data = fixtureData('router');

  @override
  Future<Reply<RouterStatus>> router({String? rev}) async {
    routerCalls++;
    final wait = gate;
    if (wait != null) await wait.future;
    final failure = failWith;
    if (failure != null) throw failure;
    return Reply<RouterStatus>(
      data: sameReply ? null : RouterStatus.fromJson(data),
      same: sameReply,
      rev: 'r$routerCalls',
      up: 1,
      errors: errors,
      origin: Origin.agent,
      at: DateTime.now(),
    );
  }

  @override
  Future<Reply<WifiData>> wifi({String? rev}) async {
    wifiCalls++;
    return Reply<WifiData>(
      data: WifiData.fromJson(fixtureData('wifi')),
      same: false,
      rev: 'w',
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: DateTime.now(),
    );
  }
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
    dir = Directory.systemTemp.createTempSync('routerscreen');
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
  }) async {
    t.view.physicalSize = const Size(390, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          reviewerAs(false),
          sourceProvider.overrideWithValue(source),
          activeRouterIdProvider.overrideWith((ref) => ref.watch(routerId)),
          replyCacheProvider.overrideWithValue(cache),
          pollTimerProvider.overrideWithValue(timers.make),
          rebootProvider.overrideWith(() => app),
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [coreRouteObserver],
          theme: keystoneLight(),
          home: const RouterScreen(),
        ),
      ),
    );
    await settleReal(t);
    return ProviderScope.containerOf(t.element(find.byType(RouterScreen)));
  }

  Finder text(String s) => find.textContaining(s);

  int chartPoints(WidgetTester t) {
    final chart = t.widgetList<SpeedChart>(find.byType(SpeedChart));
    return chart.isEmpty ? 0 : chart.first.down.length;
  }

  testWidgets('a cached reply shows its age until a live one arrives', (
    t,
  ) async {
    await t.runAsync(
      () => cache.put(
        'r1',
        'router',
        CachedReply(
          raw: fixtureData('router'),
          rev: 'c',
          at: DateTime.now().subtract(const Duration(minutes: 5)),
          origin: Origin.agent,
        ),
      ),
    );
    source.gate = Completer<void>();
    await show(t);
    expect(text('Last seen 5 minutes ago'), findsOneWidget);
    expect(text('% busy'), findsOneWidget);
    source.gate!.complete();
    await settleReal(t);
    expect(text('Last seen'), findsNothing);
    expect(text('% busy'), findsOneWidget);
  });

  testWidgets('no data yet shows the header and lights, no health', (t) async {
    source.gate = Completer<void>();
    await show(t);
    expect(find.text('What the lights say'), findsOneWidget);
    expect(find.text('Health'), findsNothing);
    expect(find.text('Storage'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('an error keeps the data and says so', (t) async {
    await show(t);
    expect(text('% busy'), findsOneWidget);
    source.failWith = CoreError.timeout();
    fireAll(timers);
    await settleReal(t);
    expect(text('% busy'), findsOneWidget);
    expect(
      find.text("Couldn't update. Pull down to try again."),
      findsOneWidget,
    );
  });

  testWidgets('an error with nothing to show keeps the bare screen', (t) async {
    source.failWith = CoreError.unreachable();
    await show(t);
    expect(find.text('Health'), findsNothing);
    expect(
      find.text("Couldn't update. Pull down to try again."),
      findsOneWidget,
    );
  });

  testWidgets('a storage section error drops the drives only', (t) async {
    source.errors = {'storage': SectionError.missing};
    await show(t);
    expect(find.text('Health'), findsOneWidget);
    expect(find.text('On the router'), findsOneWidget);
    expect(find.text('Drive'), findsNothing);
  });

  testWidgets('wifi is fetched on show and again after a pop', (t) async {
    final nav = GlobalKey<NavigatorState>();
    await show(t, navigator: nav);
    expect(source.wifiCalls, 1);
    nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('over')),
    );
    await t.pumpAndSettle();
    await settleReal(t);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await settleReal(t);
    expect(source.wifiCalls, 2);
  });

  testWidgets('a pushed route stops fetching, popping fetches at once', (
    t,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await show(t, navigator: nav);
    expect(source.routerCalls, 1);
    nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('over')),
    );
    await t.pumpAndSettle();
    await settleReal(t);
    expect(timers.live, isNull);
    final calls = source.routerCalls;
    await t.pump(const Duration(minutes: 1));
    expect(source.routerCalls, calls);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await settleReal(t);
    expect(source.routerCalls, calls + 1);
  });

  testWidgets('the chart grows by one per live reply, not per rebuild', (
    t,
  ) async {
    await show(t);
    expect(chartPoints(t), 0);
    fireAll(timers);
    await settleReal(t);
    expect(chartPoints(t), 2);
    t.element(find.byType(RouterScreen)).markNeedsBuild();
    await settleReal(t);
    expect(chartPoints(t), 2);
    source.sameReply = true;
    fireAll(timers);
    await settleReal(t);
    expect(chartPoints(t), 2);
    source.sameReply = false;
    fireAll(timers);
    await settleReal(t);
    expect(chartPoints(t), 3);
  });

  testWidgets('switching router clears the samples', (t) async {
    final c = await show(t);
    fireAll(timers);
    await settleReal(t);
    expect(chartPoints(t), 2);
    c.read(routerId.notifier).state = 'r2';
    await settleReal(t);
    expect(chartPoints(t), 0);
  });

  testWidgets('switching router while shown fetches its wifi', (t) async {
    final c = await show(t);
    final before = source.wifiCalls;
    c.read(routerId.notifier).state = 'r2';
    await settleReal(t);
    expect(source.wifiCalls, before + 1);
  });

  testWidgets('restart asks first and cancel does nothing', (t) async {
    await show(t);
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await t.tap(find.text('Restart router'));
    await t.pumpAndSettle();
    expect(find.text('Cancel'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(app.reboots, 0);
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await t.tap(find.text('Restart router'));
    await t.pumpAndSettle();
    await t.tap(find.text('Restart'));
    await t.pumpAndSettle();
    expect(app.reboots, 1);
  });
}
