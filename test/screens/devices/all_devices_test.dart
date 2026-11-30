import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/all_devices.dart';

import 'support.dart';
import '../../support/device_of.dart';

Device _c(
  String name,
  String mac, {
  bool online = true,
  String ip = '192.168.1.10',
  String? ap,
}) => deviceOf(
  ipAddress: ip,
  macAddress: mac,
  hostname: name,
  conn: 'wifi',
  isConnected: online,
  ap: ap,
);

final _all = [
  _c('Phone', 'AA:00:00:00:00:01'),
  _c('Laptop', 'AA:00:00:00:00:02', online: false, ip: '192.168.1.20'),
  _c('TV', 'AA:00:00:00:00:03', ap: 'Upstairs AP'),
];

void main() {
  test('blocked devices the router no longer lists still show', () {
    final list = withBlocked(_all, {'aa-00-00-00-00-09'});
    expect(list.length, 4);
    expect(list.last.macText, 'AA:00:00:00:00:09');
    expect(list.last.isOn, isFalse);
    expect(list.last.ipText, 'N/A');
    expect(list.last.shownName, 'AA:00:00:00:00:09');
    expect(list.last.conn, ConnKind.wifi);
  });

  test('a missing MAC is added once, a listed one never', () {
    final list = withBlocked(_all, {
      'aa:00:00:00:00:09',
      'AA-00-00-00-00-09',
      'aa:00:00:00:00:01',
    });
    expect(list.length, 4);
  });

  test('filters: online, offline, blocked, and search', () {
    final blocked = {'AA:00:00:00:00:01'};
    List<String> names(DeviceFilter f, [String q = '']) => [
      for (final c in filterDevices(
        _all,
        filter: f,
        query: q,
        blocked: blocked,
      ))
        c.shownName,
    ];
    expect(names(DeviceFilter.all), ['Phone', 'Laptop', 'TV']);
    expect(names(DeviceFilter.online), ['TV']);
    expect(names(DeviceFilter.offline), ['Laptop']);
    expect(names(DeviceFilter.blocked), ['Phone']);
    expect(names(DeviceFilter.limited), isEmpty);
    expect(names(DeviceFilter.all, '1.20'), ['Laptop']);
    expect(names(DeviceFilter.all, '00:03'), ['TV']);
    expect(names(DeviceFilter.all, '  tv  '), ['TV']);
  });

  test('limited is its own set and ignores the blocked one', () {
    final out = filterDevices(
      _all,
      filter: DeviceFilter.limited,
      blocked: {'AA:00:00:00:00:02'},
      limited: {'aa-00-00-00-00-02', 'AA:00:00:00:00:03'},
    );
    expect(out.map((c) => c.shownName), ['Laptop', 'TV']);
  });

  group('usageOf', () {
    final listed = [
      Device.fromJson(dev('aa:00:00:00:00:01', rx: 100, tx: 50)),
      Device.fromJson(dev('aa:00:00:00:00:02')),
    ];

    TrafficData billing(String? start) => TrafficData.fromJson({
      'devices': [
        {'mac': 'aa:00:00:00:00:01', 'down': 1000.0, 'up': 24.0},
        {'mac': 'aa:00:00:00:00:03', 'down': 5.0, 'up': 5.0},
      ],
      'period_start': ?start,
    });

    test('a billing period starting on the 1st is this month', () {
      final u = usageOf(billing('2026-11-01'), listed);
      expect(u.label, 'This month');
      expect(u.counted, isTrue);
      expect(u.bytes, {'aa:00:00:00:00:01': 1024, 'aa:00:00:00:00:03': 10});
    });

    test('another start day says since when', () {
      final u = usageOf(billing('2026-11-15'), listed);
      expect(u.label, 'Since 15 Nov');
      expect(u.counted, isTrue);
    });

    test('no start day is still this month', () {
      expect(usageOf(billing(null), listed).label, 'This month');
    });

    test('without a traffic reply it falls back to session bytes', () {
      final u = usageOf(null, listed);
      expect(u.label, 'Since it connected');
      expect(u.counted, isFalse);
      expect(u.bytes, {'aa:00:00:00:00:01': 150});
    });
  });

  testWidgets('every device with its status, filters and search', (t) async {
    final opened = <String>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keystoneDark(),
        home: Scaffold(
          body: AllDevicesView(
            devices: _all,
            blocked: const {'AA:00:00:00:00:01'},
            paused: const {},
            onOpen: (c) => opened.add(c.shownName),
          ),
        ),
      ),
    );
    expect(find.text('All devices'), findsOneWidget);
    expect(find.text('Blocked'), findsWidgets);
    expect(find.text('Offline'), findsWidgets);
    expect(find.textContaining('via Upstairs AP'), findsOneWidget);

    await t.tap(find.widgetWithText(ChoiceChip, 'Offline 1'));
    await t.pump();
    expect(find.text('Phone'), findsNothing);
    expect(find.text('Laptop'), findsOneWidget);

    await t.tap(find.widgetWithText(ChoiceChip, 'All 3'));
    await t.enterText(find.byType(TextField), 'tv');
    await t.pump();
    expect(find.text('Laptop'), findsNothing);
    await t.tap(find.text('TV'));
    expect(opened, ['TV']);
  });

  testWidgets('limited devices and most data first', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keystoneLight(),
        home: Scaffold(
          body: AllDevicesView(
            devices: _all,
            blocked: const {},
            paused: const {},
            limited: const {'AA:00:00:00:00:02'},
            usage: const {
              'aa:00:00:00:00:01': 120000000,
              'aa:00:00:00:00:03': 4200000000,
            },
            usageLabel: 'This month',
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Limited'), findsOneWidget);
    await t.tap(find.widgetWithText(ChoiceChip, 'Most data'));
    await t.pump();
    double y(String s) => t.getTopLeft(find.text(s)).dy;
    expect(y('TV'), lessThan(y('Phone')));
    expect(y('Phone'), lessThan(y('Laptop')));
    expect(find.text('4.2 GB'), findsOneWidget);
    await t.tap(find.widgetWithText(ChoiceChip, 'Limited 1'));
    await t.pump();
    expect(find.text('TV'), findsNothing);
    expect(find.text('Laptop'), findsOneWidget);
  });

  testWidgets('a note with an action above the list', (t) async {
    var tapped = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: keystoneLight(),
        home: Scaffold(
          body: AllDevicesView(
            devices: _all,
            blocked: const {},
            paused: const {},
            onOpen: (_) {},
            note: 'See the data each device uses this month',
            noteAction: 'Install',
            onNote: () => tapped++,
          ),
        ),
      ),
    );
    await t.tap(find.text('Install'));
    expect(tapped, 1);
  });

  testWidgets('empty states and the unreachable block', (t) async {
    var retried = 0;
    Future<void> show({
      bool loading = false,
      bool unreachable = false,
      List<Device> devices = const [],
    }) => t.pumpWidget(
      MaterialApp(
        theme: keystoneLight(),
        home: Scaffold(
          body: AllDevicesView(
            devices: devices,
            blocked: const {},
            paused: const {},
            loading: loading,
            unreachable: unreachable,
            onRetry: () => retried++,
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await show(loading: true);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await show();
    expect(find.text('No devices here.'), findsOneWidget);
    await show(unreachable: true);
    expect(find.text("Couldn't reach the router."), findsOneWidget);
    await t.tap(find.text('Try again'));
    expect(retried, 1);
    await show(devices: _all);
    await t.enterText(find.byType(TextField), 'zzz');
    await t.pump();
    expect(find.text('Nothing matches that.'), findsOneWidget);
  });
}
