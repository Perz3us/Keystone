// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/diagnostics/dns_speed.dart';
import 'package:keystone/modules/diagnostics/screens/diagnostics_screen.dart';

import '../system_backup_upgrade/harness.dart' show FakeSession;
import '../system_backup_upgrade/support.dart' show FakeUbus;
import 'fakes.dart';
import '../../support/reviewer.dart';

class SlowModule extends FakeSource {
  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) => Completer<Reply<ModuleData>>().future;
}

class Screen {
  Screen({
    RouterSource? source,
    this.ubus,
    this.reviewer = false,
    WriteQueue? queue,
    UdpProbe? probe,
  }) : source = source ?? FakeSource(),
       queue = queue ?? WriteQueue(),
       probe = probe ?? ((a, b, c, d) async => null);

  final RouterSource source;
  final FakeUbus? ubus;
  final bool reviewer;
  final WriteQueue queue;
  final UdpProbe probe;
  final copied = <String>[];

  Future<void> pump(WidgetTester t, Widget screen) async {
    t.view.physicalSize = const Size(420, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    final bus = ubus;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          reviewerAs(reviewer),
          sourceProvider.overrideWithValue(source),
          activeSessionProvider.overrideWithValue(
            bus == null ? null : FakeSession(bus),
          ),
          activeRouterIdProvider.overrideWithValue('r1'),
          writeQueueProvider.overrideWithValue(queue),
          udpProbeProvider.overrideWithValue(probe),
        ],
        child: MaterialApp(theme: keystoneLight(), home: screen),
      ),
    );
    await settle(t);
  }
}

DemoSource demo() => DemoSource(load: (p) => File(p).readAsString());

Future<void> settle(WidgetTester t, [int rounds = 5]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> openSheet(WidgetTester t, String row) async {
  await t.tap(find.text(row).first);
  await settle(t);
}

Future<void> runSheet(WidgetTester t, String action) async {
  await t.tap(find.widgetWithText(FilledButton, action));
  await settle(t);
}

void main() {
  testWidgets('the tool rows', (t) async {
    await Screen().pump(t, const DiagnosticsScreen());
    for (final title in [
      'Why is it slow?',
      'Ping',
      'Trace the route',
      'Look up a name',
      'Fastest DNS',
      'Routes and connections',
      'Clear the name cache',
      'Copy a report',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(find.text('Check everything'), findsOneWidget);
  });

  testWidgets('the check in demo mode ends healthy', (t) async {
    await Screen(
      source: demo(),
      reviewer: true,
    ).pump(t, const DiagnosticsScreen());
    await t.tap(find.text('Check everything'));
    await settle(t, 40);
    expect(find.text("Everything's working."), findsOneWidget);
    expect(find.text('What was checked'), findsOneWidget);
    expect(find.text('Check again'), findsOneWidget);
  });

  testWidgets('not connected: the check shows why', (t) async {
    await Screen().pump(t, const DiagnosticsScreen());
    await t.tap(find.text('Check everything'));
    await settle(t);
    expect(
      find.text('Router connection is unavailable or not authenticated.'),
      findsOneWidget,
    );
  });

  testWidgets('ping sheet: Working… then the line', (t) async {
    final gate = Completer<void>();
    final source = FakeSource(gate: gate);
    await Screen(
      source: source,
      ubus: FakeUbus(),
    ).pump(t, const DiagnosticsScreen());
    await openSheet(t, 'Ping');
    await t.tap(find.widgetWithText(FilledButton, 'Ping'));
    await t.pump();
    expect(find.text('Working…'), findsOneWidget);
    gate.complete();
    await settle(t);
    expect(
      find.text('5 of 5 answered · 12 ms on average, slowest 13 ms'),
      findsOneWidget,
    );
    expect(source.diags.single, ('ping', '1.1.1.1', 5));
  });

  testWidgets('ping sheet: no answer with the error', (t) async {
    final source = FakeSource(diag: (t, h, n) => ('ping: bad address', 1));
    await Screen(
      source: source,
      ubus: FakeUbus(),
    ).pump(t, const DiagnosticsScreen());
    await openSheet(t, 'Ping');
    await runSheet(t, 'Ping');
    expect(
      find.text("1.1.1.1 didn't answer: ping: bad address"),
      findsOneWidget,
    );
  });

  testWidgets('trace sheet', (t) async {
    await Screen(
      source: demo(),
      reviewer: true,
    ).pump(t, const DiagnosticsScreen());
    await openSheet(t, 'Trace the route');
    await runSheet(t, 'Trace');
    expect(find.text('192.168.1.1'), findsOneWidget);
    expect(find.text('router.lan'), findsOneWidget);
    expect(find.text('1 ms'), findsOneWidget);
    expect(find.text('No answer'), findsOneWidget);
    expect(find.text('12 ms'), findsOneWidget);
  });

  testWidgets('trace sheet: nothing traced', (t) async {
    final source = FakeSource(
      diag: (t, h, n) => ('traceroute: unknown host', 1),
    );
    await Screen(
      source: source,
      ubus: FakeUbus(),
    ).pump(t, const DiagnosticsScreen());
    await openSheet(t, 'Trace the route');
    await runSheet(t, 'Trace');
    expect(
      find.text("Couldn't trace it: traceroute: unknown host"),
      findsOneWidget,
    );
  });

  testWidgets('lookup sheet', (t) async {
    await Screen(
      source: demo(),
      reviewer: true,
    ).pump(t, const DiagnosticsScreen());
    await openSheet(t, 'Look up a name');
    await runSheet(t, 'Look up');
    expect(find.text('192.168.50.10'), findsOneWidget);
    expect(find.text('fd00::50'), findsOneWidget);
    expect(find.text('Answered by 127.0.0.1'), findsOneWidget);
  });

  testWidgets('lookup sheet: no records', (t) async {
    final source = FakeSource(diag: (t, h, n) => ('', 1));
    await Screen(
      source: source,
      ubus: FakeUbus(),
    ).pump(t, const DiagnosticsScreen());
    await openSheet(t, 'Look up a name');
    await runSheet(t, 'Look up');
    expect(
      find.text("1.1.1.1 doesn't point anywhere: No DNS records found"),
      findsOneWidget,
    );
  });

  group('clear the name cache', () {
    Future<void> confirm(WidgetTester t, String button) async {
      await t.tap(find.text('Clear the name cache'));
      await settle(t);
      expect(find.text('Clear the name cache?'), findsOneWidget);
      await t.tap(find.text(button));
      await settle(t);
    }

    testWidgets('cancel sends nothing, Clear says Cleared.', (t) async {
      final ubus = FakeUbus((n, p) => <String, Object?>{});
      await Screen(ubus: ubus).pump(t, const DiagnosticsScreen());
      await confirm(t, 'Cancel');
      expect(ubus.log, isEmpty);
      await confirm(t, 'Clear');
      expect(find.text('Cleared.'), findsOneWidget);
      expect(ubus.names.first, 'rc.list');
    });

    testWidgets('not connected', (t) async {
      await Screen().pump(t, const DiagnosticsScreen());
      await confirm(t, 'Clear');
      expect(find.text("That didn't work."), findsOneWidget);
    });

    testWidgets('a failed job', (t) async {
      await Screen(
        ubus: FakeUbus(),
        queue: WriteQueue()..close(),
      ).pump(t, const DiagnosticsScreen());
      await confirm(t, 'Clear');
      expect(
        find.text(
          "That didn't work: Couldn't clear the name cache: Signed out of the "
          'router. Sign in again.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('copy a report', (t) async {
    await Screen().pump(t, const DiagnosticsScreen());
    await t.tap(find.text('Copy a report'));
    await settle(t);
    expect(find.text("Couldn't make a report."), findsOneWidget);
  });

  testWidgets('copy a report in demo mode', (t) async {
    final screen = Screen(source: demo(), reviewer: true);
    await screen.pump(t, const DiagnosticsScreen());
    await t.tap(find.text('Copy a report'));
    await settle(t, 40);
    expect(find.text('Report copied.'), findsOneWidget);
    expect(screen.copied.single, startsWith('# Router report'));
  });

  group('routes and connections', () {
    testWidgets('spinner while loading', (t) async {
      await Screen(
        source: SlowModule(),
        ubus: FakeUbus(),
      ).pump(t, const NetworkTablesScreen());
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('sections from the demo', (t) async {
      await Screen(
        source: demo(),
        reviewer: true,
      ).pump(t, const NetworkTablesScreen());
      expect(find.text('Connections'), findsOneWidget);
      expect(
        find.text('812 of 16384 the router can keep track of'),
        findsOneWidget,
      );
      expect(find.text('Routes'), findsOneWidget);
      expect(find.text('Internet'), findsOneWidget);
      expect(find.text('through 192.168.0.1 on wan'), findsOneWidget);
      expect(find.text('192.168.1.0/24'), findsOneWidget);
      expect(find.text('Seen nearby'), findsOneWidget);
      expect(find.text('02:00:00:00:00:20 · br-lan'), findsOneWidget);
      expect(find.text('reachable'), findsNWidgets(2));
    });

    testWidgets('count only when the limit is unknown', (t) async {
      await Screen(
        source: FakeSource(
          diagnostics: diagnosticsStatus(conntrack: {'count': 40}),
        ),
        ubus: FakeUbus(),
      ).pump(t, const NetworkTablesScreen());
      expect(find.text('40 connections right now'), findsOneWidget);
    });

    testWidgets('the empty note', (t) async {
      await Screen().pump(t, const NetworkTablesScreen());
      expect(find.text("The router didn't share its tables."), findsOneWidget);
    });
  });

  group('fastest DNS', () {
    testWidgets('before a run: the eight providers, chips and button', (
      t,
    ) async {
      await Screen().pump(t, const DnsSpeedScreen());
      expect(find.text('From this phone'), findsOneWidget);
      expect(find.text('From the router'), findsOneWidget);
      expect(find.text('Test again'), findsOneWidget);
      expect(find.text('Results'), findsOneWidget);
      for (final (name, server) in dnsProviders) {
        expect(find.text(name), findsOneWidget);
        expect(find.text(server), findsOneWidget);
      }
      expect(find.text('Your router · Current Router DNS'), findsNothing);
    });

    testWidgets('a run: Testing…, Stop, then times and No answer', (t) async {
      final gate = Completer<void>();
      await Screen(
        reviewer: true,
        source: demo(),
        probe: (server, domain, limit, stop) async {
          await gate.future;
          return server.address == '8.8.8.8' ? null : 21.6;
        },
      ).pump(t, const DnsSpeedScreen());
      await t.tap(find.text('Test again'));
      await settle(t);
      expect(find.text('Stop'), findsOneWidget);
      expect(find.text('Testing…'), findsOneWidget);
      expect(find.text('Your router · Current Router DNS'), findsOneWidget);
      expect(find.text('192.168.1.1'), findsOneWidget);
      gate.complete();
      for (var i = 0; i < 6; i++) {
        await settle(t);
      }
      expect(find.text('Test again'), findsOneWidget);
      expect(find.text('22 ms'), findsNWidgets(8));
      expect(find.text('No answer'), findsOneWidget);
    });
  });
}
