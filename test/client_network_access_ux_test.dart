// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/screens/devices/device_access.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/device_network_access_card.dart';
import 'support/device_of.dart';
import 'support/reviewer.dart';

Device _device({String mac = 'AA:BB:CC:DD:EE:01'}) => deviceOf(
  macAddress: mac,
  ipAddress: '192.168.1.150',
  hostname: 'Test Phone',
  conn: 'wifi',
  isConnected: true,
);

ProviderContainer _container({bool reviewer = true}) {
  final c = ProviderContainer(
    overrides: [
      reviewerAs(reviewer),
      activeRouterIdProvider.overrideWithValue(null),
      activeSessionProvider.overrideWithValue(null),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

DeviceControlsNotifier _controls(ProviderContainer c) =>
    c.read(deviceControlsProvider(null).notifier);

Widget _wrap(ProviderContainer c, Widget child) => UncontrolledProviderScope(
  container: c,
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fakePhoneAddresses({});
  });

  group('DeviceNetworkAccessCard', () {
    testWidgets('shows internet and both protocol switches, all on', (t) async {
      final c = _container();
      await t.pumpWidget(_wrap(c, DeviceNetworkAccessCard(device: _device())));
      await t.pumpAndSettle();

      expect(find.text('Internet'), findsOneWidget);
      expect(find.text('IPv4 internet'), findsOneWidget);
      expect(find.text('IPv6 internet'), findsOneWidget);
      expect(find.textContaining('On the internet'), findsOneWidget);
      final switches = t.widgetList<Switch>(find.byType(Switch));
      expect(switches, hasLength(3));
      expect(switches.every((s) => s.value), isTrue);
    });

    testWidgets('a full block hides the protocol switches', (t) async {
      final c = _container();
      final d = _device(mac: '11:22:33:44:55:66');
      await t.runAsync(
        () => _controls(c).setPolicy(DeviceAccess.denied(d.macText)),
      );
      await t.pumpWidget(_wrap(c, DeviceNetworkAccessCard(device: d)));
      await t.pumpAndSettle();

      expect(
        find.text('Off the internet until you turn it back on.'),
        findsOneWidget,
      );
      final switches = t.widgetList<Switch>(find.byType(Switch)).toList();
      expect(switches, hasLength(1));
      expect(switches.first.value, isFalse);
      expect(find.text('Keep it off for'), findsOneWidget);
      expect(find.text('Always'), findsOneWidget);
      expect(find.text('1 hour'), findsOneWidget);
    });

    testWidgets('an IPv6-only block says IPv4 still works', (t) async {
      final c = _container();
      final d = _device(mac: '22:33:44:55:66:77');
      await t.runAsync(
        () => _controls(c).setPolicy(DeviceAccess(mac: d.macText, v6On: false)),
      );
      await t.pumpWidget(_wrap(c, DeviceNetworkAccessCard(device: d)));
      await t.pumpAndSettle();

      expect(
        find.text('IPv6 internet is off. IPv4 still works.'),
        findsOneWidget,
      );
      final switches = t.widgetList<Switch>(find.byType(Switch)).toList();
      expect([for (final s in switches) s.value], [true, true, false]);
    });

    testWidgets('a real router shows only the internet switch', (t) async {
      final c = _container(reviewer: false);
      await t.pumpWidget(_wrap(c, DeviceNetworkAccessCard(device: _device())));
      await t.pumpAndSettle();

      expect(find.text('IPv6 internet'), findsNothing);
      expect(find.byType(Switch), findsOneWidget);
    });

    testWidgets('blocking this phone asks first and Cancel keeps it on', (
      t,
    ) async {
      const mine = 'EE:FF:11:22:33:44';
      fakePhoneAddresses({canonicalMac(mine)});
      final c = _container();
      await t.pumpWidget(
        _wrap(c, DeviceNetworkAccessCard(device: _device(mac: mine))),
      );
      await t.pumpAndSettle();

      await t.tap(find.byType(Switch).first);
      await t.pumpAndSettle();
      expect(find.text('This is your phone'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();

      expect(
        c.read(deviceControlsProvider(null)).policyFor(mine).blocked,
        isFalse,
      );
    });

    testWidgets('a device the router lists as paused shows as off', (t) async {
      final c = _container();
      final d = Device.fromJson({..._device().raw, 'paused': true});
      await t.pumpWidget(_wrap(c, DeviceNetworkAccessCard(device: d)));
      await t.pumpAndSettle();

      expect(find.textContaining('Off the internet'), findsOneWidget);
      expect(t.widgetList<Switch>(find.byType(Switch)).first.value, isFalse);
    });

    testWidgets('a device behind an access point says so', (t) async {
      final c = _container();
      await t.pumpWidget(
        _wrap(c, DeviceNetworkAccessCard(device: _device(), ap: 'Upstairs')),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('It joins through Upstairs'), findsOneWidget);
    });

    testWidgets('the sheet opens and closes', (t) async {
      final c = _container();
      await t.pumpWidget(
        _wrap(
          c,
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () =>
                  DeviceNetworkAccessCard.present(context, device: _device()),
              child: const Text('Open Access Sheet'),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open Access Sheet'));
      await t.pumpAndSettle();
      expect(find.text('IPv4 internet'), findsOneWidget);
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect(find.text('Internet'), findsNothing);
    });
  });

  group('device controls', () {
    test('a timed block is saved and ends on time', () async {
      const mac = '44:55:66:77:88:99';
      final c = _container();
      final until = DateTime.now().add(const Duration(hours: 2));
      expect(
        await _controls(c).setPolicy(DeviceAccess.denied(mac, endsAt: until)),
        isTrue,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('keystone_policy_schedule_$mac'), isNotNull);
      final now = c.read(deviceControlsProvider(null)).policyFor(mac);
      expect(now.blocked, isTrue);
      expect(now.endsAt, until);

      final ended = DeviceControls(
        paused: const {mac},
        until: {mac: DateTime.now().subtract(const Duration(minutes: 5))},
      );
      expect(ended.policyFor(mac).blocked, isFalse);
    });

    test('saved timed blocks and old keys load on start', () async {
      SharedPreferences.setMockInitialValues({
        'yala_policy_schedule_AA:00:00:00:00:01':
            '{"targetMac":"AA:00:00:00:00:01","scheduleExpiry":"2099-01-01T00:00:00.000"}',
        'router_default_speed_limits':
            '{"aa:00:00:00:00:02":{"targetMac":"aa:00:00:00:00:02","downloadValue":5,"uploadValue":1,"enabled":true}}',
      });
      final c = _container();
      c.read(deviceControlsProvider(null));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final s = c.read(deviceControlsProvider(null));
      expect(s.until['AA:00:00:00:00:01'], DateTime(2099));
      expect(s.limitOf('aa-00-00-00-00-02')?.downAmount, 5);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().any((k) => k.startsWith('yala_')), isFalse);
      expect(
        prefs.getString('keystone_policy_schedule_AA:00:00:00:00:01'),
        contains('2099-01-01'),
      );
    });

    test('pause and resume keep the policy in step', () async {
      const mac = '55:66:77:88:99:AA';
      final c = _container();
      final controls = _controls(c);
      expect(await controls.pause(mac, pause: true), isTrue);
      var s = c.read(deviceControlsProvider(null));
      expect(s.isPaused(mac), isTrue);
      expect(s.policyFor(mac).blocked, isTrue);
      expect(await controls.setPolicy(DeviceAccess.open(mac)), isTrue);
      s = c.read(deviceControlsProvider(null));
      expect(s.isPaused(mac), isFalse);
      expect(s.policyFor(mac).blocked, isFalse);
    });

    test('this phone is never blocked or banned', () async {
      const mine = 'EE:FF:11:22:33:44';
      fakePhoneAddresses({mine});
      final c = _container();
      expect(await _controls(c).pause(mine, pause: true), isFalse);
      expect(await _controls(c).ban(mine), isFalse);
      expect(c.read(deviceControlsProvider(null)).isPaused(mine), isFalse);
    });

    test('without a session nothing is written', () async {
      final c = _container(reviewer: false);
      expect(
        await _controls(c).pause('AA:00:00:00:00:05', pause: true),
        isFalse,
      );
      expect(await _controls(c).refreshLease('AA:00:00:00:00:05'), isFalse);
    });

    test('ban and unban in reviewer mode', () async {
      const mac = 'AA:00:00:00:00:06';
      final c = _container();
      final controls = _controls(c);
      expect(await controls.ban(mac, seconds: 300), isTrue);
      expect(c.read(deviceControlsProvider(null)).isBanned(mac), isTrue);
      expect(await controls.unban(mac), isTrue);
      expect(c.read(deviceControlsProvider(null)).isBanned(mac), isFalse);
    });
  });
}
