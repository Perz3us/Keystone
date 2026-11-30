import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/screens/devices/device_client.dart';

import 'support.dart';

Device _d(Map<String, Object?> m) => Device.fromJson(m);

void main() {
  final now = DateTime.fromMillisecondsSinceEpoch(1000000 * 1000);

  test('MAC and address text for the screens', () {
    final d = _d(dev('aa-bb-c-0-0-1', ip: '10.0.0.5'));
    expect(d.macText, 'AA:BB:0C:00:00:01');
    expect(d.ipText, '10.0.0.5');
    expect(d.isOn, isTrue);
    final bare = _d({'mac': 'aa:00:00:00:00:09', 'online': false});
    expect(bare.ipText, 'N/A');
    expect(bare.isOn, isFalse);
  });

  test('hostname wins over name, name stands in when it is missing', () {
    expect(
      nameOf(_d({'mac': 'aa:00:00:00:00:01', 'name': 'Nice', 'hostname': 'x'})),
      'x',
    );
    expect(nameOf(_d({'mac': 'aa:00:00:00:00:01', 'name': 'Nice'})), 'Nice');
    expect(
      nameOf(_d({'mac': 'aa:00:00:00:00:01', 'name': 'Nice', 'hostname': '*'})),
      'Nice',
    );
  });

  test('the display name follows a user rename', () {
    final raw = _d(dev('aa:00:00:00:00:01', name: 'android-1234'));
    expect(nameOf(raw), 'android-1234');
    final renamed = _d(
      dev(
        'aa:00:00:00:00:01',
        name: 'android-1234',
        fixed: true,
        fixedName: 'Kid phone',
      ),
    );
    expect(nameOf(renamed), 'Kid phone');
    expect(renamed.isFixed, isTrue);
  });

  test('a device with only a MAC is named by its MAC', () {
    expect(nameOf(_d({'mac': 'aa:00:00:00:00:01'})), 'AA:00:00:00:00:01');
    expect(
      nameOf(_d({'mac': 'aa:00:00:00:00:01', 'hostname': 'AA-00-00-00-00-01'})),
      'AA:00:00:00:00:01',
    );
  });

  test('lease expiry in seconds left', () {
    expect(leaseLeft(_d(dev('a', expires: 1000000 + 90)), now), 90);
    expect(leaseLeft(_d(dev('a', expires: 1000000 - 5)), now), isNull);
    expect(leaseLeft(_d(dev('a')), now), isNull);
  });

  test('a held MAC the router no longer lists gets an offline row', () {
    final p = placeholder('AA-00-00-00-00-09');
    expect(p.macText, 'AA:00:00:00:00:09');
    expect(p.isOn, isFalse);
    expect(p.conn, ConnKind.wifi);
    expect(p.shownName, 'AA:00:00:00:00:09');
  });

  test('MACs are keyed the same whatever the spelling', () {
    expect(macKey('AA-BB-CC-00-00-01'), 'aa:bb:cc:00:00:01');
    expect(macKey('aa:bb:c:0:0:1'), 'aa:bb:0c:00:00:01');
    expect(macKey(null), '');
  });

  test('age words', () {
    expect(ageWords(const Duration(seconds: 59)), 'just now');
    expect(ageWords(const Duration(seconds: 60)), '1 min ago');
    expect(ageWords(const Duration(minutes: 59)), '59 min ago');
    expect(ageWords(const Duration(minutes: 125)), '2 h ago');
    expect(
      staleNote(now.subtract(const Duration(minutes: 3)), now),
      "Couldn't reach the router. Showing the list from 3 min ago.",
    );
  });
}
