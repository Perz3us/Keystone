import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/screens/devices/rate_cap.dart';
import 'package:keystone/screens/devices/devices_tab.dart';

import 'support.dart';

final _devices = [
  dev(
    'aa:bb:cc:00:00:11',
    name: 'Pixel 8',
    rx: 5000000,
    tx: 1000000,
    down: 100,
  ),
  dev('aa:bb:cc:00:00:12', name: 'Living room TV', rx: 90000000, tx: 10),
  dev('aa:bb:cc:00:00:13', name: 'MacBook', conn: 'wired'),
  dev('aa:bb:cc:00:00:15', name: 'Old camera', online: false),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Host h;

  setUp(() {
    h = newHost();
    h.source.listed = (_) => devicesOf(_devices);
    h.source.infoData = infoWith(const []);
    h.source.trafficFails = CoreError.agent(AgentErrorCode.unsupported, 'x');
  });

  tearDown(() {
    try {
      h.dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> open(WidgetTester t, {bool byData = false}) async {
    await showHost(t, h, AllDevicesScreen(byData: byData));
    await settleReal(t);
  }

  Finder text(String s) => find.text(s);
  double y(WidgetTester t, String s) => t.getTopLeft(text(s)).dy;

  testWidgets('offline devices are listed with their status', (t) async {
    await open(t);
    expect(text('Old camera'), findsOneWidget);
    expect(text('Offline'), findsWidgets);
    expect(text('Online'), findsWidgets);
    expect(text('All 4'), findsOneWidget);
    expect(text('Online 3'), findsOneWidget);
    expect(text('Offline 1'), findsOneWidget);
  });

  testWidgets('Limited and Blocked stay hidden without members', (t) async {
    await open(t);
    expect(find.textContaining('Limited '), findsNothing);
    expect(find.textContaining('Blocked '), findsNothing);
  });

  testWidgets('Limited and Blocked show once they have members', (t) async {
    h.source.listed = (_) => devicesOf([
      ..._devices.take(2),
      dev('aa:bb:cc:00:00:16', name: 'Banned phone', banned: true),
    ]);
    h.app.limits = [
      RateCap(
        mac: 'AA:BB:CC:00:00:11',
        ipAddress: '1.1.1.1',
        downAmount: 5,
        upAmount: 1,
        updatedAt: DateTime(2026),
      ),
    ];
    await open(t);
    expect(text('Limited 1'), findsOneWidget);
    expect(text('Blocked 1'), findsOneWidget);
    expect(text('Limited'), findsOneWidget);
    expect(text('Blocked'), findsWidgets);
  });

  testWidgets('Most data sorts by the traffic reply and names the period', (
    t,
  ) async {
    h.source.trafficFails = null;
    h.source.usage = trafficOf('2026-11-01', {
      'aa:bb:cc:00:00:11': 2000000000,
      'aa:bb:cc:00:00:12': 3000,
      'aa:bb:cc:00:00:13': 700000000,
    });
    await open(t);
    expect(h.source.trafficCalls, ['billing']);
    await t.tap(find.widgetWithText(ChoiceChip, 'Most data'));
    await t.pump();
    expect(y(t, 'Pixel 8') < y(t, 'MacBook'), isTrue);
    expect(y(t, 'MacBook') < y(t, 'Living room TV'), isTrue);
    expect(text('2.0 GB'), findsOneWidget);
    expect(text('700 MB'), findsOneWidget);
  });

  testWidgets('a billing day that is not the 1st is named', (t) async {
    h.source.trafficFails = null;
    h.source.usage = trafficOf('2026-11-15', {'aa:bb:cc:00:00:11': 5000000});
    await open(t, byData: true);
    expect(text('Data used since 15 nov'), findsOneWidget);
  });

  testWidgets('without a traffic source it uses the bytes since connecting', (
    t,
  ) async {
    await open(t);
    await t.tap(find.text('Most data'));
    await t.pump();
    expect(text('90 MB'), findsOneWidget);
    expect(y(t, 'Living room TV') < y(t, 'Pixel 8'), isTrue);
  });

  testWidgets('byData starts sorted by data', (t) async {
    await open(t, byData: true);
    expect(y(t, 'Living room TV') < y(t, 'Pixel 8'), isTrue);
    expect(text('Data used since it connected'), findsOneWidget);
  });

  testWidgets('the install note shows without keystone.devices', (t) async {
    await open(t);
    expect(
      text('See the data each device uses, per billing period'),
      findsOneWidget,
    );
    expect(text('Install'), findsOneWidget);
  });

  testWidgets('no install note with keystone.devices', (t) async {
    h.source.infoData = infoWith(['keystone.devices']);
    await open(t);
    expect(find.textContaining('See the data each device'), findsNothing);
    expect(text('Install'), findsNothing);
  });

  testWidgets('no offer in reviewer mode', (t) async {
    h.app.reviewer = true;
    await open(t);
    expect(text('Install'), findsNothing);
  });

  testWidgets('Install shows a failure', (t) async {
    await open(t);
    await t.tap(text('Install'));
    await settleReal(t);
    expect(find.textContaining('Installing on the router'), findsNothing);
    expect(text('Install'), findsOneWidget);
  });

  testWidgets('it loads once and ticks cause no more calls', (t) async {
    await open(t);
    expect(h.source.offlineCalls, 1);
    expect(h.source.listCalls, 0);
    expect(h.source.trafficCalls.length, 1);
    fireAll(h.timers);
    await settleReal(t);
    fireAll(h.timers);
    await settleReal(t);
    expect(h.source.offlineCalls, 1);
    expect(h.source.trafficCalls.length, 1);
  });

  testWidgets('pull to refresh asks once more for each', (t) async {
    await open(t);
    await t.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await t.pump(const Duration(milliseconds: 500));
    await settleReal(t);
    await t.pump(const Duration(seconds: 1));
    expect(h.source.offlineCalls, 2);
    expect(h.source.trafficCalls.length, 2);
  });

  testWidgets('the cached list paints first', (t) async {
    await t.runAsync(
      () => h.cache.put(
        'r1',
        'devices {"offline":true}',
        CachedReply(
          raw: devicesOf(_devices).raw,
          rev: 'c',
          at: DateTime.now().subtract(const Duration(minutes: 5)),
          origin: Origin.agent,
        ),
      ),
    );
    h.source.gate = Completer<void>();
    await open(t);
    expect(text('Pixel 8'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    h.source.gate!.complete();
    await settleReal(t);
  });

  testWidgets('loading with nothing shows the spinner', (t) async {
    h.source.gate = Completer<void>();
    await open(t);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    h.source.gate!.complete();
    await settleReal(t);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('unreachable with no data offers Try again', (t) async {
    h.source.failDevices = CoreError.unreachable();
    await open(t);
    expect(text("Couldn't reach the router."), findsOneWidget);
    h.source.failDevices = null;
    await t.tap(text('Try again'));
    await settleReal(t);
    expect(text('Pixel 8'), findsOneWidget);
    expect(h.source.offlineCalls, 2);
  });

  testWidgets('a failed refresh keeps the list with a quiet note', (t) async {
    await open(t);
    h.source.failDevices = CoreError.unreachable();
    await t.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await t.pump(const Duration(milliseconds: 500));
    await settleReal(t);
    await t.pump(const Duration(seconds: 1));
    expect(text('Pixel 8'), findsOneWidget);
    expect(find.textContaining('Showing the list from'), findsOneWidget);
  });

  testWidgets('tapping a row opens the device', (t) async {
    await open(t);
    await t.tap(text('Pixel 8'));
    await settleReal(t);
    expect(h.source.deviceCalls, ['aa:bb:cc:00:00:11']);
  });
}
