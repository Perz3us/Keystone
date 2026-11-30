import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/screens/devices/device_info.dart';

import 'support.dart';

Device d(
  String name, {
  String mac = 'aa:bb:cc:00:00:01',
  String conn = 'wifi',
  double? dbm,
  double? down,
  double? up,
  bool paused = false,
}) => Device.fromJson(
  dev(
    mac,
    name: name,
    conn: conn,
    signal: dbm,
    down: down,
    up: up,
    paused: paused,
  ),
);

void main() {
  test('signal in words', () {
    expect(signalWord(-50), 'strong');
    expect(signalWord(-59), 'strong');
    expect(signalWord(-60), 'strong');
    expect(signalWord(-65), 'good');
    expect(signalWord(-70), 'good');
    expect(signalWord(-71), 'weak signal');
    expect(signalWord(-78), 'weak signal');
    expect(signalWord(null), isNull);
  });

  test('a device line says how it is connected', () {
    expect(deviceLine(d('a', conn: 'wired')), 'Wired');
    expect(deviceLine(d('a', dbm: -50)), 'Wi-Fi · strong');
    expect(deviceLine(d('a')), 'Wi-Fi');
    expect(deviceLine(d('a', dbm: -80)), 'Wi-Fi · weak signal');
  });

  test('only Wi-Fi can be weak', () {
    expect(isWeak(d('a', dbm: -80)), isTrue);
    expect(isWeak(d('a', conn: 'wired', dbm: -80)), isFalse);
    expect(isWeak(d('a', dbm: -50)), isFalse);
    expect(isWeak(d('a')), isFalse);
  });

  test('Mbps from bytes per second both ways, and with rates missing', () {
    expect(deviceMbps(d('a', down: 1e6, up: 250000)), closeTo(10, 0.001));
    expect(deviceMbps(d('a', down: 1e6)), closeTo(8, 0.001));
    expect(deviceMbps(d('a')), 0);
  });

  test('busy first, quiet by name, paused apart', () {
    final g = DeviceGroups.from(
      [
        d('Zed', mac: 'aa:bb:cc:00:00:01', down: 10),
        d('TV', mac: 'aa:bb:cc:00:00:02', down: 1e6),
        d('Phone', mac: 'aa:bb:cc:00:00:03', down: 4e6),
        d('alpha', mac: 'aa:bb:cc:00:00:04'),
        d('Kid', mac: 'aa:bb:cc:00:00:05', down: 2e6),
      ],
      {'AA-BB-CC-00-00-05'},
    );
    expect(g.using.map((x) => x.name), ['Phone', 'TV']);
    expect(g.quiet.map((x) => x.name), ['alpha', 'Zed']);
    expect(g.paused.map((x) => x.name), ['Kid']);
  });

  test('the split is at 0.1 Mbps', () {
    final g = DeviceGroups.from([
      d('Under', mac: 'aa:bb:cc:00:00:01', down: 12499),
      d('At', mac: 'aa:bb:cc:00:00:02', down: 12500),
    ], const {});
    expect(g.quiet.map((x) => x.name), ['Under']);
    expect(g.using.map((x) => x.name), ['At']);
  });

  test('the reply paused flag counts, and paused MACs in any form', () {
    final g = DeviceGroups.from(
      [
        d('Flag', mac: 'aa:bb:cc:00:00:01', paused: true),
        d('Set', mac: 'aa:bb:cc:00:00:02'),
        d('Free', mac: 'aa:bb:cc:00:00:03'),
      ],
      {'aa:bb:cc:00:00:02'},
    );
    expect(g.paused.map((x) => x.name), ['Flag', 'Set']);
    expect(g.quiet.map((x) => x.name), ['Free']);
  });

  test('quiet devices sort by the name the caller gives', () {
    final g = DeviceGroups.from(
      [d('b', mac: 'aa:bb:cc:00:00:01'), d('a', mac: 'aa:bb:cc:00:00:02')],
      const {},
      nameOf: (x) => x.name == 'a' ? 'z' : 'y',
    );
    expect(g.quiet.map((x) => x.name), ['b', 'a']);
  });
}
