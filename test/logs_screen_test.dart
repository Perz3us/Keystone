import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/router/logs_screen.dart';

import 'core/t07_support.dart';
import 'support/reviewer.dart';

class _Source extends FakeSource {
  final List<(String, int)> asked = [];

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    final kind = params['kind'] as String;
    asked.add((kind, params['lines'] as int));
    await gate?.future;
    final failure = failWith;
    if (failure != null) throw failure;
    return Reply<ModuleData>(
      data: ModuleData.fromJson({
        'id': 'logs',
        'status': {
          'lines': [
            {'ts': 100, 'level': 'info', 'source': kind, 'text': '$kind first'},
            {'ts': 200, 'level': 'err', 'source': kind, 'text': '$kind last'},
          ],
        },
      }),
      same: false,
      rev: null,
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: DateTime.now(),
    );
  }

  int count(String kind) => asked.where((a) => a.$1 == kind).length;
}

Future<void> settleReal(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late _Source source;
  late Timers timers;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('logsscreen');
    source = _Source();
    timers = Timers();
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> show(
    WidgetTester t, {
    GlobalKey<NavigatorState>? navigator,
  }) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          reviewerAs(false),
          sourceProvider.overrideWithValue(source),
          activeRouterIdProvider.overrideWithValue('r1'),
          replyCacheProvider.overrideWithValue(
            ReplyCache(root: () async => dir),
          ),
          pollTimerProvider.overrideWithValue(timers.make),
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [coreRouteObserver],
          theme: keystoneLight(),
          home: const LogsScreen(),
        ),
      ),
    );
    await settleReal(t);
  }

  testWidgets('opening fetches both kinds once and never polls', (t) async {
    await show(t);
    expect(source.asked, hasLength(2));
    expect(source.count('system'), 1);
    expect(source.count('kernel'), 1);
    expect(source.asked.every((a) => a.$2 == 200), isTrue);
    await t.pump(const Duration(seconds: 60));
    await settleReal(t);
    expect(source.asked, hasLength(2));
    expect(timers.live, isNull);
  });

  testWidgets('the newest line is on top', (t) async {
    await show(t);
    expect(
      t.getTopLeft(find.text('system last')).dy,
      lessThan(t.getTopLeft(find.text('system first')).dy),
    );
  });

  testWidgets('popping back or resuming never refetches', (t) async {
    final nav = GlobalKey<NavigatorState>();
    await show(t, navigator: nav);
    nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('over')),
    );
    await t.pumpAndSettle();
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await settleReal(t);
    final container = ProviderScope.containerOf(
      t.element(find.byType(LogsScreen)),
    );
    container.read(foregroundProvider.notifier).set(false);
    container.read(foregroundProvider.notifier).set(true);
    await settleReal(t);
    expect(source.asked, hasLength(2));
  });

  testWidgets('a bigger count refetches both kinds', (t) async {
    await show(t);
    await t.tap(find.byTooltip('How much to show'));
    await t.pumpAndSettle();
    await t.tap(find.text('Last 500 lines'), warnIfMissed: false);
    await settleReal(t);
    expect(source.asked.where((a) => a.$2 == 500).map((a) => a.$1).toSet(), {
      'system',
      'kernel',
    });
    expect(source.asked, hasLength(4));
  });

  testWidgets('a new count keeps the old lines until it loads', (t) async {
    await show(t);
    source.gate = Completer<void>();
    await t.tap(find.byTooltip('How much to show'));
    await t.pumpAndSettle();
    await t.tap(find.text('Last 500 lines'), warnIfMissed: false);
    await t.pump();
    expect(find.text('system last'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    source.gate!.complete();
    await settleReal(t);
    expect(find.text('system last'), findsOneWidget);
  });

  testWidgets('pull to refresh refetches the shown kind only', (t) async {
    await show(t);
    await t.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    await settleReal(t);
    expect(source.count('system'), 2);
    expect(source.count('kernel'), 1);
  });

  testWidgets('switching to the kernel log needs no new fetch', (t) async {
    await show(t);
    await t.tap(find.text('Kernel'));
    await settleReal(t);
    expect(find.text('kernel last'), findsOneWidget);
    expect(source.asked, hasLength(2));
  });

  group('error texts', () {
    final cases = <(String, CoreError, String)>[
      (
        'denied',
        CoreError.denied(),
        "This sign-in isn't allowed to read logs.",
      ),
      (
        'method missing',
        CoreError.methodMissing(),
        "The router doesn't have the tool that reads this log.",
      ),
      (
        'agent unsupported',
        CoreError.agent(AgentErrorCode.unsupported, 'no logread'),
        "The router doesn't have the tool that reads this log.",
      ),
      (
        'timeout',
        CoreError.timeout(),
        "The router didn't answer in time. Pull down to try again.",
      ),
      (
        'unreachable',
        CoreError.unreachable(),
        "Couldn't read the log: Can't reach the router.",
      ),
      (
        'agent internal',
        CoreError.agent(AgentErrorCode.internal, 'secret detail'),
        "Couldn't read the log",
      ),
    ];
    for (final (name, error, shown) in cases) {
      testWidgets(name, (t) async {
        source.failWith = error;
        await show(t);
        expect(find.text(shown), findsOneWidget);
      });
    }
  });

  testWidgets('copy puts the lines oldest first and says how many', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await show(t);
    await t.tap(find.byTooltip('Copy'));
    await t.pumpAndSettle();
    final lines = copied!.split('\n');
    expect(lines, hasLength(2));
    expect(lines.first, endsWith('system: system first'));
    expect(lines.last, endsWith('system: system last'));
    expect(find.text('Copied 2 lines.'), findsOneWidget);
  });
}
