import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/devices/devices_view.dart';
import 'package:keystone/screens/home/home_signal.dart';

import 'support.dart';

Device c(
  String name,
  String mac, {
  bool wifi = true,
  double? dbm,
  double? rx,
}) => Device.fromJson(
  dev(
    'aa:bb:cc:00:00:$mac',
    name: name,
    ip: '192.168.1.$mac',
    conn: wifi ? 'wifi' : 'wired',
    signal: dbm,
    down: rx,
  ),
);

final _all = [
  c('Pixel 8', '11', dbm: -50, rx: 3.9e6),
  c('Living room TV', '12', dbm: -80, rx: 1.2e6),
  c('MacBook', '13', wifi: false),
  c('Kid tablet', '14', dbm: -55),
];

Future<List<String>> _pump(
  WidgetTester t, {
  List<Device>? devices,
  bool loading = false,
  bool unreachable = false,
  String? notice,
  Set<String> resuming = const {},
  double textScale = 1,
}) async {
  final calls = <String>[];
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keystoneLight(),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(
          ctx,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: DevicesView(
          routerName: 'AW1000',
          devices: devices ?? _all,
          pausedMacs: const {'AA:BB:CC:00:00:14'},
          loading: loading,
          unreachable: unreachable,
          notice: notice,
          resuming: resuming,
          onOpen: (d) => calls.add('open ${d.name}'),
          onResume: (d) => calls.add('resume ${d.name}'),
          onAllDetails: () => calls.add('all'),
          onRetry: () => calls.add('retry'),
        ),
      ),
    ),
  );
  if (resuming.isEmpty) {
    await t.pumpAndSettle();
  } else {
    await t.pump(const Duration(milliseconds: 300));
  }
  return calls;
}

void main() {
  testWidgets('busy devices first, then quiet, then paused', (t) async {
    await _pump(t);
    expect(find.text('Devices'), findsOneWidget);
    expect(find.textContaining('using data now'), findsOneWidget);
    expect(find.text('Weak signal · 1'), findsOneWidget);
    expect(find.text('Using data now · 1'), findsOneWidget);
    expect(find.textContaining('Quiet · '), findsOneWidget);
    expect(find.textContaining('Paused · '), findsOneWidget);
    final pixel = t.getTopLeft(find.text('Pixel 8')).dy;
    final tv = t.getTopLeft(find.text('Living room TV')).dy;
    final mac = t.getTopLeft(find.text('MacBook')).dy;
    expect(tv < pixel && pixel < mac, isTrue);
    expect(find.text('31.2 Mbps', findRichText: true), findsOneWidget);
    expect(find.text('No internet'), findsOneWidget);
  });

  testWidgets('weak signal devices come first, under their own title', (
    t,
  ) async {
    await _pump(t);
    expect(find.text('Weak signal · 1'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is SignalBars && w.bars == 1),
      findsOneWidget,
    );
  });

  testWidgets('chips filter Wi-Fi and wired', (t) async {
    await _pump(t);
    await t.tap(find.text('Wired 1'));
    await t.pumpAndSettle();
    expect(find.text('MacBook'), findsOneWidget);
    expect(find.text('Pixel 8'), findsNothing);
    await t.tap(find.text('Wi-Fi 3'));
    await t.pumpAndSettle();
    expect(find.text('MacBook'), findsNothing);
    expect(find.text('Pixel 8'), findsOneWidget);
  });

  testWidgets('search matches name, address and MAC', (t) async {
    await _pump(t);
    await t.enterText(find.byType(TextField), '  living ');
    await t.pumpAndSettle();
    expect(find.text('Living room TV'), findsOneWidget);
    expect(find.text('Pixel 8'), findsNothing);
    await t.enterText(find.byType(TextField), '192.168.1.13');
    await t.pumpAndSettle();
    expect(find.text('MacBook'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'AA:BB:CC:00:00:11');
    await t.pumpAndSettle();
    expect(find.text('Pixel 8'), findsOneWidget);
    expect(find.text('MacBook'), findsNothing);
    await t.enterText(find.byType(TextField), '');
    await t.pumpAndSettle();
    expect(find.text('MacBook'), findsOneWidget);
  });

  testWidgets('rows open, Resume resumes', (t) async {
    final calls = await _pump(t);
    await t.tap(find.text('Pixel 8'));
    await t.ensureVisible(find.text('Resume'));
    await t.tap(find.text('Resume'));
    await t.ensureVisible(find.text('All device details'));
    await t.tap(find.text('All device details'));
    expect(calls, ['open Pixel 8', 'resume Kid tablet', 'all']);
  });

  testWidgets('a running resume shows a ring and cannot be tapped', (t) async {
    final calls = await _pump(t, resuming: const {'aa:bb:cc:00:00:14'});
    expect(find.text('Resume'), findsNothing);
    final ring = find.descendant(
      of: find.byType(FilledButton),
      matching: find.byType(CircularProgressIndicator),
    );
    expect(ring, findsOneWidget);
    await t.tap(find.byType(FilledButton));
    expect(calls.where((c) => c.startsWith('resume')), isEmpty);
  });

  testWidgets('no devices says so', (t) async {
    await _pump(t, devices: const []);
    expect(find.text('No devices are connected.'), findsOneWidget);
  });

  testWidgets('loading says so', (t) async {
    await _pump(t, devices: const [], loading: true);
    expect(find.text('Looking for devices…'), findsOneWidget);
  });

  testWidgets('unreachable with nothing to show offers Try again', (t) async {
    final calls = await _pump(t, devices: const [], unreachable: true);
    expect(find.text("Couldn't reach the router."), findsOneWidget);
    await t.tap(find.text('Try again'));
    expect(calls, ['retry']);
  });

  testWidgets('a quiet notice sits under the subtitle', (t) async {
    await _pump(t, notice: 'Showing the list from 2 min ago.');
    expect(find.text('Showing the list from 2 min ago.'), findsOneWidget);
    expect(find.text('Pixel 8'), findsOneWidget);
  });

  testWidgets('fits at 2x text', (t) async {
    await _pump(t, textScale: 2);
    expect(t.takeException(), isNull);
  });
}
