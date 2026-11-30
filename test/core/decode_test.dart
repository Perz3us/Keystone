import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/decode.dart';
import 'package:keystone/core/model/devices.dart';

import 't07_support.dart';

void main() {
  test('isolate and main paths give the same model', () async {
    final data = fixtureData('devices');
    final small = jsonEncode(data);
    final padded = Map<String, Object?>.from(data)
      ..['pad'] = 'x' * (isolateThreshold + 10);
    final large = jsonEncode(padded);
    expect(small.length, lessThanOrEqualTo(isolateThreshold));
    expect(large.length, greaterThan(isolateThreshold));
    final a = await decodeModel(small, DevicesData.fromJson);
    final b = await decodeModel(large, DevicesData.fromJson);
    b.raw.remove('pad');
    expect(jsonEncode(b.raw), jsonEncode(a.raw));
    expect(b.devices.length, a.devices.length);
    expect(b.devices.first.mac, a.devices.first.mac);
    expect(await decodeJson(large), isA<Map<String, Object?>>());
  });

  test('bad text throws FormatException on both paths', () async {
    await expectLater(
      decodeModel('[1]', DevicesData.fromJson),
      throwsFormatException,
    );
    await expectLater(
      decodeModel('{${' ' * (isolateThreshold + 1)}', DevicesData.fromJson),
      throwsFormatException,
    );
  });
}
