import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/traffic.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('good', () {
    final t = TrafficData.fromJson(data('traffic'));
    expect(t.sources, [TrafficSource.bandix, TrafficSource.keystoneDevices]);
    expect(t.wan!.rx, 1234567890);
    expect(t.wan!.tx, 987654321);
    expect(t.wan!.periodDown, 12345678901);
    expect(t.wan!.periodUp, 2345678901);
    expect(t.devices.length, 2);
    expect(t.devices[0].mac, 'aa:bb:cc:dd:ee:01');
    expect(t.devices[0].name, 'Test phone');
    expect(t.devices[0].down, 1200.5);
    expect(t.devices[0].up, 300.25);
    expect(t.devices[1].mac, 'aa:bb:cc:dd:ee:02');
    expect(t.devices[1].name, 'Test tablet');
    expect(t.devices[1].down, 800.0);
    expect(t.devices[1].up, 150.5);
    expect(t.periodStart, '2026-11-01');
    expect(t.periodEnd, '2026-11-30');
  });

  test('junk', () {
    final t = TrafficData.fromJson(data('traffic_junk'));
    expect(t.sources, [
      TrafficSource.bandix,
      TrafficSource.unknown,
      TrafficSource.keystoneDevices,
    ]);
    expect(t.wan!.rx, 1234567890);
    expect(t.wan!.tx, isNull);
    expect(t.wan!.periodDown, isNull);
    expect(t.wan!.periodUp, 7);
    expect(t.devices.length, 1);
    expect(t.devices[0].mac, 'aa:bb:cc:dd:ee:01');
    expect(t.devices[0].name, '5');
    expect(t.devices[0].down, 1200.5);
    expect(t.devices[0].up, isNull);
    expect(t.periodStart, '5');
    expect(t.periodEnd, isNull);
  });

  test('empty', () {
    final t = TrafficData.fromJson({});
    expect(t.sources, isEmpty);
    expect(t.wan, isNull);
    expect(t.devices, isEmpty);
    expect(t.periodStart, isNull);
    expect(t.periodEnd, isNull);
    expect(TrafficData.fromJson({'sources': 'bandix'}).sources, isEmpty);
  });
}
