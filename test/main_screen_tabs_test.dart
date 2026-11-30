import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/screens/wifi/wifi_tab.dart';
import 'package:keystone/screens/devices/devices_view.dart';
import 'package:keystone/screens/home/home_view.dart';
import 'package:keystone/screens/main_screen.dart';
import 'package:keystone/utils/app_update.dart';
import 'support/reviewer.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void semanticsTest(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      final handle = t.ensureSemantics();
      await body(t);
      handle.dispose();
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});

  Future<void> pump(
    WidgetTester t, {
    int tab = 0,
    Size size = const Size(390, 844),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [reviewerAs(true)],
        child: MaterialApp(home: MainScreen(initialTab: tab)),
      ),
    );
    await t.pump(const Duration(seconds: 2));
  }

  Finder dock(String label) => find.bySemanticsLabel(RegExp('^$label, tab'));

  semanticsTest('four tabs: Home, Devices, Wi-Fi, More', (t) async {
    await pump(t);
    expect(dock('Home'), findsOneWidget);
    expect(dock('Devices'), findsOneWidget);
    expect(dock('Wi-Fi'), findsOneWidget);
    expect(dock('More'), findsOneWidget);
    expect(dock('Network'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('tab 4 of 4')), findsOneWidget);
  });

  semanticsTest('Home is the new Home', (t) async {
    await pump(t);
    expect(find.byType(HomeView), findsOneWidget);
  });

  semanticsTest('Network lives in More', (t) async {
    await pump(t, tab: 4);
    await t.scrollUntilVisible(
      find.text('Network'),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('Network'), findsOneWidget);
  });

  semanticsTest('swipe left and right moves between tabs', (t) async {
    await pump(t);
    await t.fling(find.byType(HomeView), const Offset(-300, 0), 1500);
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(DevicesView), findsOneWidget);
    expect(find.byType(HomeView), findsNothing);
    await t.fling(find.byType(DevicesView), const Offset(300, 0), 1500);
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(HomeView), findsOneWidget);
  });

  group('active tab', () {
    ProviderContainer scope(WidgetTester t) =>
        ProviderScope.containerOf(t.element(find.byType(MainScreen)));

    int active(WidgetTester t) => scope(t).read(activeTabProvider);

    semanticsTest('follows taps, outside requests and back', (t) async {
      await pump(t);
      expect(active(t), 0);
      await t.tap(dock('Devices'));
      await t.pump(const Duration(seconds: 1));
      expect(active(t), 2);
      scope(t).read(activeTabProvider.notifier).set(3);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(active(t), 3);
      await t.binding.handlePopRoute();
      await t.pump(const Duration(seconds: 1));
      expect(active(t), 2);
      await t.binding.handlePopRoute();
      await t.pump(const Duration(seconds: 1));
      expect(active(t), 0);
    });

    semanticsTest('follows swipes', (t) async {
      await pump(t);
      await t.fling(find.byType(HomeView), const Offset(-300, 0), 1500);
      await t.pump(const Duration(seconds: 1));
      expect(active(t), 2);
      await t.fling(find.byType(DevicesView), const Offset(300, 0), 1500);
      await t.pump(const Duration(seconds: 1));
      expect(active(t), 0);
    });

    semanticsTest('starts on the initial tab', (t) async {
      await pump(t, tab: 3);
      expect(active(t), 3);
    });
  });

  semanticsTest('a new initialTab moves the tab and the active tab', (t) async {
    ProviderContainer scope() =>
        ProviderScope.containerOf(t.element(find.byType(MainScreen)));
    await pump(t);
    expect(scope().read(activeTabProvider), 0);
    await t.pumpWidget(
      ProviderScope(
        overrides: [reviewerAs(true)],
        child: const MaterialApp(home: MainScreen(initialTab: 3)),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(scope().read(activeTabProvider), 3);
    expect(find.byType(WifiTab), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pump(const Duration(seconds: 1));
    expect(scope().read(activeTabProvider), 0);
  });

  group('device count badge', () {
    late Directory dir;
    final id = StateProvider<String?>((ref) => 'r1');

    setUp(() => dir = Directory.systemTemp.createTempSync('badge'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<ReplyCache> seed(Map<String, int> online) async {
      final cache = ReplyCache(root: () async => dir);
      for (final entry in online.entries) {
        await cache.put(
          entry.key,
          ReplyCache.key('home'),
          CachedReply(
            text: jsonEncode({
              'devices': {'online': entry.value, 'known': entry.value},
            }),
            rev: 'x',
            at: DateTime.now(),
            origin: Origin.agent,
          ),
        );
      }
      return cache;
    }

    Future<ProviderContainer> wide(WidgetTester t, ReplyCache cache) async {
      t.view.physicalSize = const Size(1200, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(() async {});
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            reviewerAs(true),
            replyCacheProvider.overrideWithValue(cache),
            activeRouterIdProvider.overrideWith((ref) => ref.watch(id)),
          ],
          child: const MaterialApp(home: MainScreen(initialTab: 3)),
        ),
      );
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await t.pump(const Duration(seconds: 1));
      return ProviderScope.containerOf(t.element(find.byType(MainScreen)));
    }

    Finder badge(String text) => find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text(text),
    );

    semanticsTest('shows the online count, and 99+ above 99', (t) async {
      final cache = await t.runAsync(() => seed({'r1': 7, 'r2': 120}));
      final container = await wide(t, cache!);
      expect(badge('7'), findsOneWidget);
      container.read(id.notifier).state = 'r2';
      await t.pump();
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await t.pump(const Duration(seconds: 1));
      expect(badge('99+'), findsOneWidget);
      expect(badge('7'), findsNothing);
    });

    semanticsTest('never shows the previous router after a switch', (t) async {
      final cache = await t.runAsync(() => seed({'r1': 7}));
      final container = await wide(t, cache!);
      expect(badge('7'), findsOneWidget);
      container.read(id.notifier).state = 'r3';
      await t.pump();
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await t.pump(const Duration(seconds: 1));
      expect(badge('7'), findsNothing);
    });
  });

  group('with an update waiting', () {
    setUp(
      () => AppUpdateChecker.instance.available.value = const AppUpdate(
        version: '9.9.9',
        url: '',
      ),
    );
    tearDown(() => AppUpdateChecker.instance.available.value = null);

    semanticsTest('the More icon stays in the middle of its pill', (t) async {
      await pump(t, tab: 4);
      final icon = find.byIcon(LucideIcons.layoutGrid);
      final pill = find.ancestor(
        of: icon,
        matching: find.byType(AnimatedContainer),
      );
      expect(find.byType(Badge), findsWidgets);
      expect(t.getCenter(icon).dx, closeTo(t.getCenter(pill.first).dx, 0.5));
      expect(t.getCenter(icon).dy, closeTo(t.getCenter(pill.first).dy, 0.5));
    });

    semanticsTest('a wide screen shows the dot on More too', (t) async {
      await pump(t, size: const Size(1200, 800));
      final more = find.ancestor(
        of: find.byIcon(LucideIcons.layoutGrid),
        matching: find.byType(Badge),
      );
      expect(more, findsOneWidget);
      expect(t.widget<Badge>(more).isLabelVisible, isTrue);
    });
  });
}
