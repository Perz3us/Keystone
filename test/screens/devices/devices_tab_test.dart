import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/screens/devices/devices_tab.dart';
import 'package:keystone/screens/devices/devices_view.dart';

import 'support.dart';

final _devices = [
  dev('aa:bb:cc:00:00:11', name: 'Pixel 8', signal: -50, down: 3.9e6),
  dev('aa:bb:cc:00:00:12', name: 'Living room TV', signal: -80, down: 1.2e6),
  dev('aa:bb:cc:00:00:13', name: 'MacBook', conn: 'wired'),
  dev('aa:bb:cc:00:00:14', name: 'Kid tablet', signal: -55, paused: true),
  dev('aa:bb:cc:00:00:15', name: 'Old camera', online: false),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Host h;

  setUp(() {
    h = newHost();
    h.source.listed = (_) => devicesOf(_devices);
  });

  tearDown(() {
    try {
      h.dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<ProviderContainer> openTab(WidgetTester t) async {
    final c = await showHost(t, h, const DevicesTab());
    c.read(activeTabProvider.notifier).set(2);
    await settleReal(t);
    return c;
  }

  Future<void> cached(WidgetTester t) => t.runAsync(
    () => h.cache.put(
      'r1',
      'devices',
      CachedReply(
        raw: devicesOf(_devices).raw,
        rev: 'c',
        at: DateTime.now().subtract(const Duration(minutes: 5)),
        origin: Origin.agent,
      ),
    ),
  );

  Finder text(String s) => find.text(s);

  testWidgets('the cached reply shows at once, with no spinner', (t) async {
    await cached(t);
    h.source.gate = Completer<void>();
    await openTab(t);
    expect(text('Pixel 8'), findsOneWidget);
    expect(text('Looking for devices…'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    h.source.gate!.complete();
    await settleReal(t);
  });

  testWidgets('no cache says it is looking, then shows the list', (t) async {
    h.source.gate = Completer<void>();
    await openTab(t);
    expect(text('Looking for devices…'), findsOneWidget);
    h.source.gate!.complete();
    await settleReal(t);
    expect(text('Looking for devices…'), findsNothing);
    expect(text('Pixel 8'), findsOneWidget);
  });

  testWidgets('no online devices says so', (t) async {
    h.source.listed = (_) => devicesOf([_devices.last]);
    await openTab(t);
    expect(text('No devices are connected.'), findsOneWidget);
    expect(text('0 online · 0 using data now'), findsOneWidget);
  });

  testWidgets('groups, their order and the count line', (t) async {
    await openTab(t);
    expect(find.textContaining('4 online · '), findsOneWidget);
    expect(text('Old camera'), findsNothing);
    double y(Finder f) => t.getTopLeft(f).dy;
    final weak = text('Weak signal · 1');
    expect(y(weak) < y(text('Living room TV')), isTrue);
    expect(
      y(text('Living room TV')) < y(find.textContaining('Using data')),
      isTrue,
    );
    expect(y(find.textContaining('Using data')) < y(text('Pixel 8')), isTrue);
    expect(y(text('Pixel 8')) < y(find.textContaining('Quiet · ')), isTrue);
    expect(y(find.textContaining('Quiet · ')) < y(text('MacBook')), isTrue);
    expect(y(text('MacBook')) < y(find.textContaining('Paused · ')), isTrue);
    expect(y(find.textContaining('Paused · ')) < y(text('Kid tablet')), isTrue);
    expect(text('Resume'), findsOneWidget);
  });

  testWidgets('chips count and filter', (t) async {
    await openTab(t);
    expect(text('All 4'), findsOneWidget);
    expect(text('Wi-Fi 3'), findsOneWidget);
    expect(text('Wired 1'), findsOneWidget);
    await t.tap(text('Wired 1'));
    await t.pump();
    expect(text('MacBook'), findsOneWidget);
    expect(text('Pixel 8'), findsNothing);
  });

  testWidgets('search narrows the list', (t) async {
    await openTab(t);
    await t.enterText(find.byType(TextField), 'mac');
    await t.pump();
    expect(text('MacBook'), findsOneWidget);
    expect(text('Pixel 8'), findsNothing);
  });

  testWidgets('a failed poll keeps the list and says how old it is', (t) async {
    await openTab(t);
    h.source.failDevices = CoreError.unreachable();
    fireAll(h.timers);
    await settleReal(t);
    expect(text('Pixel 8'), findsOneWidget);
    expect(
      find.textContaining("Couldn't reach the router. Showing the list from"),
      findsOneWidget,
    );
    h.source.failDevices = null;
    fireAll(h.timers);
    await settleReal(t);
    fireAll(h.timers);
    await settleReal(t);
    expect(find.textContaining('Showing the list from'), findsNothing);
  });

  testWidgets('an unreachable router with no data offers Try again', (t) async {
    h.source.failDevices = CoreError.unreachable();
    await openTab(t);
    expect(text("Couldn't reach the router."), findsOneWidget);
    expect(text('Pixel 8'), findsNothing);
    final before = h.source.listCalls;
    h.source.failDevices = null;
    await t.tap(text('Try again'));
    await settleReal(t);
    expect(h.source.listCalls, before + 1);
    expect(text('Pixel 8'), findsOneWidget);
  });

  testWidgets('polls only while the tab is the active page', (t) async {
    final c = await openTab(t);
    final calls = h.source.listCalls;
    expect(calls, 1);
    c.read(activeTabProvider.notifier).set(0);
    await settleReal(t);
    fireAll(h.timers);
    await settleReal(t);
    expect(h.source.listCalls, calls);
    c.read(activeTabProvider.notifier).set(2);
    await settleReal(t);
    expect(h.source.listCalls, calls + 1);
  });

  testWidgets('a rebooting router stops polling', (t) async {
    await openTab(t);
    final calls = h.source.listCalls;
    h.app.rebooting = true;
    h.app.changed();
    await settleReal(t);
    fireAll(h.timers);
    await settleReal(t);
    expect(h.source.listCalls, calls);
  });

  testWidgets('pushing a device screen stops the list polling', (t) async {
    await openTab(t);
    final calls = h.source.listCalls;
    await t.tap(text('Pixel 8'));
    await settleReal(t);
    fireAll(h.timers);
    await settleReal(t);
    expect(h.source.listCalls, calls);
    expect(h.source.deviceCalls, isNotEmpty);
    expect(h.source.deviceCalls.first, 'aa:bb:cc:00:00:11');
  });

  testWidgets('Resume goes through the write queue, then refreshes', (t) async {
    await openTab(t);
    final calls = h.source.listCalls;
    await t.ensureVisible(text('Resume'));
    await t.tap(text('Resume'));
    await settleReal(t);
    expect(h.app.pauseCalls, ['AA:BB:CC:00:00:14 false']);
    expect(h.queue.runs, 1);
    expect(h.source.listCalls, calls + 1);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a Resume the router refuses says nothing was changed', (
    t,
  ) async {
    h.app.pauseResult = false;
    await openTab(t);
    await t.ensureVisible(text('Resume'));
    await t.tap(text('Resume'));
    await settleReal(t);
    expect(
      text("The router didn't save that. Nothing was changed."),
      findsOneWidget,
    );
  });

  testWidgets('a running Resume shows a ring', (t) async {
    h.app.pauseGate = Completer<bool>();
    await openTab(t);
    await t.ensureVisible(text('Resume'));
    await t.tap(text('Resume'));
    await t.pump();
    expect(
      find.descendant(
        of: find.byType(FilledButton),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    h.app.pauseGate!.complete(true);
    await settleReal(t);
    expect(text('Resume'), findsOneWidget);
  });

  testWidgets('the paused flag from the reply shows without the app set', (
    t,
  ) async {
    await openTab(t);
    expect(find.textContaining('Paused · '), findsOneWidget);
    expect(h.app.paused, isEmpty);
  });

  testWidgets('the tab is the DevicesView and nothing asks for bandix', (
    t,
  ) async {
    await openTab(t);
    expect(find.byType(DevicesView), findsOneWidget);
    for (final f in Directory('lib/screens/devices').listSync()) {
      if (f is! File) continue;
      final code = f.readAsStringSync();
      expect(code.contains('bandixRatesProvider'), isFalse, reason: f.path);
      for (final old in [
        'fetchClientsForSelectedRouter',
        'fetchAggregatedClients',
        'refreshClientConnection',
        'models/client.dart',
        '.clients',
      ]) {
        expect(code.contains(old), isFalse, reason: '${f.path} $old');
      }
      expect(code.contains('fetchNlbwmonData'), isFalse, reason: f.path);
    }
  });
}
