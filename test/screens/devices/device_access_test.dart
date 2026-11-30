// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/screens/devices/device_access.dart';
import 'package:keystone/screens/devices/rate_cap.dart';

const _mac = '7A:21:C0:5D:90:E4';

DeviceAccess _policy({
  bool net = true,
  bool v4 = true,
  bool v6 = true,
  DateTime? until,
}) =>
    DeviceAccess(mac: _mac, internetOn: net, v4On: v4, v6On: v6, endsAt: until);

void main() {
  test('a new device is let through on both IP versions, for good', () {
    final p = DeviceAccess.open('7a:21:c0:5d:90:e4');
    expect(p.mac, _mac);
    expect([p.internetOn, p.v4On, p.v6On], everyElement(true));
    expect(p.effective, (net: true, v4: true, v6: true));
    expect(p.level, CutLevel.none);
    expect(p.lapsed, isFalse);
    expect(p.endsAt, isNull);
  });

  test('every stored combination maps to the right cut', () {
    final want = {
      (true, true, true): CutLevel.none,
      (true, false, true): CutLevel.v4Only,
      (true, true, false): CutLevel.v6Only,
      (true, false, false): CutLevel.everything,
      (false, true, true): CutLevel.everything,
      (false, false, true): CutLevel.everything,
      (false, true, false): CutLevel.everything,
      (false, false, false): CutLevel.everything,
    };
    want.forEach((k, cut) {
      final (net, v4, v6) = k;
      final p = _policy(net: net, v4: v4, v6: v6);
      expect(p.level, cut, reason: '$k');
      expect(p.blocked, cut == CutLevel.everything, reason: '$k');
      expect(p.effective.net, net, reason: '$k');
      expect(p.effective.v4, net && v4, reason: '$k');
      expect(p.effective.v6, net && v6, reason: '$k');
    });
  });

  test(
    'a timed block counts until its end time, then lets the device back',
    () {
      final now = DateTime.now();
      final ended = _policy(
        net: false,
        until: now.subtract(const Duration(minutes: 30)),
      );
      expect(ended.lapsed, isTrue);
      expect(ended.effective, (net: true, v4: true, v6: true));
      expect(ended.level, CutLevel.none);

      final running = _policy(
        net: false,
        until: now.add(const Duration(hours: 3)),
      );
      expect(running.lapsed, isFalse);
      expect(running.blocked, isTrue);
    },
  );

  test('changes keep everything they are not given', () {
    final end = DateTime(2027);
    final before = _policy(v6: false, until: end);
    expect(before.setting(internet: false).internetOn, isFalse);
    expect(before.setting(v4: false).v6On, isFalse);
    expect(before.setting(v6: true).endsAt, end);
    expect(before.endingAt(null).endsAt, isNull);
    expect(before.endingAt(null).v6On, isFalse);
    final moved = before.forDevice('00:11:22:33:44:55');
    expect(moved.mac, '00:11:22:33:44:55');
    expect(moved.endsAt, end);
    expect(
      DeviceAccess.denied(_mac, endsAt: end),
      _policy(net: false, v4: false, v6: false, until: end),
    );
  });

  test('equal across MAC spelling, and hashes the same', () {
    final a = _policy(v4: false);
    const b = DeviceAccess(mac: '7a-21-c0-5d-90-e4', v4On: false);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a == _policy(), isFalse);
  });

  test('timed-block entry is written exactly as before', () {
    final end = DateTime.utc(2027, 2, 1, 6, 30);
    expect(
      jsonEncode(DeviceAccess.denied(_mac, endsAt: end)),
      '{"targetMac":"$_mac","internetAccess":false,"ipv4Access":false,'
      '"ipv6Access":false,"scheduleExpiry":"2027-02-01T06:30:00.000Z"}',
    );
    expect(
      jsonEncode(DeviceAccess.open(_mac)),
      '{"targetMac":"$_mac","internetAccess":true,"ipv4Access":true,'
      '"ipv6Access":true}',
    );
  });

  group('speed limit saved by the current version', () {
    const saved =
        '{"targetMac":"AA:BB:CC:00:00:01","ipAddress":"192.168.1.20",'
        '"ipv6Addresses":["fd00::20"],"downloadValue":5.0,'
        '"downloadUnit":"Mbps","uploadValue":512.0,"uploadUnit":"Kbps",'
        '"enabled":true,"hostname":"tv","updatedAt":"2026-11-01T10:00:00.000"}';

    test('loads every field', () {
      final l = RateCap.fromJson(jsonDecode(saved));
      expect(l.mac, 'AA:BB:CC:00:00:01');
      expect(l.ipAddress, '192.168.1.20');
      expect(l.v6Addresses, ['fd00::20']);
      expect(l.downAmount, 5);
      expect(l.downUnit, 'Mbps');
      expect(l.upAmount, 512);
      expect(l.upUnit, 'Kbps');
      expect(l.enabled, isTrue);
      expect(l.hostname, 'tv');
      expect(l.updatedAt, DateTime(2026, 11, 1, 10));
      expect(l.downBps, 5e6);
      expect(l.upBps, 512e3);
      expect(l.throttles, isTrue);
    });

    test('writes it back byte for byte', () {
      expect(jsonEncode(RateCap.fromJson(jsonDecode(saved))), saved);
    });

    test('missing or wrong-typed fields fall back as before', () {
      final l = RateCap.fromJson({
        'targetMac': 'aa-bb-cc-00-00-02',
        'ipAddress': 7,
        'ipv6Addresses': 'x',
        'downloadValue': '5',
        'uploadValue': 2,
        'uploadUnit': null,
        'enabled': 'true',
        'hostname': 3,
      });
      expect(l.mac, 'AA:BB:CC:00:00:02');
      expect(l.ipAddress, '');
      expect(l.v6Addresses, isEmpty);
      expect(l.downAmount, 0);
      expect(l.downUnit, 'Mbps');
      expect(l.upAmount, 2);
      expect(l.upUnit, 'Mbps');
      expect(l.enabled, isFalse);
      expect(l.hostname, isNull);
      expect(l.throttles, isFalse);
    });
  });
}
