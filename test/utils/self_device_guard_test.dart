// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/utils/self_device_guard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('this phone', () {
    test('MACs come out upper case with colons', () {
      expect(canonicalMac('5e-0d-41-a2-c3-08'), '5E:0D:41:A2:C3:08');
      expect(canonicalMac('5E:0D:41:A2:C3:08'), '5E:0D:41:A2:C3:08');
    });

    test('its own addresses are read without throwing', () async {
      expect(await phoneAddresses(), isA<Set<String>>());
    });

    test('a missing or placeholder address is never this phone', () async {
      for (final v in [null, '', 'N/A']) {
        expect(await isThisPhone(mac: v, ip: v), isFalse);
      }
    });

    test('one of its own addresses is this phone', () async {
      final mine = await phoneAddresses();
      if (mine.isEmpty) return;
      expect(await isThisPhone(ip: mine.first), isTrue);
    });
  });

  group('rules that would lock this phone out', () {
    setUp(
      () =>
          fakePhoneAddresses({'10.0.0.23', 'fd00:7::23', '5E:0D:41:A2:C3:08'}),
    );
    tearDown(() => fakePhoneAddresses(null));

    Future<bool> risky({
      String target = 'DROP',
      List<String> srcMac = const [],
      String? srcIp,
      String? destZone,
      String? destPort,
      String? proto,
    }) => wouldLockOutAdmin(
      target: target,
      srcZone: 'lan',
      srcMac: srcMac,
      srcIp: srcIp,
      destZone: destZone,
      destPort: destPort,
      proto: proto,
    );

    test('dropping its MAC', () async {
      expect(await risky(srcMac: ['5E:0D:41:A2:C3:08']), isTrue);
    });

    test('dropping its IP', () async {
      expect(await risky(srcIp: '10.0.0.23'), isTrue);
    });

    test('dropping a subnet that holds its IP', () async {
      expect(await risky(srcIp: '10.0.0.0/24'), isTrue);
    });

    test('dropping or rejecting the router web ports from the LAN', () async {
      expect(await risky(destZone: '', destPort: '80', proto: 'tcp'), isTrue);
      expect(
        await risky(
          target: 'REJECT',
          destZone: '*',
          destPort: '443',
          proto: 'tcp',
        ),
        isTrue,
      );
    });

    test('dropping every port from the LAN', () async {
      expect(await risky(destZone: '', destPort: '*', proto: 'tcp'), isTrue);
    });

    test('another device, or another port, is fine', () async {
      expect(await risky(srcIp: '10.0.0.88', destZone: 'wan'), isFalse);
      expect(
        await risky(
          srcIp: '10.0.0.88',
          destZone: '',
          destPort: '8080',
          proto: 'tcp',
        ),
        isFalse,
      );
    });

    test('an accept rule is always fine', () async {
      expect(
        await risky(
          target: 'ACCEPT',
          srcIp: '10.0.0.23',
          destZone: '',
          destPort: '80',
          proto: 'tcp',
        ),
        isFalse,
      );
    });
  });
}
