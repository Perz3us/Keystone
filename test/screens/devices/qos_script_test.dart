import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/screens/devices/qos_script.dart';
import 'package:keystone/screens/devices/rate_cap.dart';

String _golden(String name) =>
    File('test/fixtures/qos/$name.sh').readAsStringSync();

void main() {
  final t = DateTime(2026);
  final laptop = RateCap(
    mac: 'AA:BB:CC:DD:EE:01',
    ipAddress: '192.168.1.20',
    v6Addresses: const ['fd00::20', ' '],
    downAmount: 10,
    upAmount: 2.5,
    hostname: 'laptop',
    updatedAt: t,
  );
  final slow = RateCap(
    mac: 'AA:BB:CC:DD:EE:02',
    ipAddress: 'N/A',
    downAmount: 512,
    downUnit: 'Kbps',
    upAmount: 0,
    updatedAt: t,
  );
  final upOnly = RateCap(
    mac: 'AA:BB:CC:DD:EE:03',
    ipAddress: '',
    downAmount: 0,
    upAmount: 1,
    updatedAt: t,
  );
  final off = RateCap(
    mac: 'AA:BB:CC:DD:EE:04',
    ipAddress: '192.168.1.40',
    downAmount: 5,
    upAmount: 5,
    enabled: false,
    updatedAt: t,
  );

  test('no active limit gives the stop-only script the router had', () {
    expect(qosScript([off]), _golden('none'));
  });

  test('limits give the same router script as before', () {
    expect(qosScript([laptop, off, slow, upOnly]), _golden('three'));
  });

  test('router values that are not plain addresses stay out of the script', () {
    final odd = RateCap(
      mac: 'AA:BB:CC:DD:EE:05',
      ipAddress: r'1.2.3.4$(reboot)',
      v6Addresses: const ['fd00::5', r'fd00::6;reboot'],
      downAmount: 1,
      upAmount: 1,
      hostname: 'tv\nreboot',
      updatedAt: t,
    );
    final bad = RateCap(
      mac: r'AA:BB"; reboot; "',
      ipAddress: '192.168.1.9',
      downAmount: 1,
      upAmount: 1,
      updatedAt: t,
    );
    final script = qosScript([odd, bad]);
    for (final s in ['\nreboot', r'$(reboot)', ';reboot', '"; reboot']) {
      expect(script, isNot(contains(s)));
    }
    expect(script, contains('# Target: tv reboot (AA:BB:CC:DD:EE:05)'));
    expect(script, contains('"fd00::5 '));
    expect(script, isNot(contains('match ip dst')));
    expect(script, isNot(contains('192.168.1.9')));
  });

  test('the boot service is unchanged', () {
    expect(qosInitScript, _golden('init'));
  });

  test('a stored limit reads back with the same keys', () {
    final back = RateCap.fromJson(laptop.toJson());
    expect(back.toJson(), laptop.toJson());
    expect(back.throttles, isTrue);
    expect(slow.downBps, 512000);
    expect(off.throttles, isFalse);
  });
}
