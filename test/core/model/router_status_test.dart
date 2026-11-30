import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/router_status.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('good', () {
    final r = RouterStatus.fromJson(data('router'));
    expect(r.board!.model, 'Test Router A1');
    expect(r.board!.name, 'Test Router');
    expect(r.board!.hostname, 'test-router');
    expect(r.board!.kernel, '6.6.42');
    expect(r.release!.version, '1.2.3');
    expect(r.release!.revision, 'r12345');
    expect(r.release!.target, 'ath79/generic');
    expect(r.release!.distribution, 'OpenWrt');
    expect(r.hostname, 'test-router');
    expect(r.uptime, 86400);
    expect(r.load, [0.25, 0.5, 0.75]);
    expect(r.cpuPct, 12.5);
    expect(r.cores, 4);
    expect(r.mem!.total, 104857600);
    expect(r.mem!.used, 52428800);
    expect(r.mem!.cached, 10485760);
    expect(r.mem!.available, 52428800);
    final o = r.storage!.overlay!;
    expect(o.total, 104857600);
    expect(o.used, 52428800);
    expect(o.mount, '/overlay');
    expect(o.fs, 'ext4');
    expect(o.label, 'overlay');
    final t = r.storage!.tmp!;
    expect(t.total, 52428800);
    expect(t.used, 10485760);
    expect(t.mount, '/tmp');
    expect(t.fs, 'tmpfs');
    expect(t.label, 'tmpfs');
    final ext = r.storage!.external;
    expect(ext.length, 2);
    expect(ext[0].total, 20971520000);
    expect(ext[0].used, 1048576000);
    expect(ext[0].mount, '/mnt/usb');
    expect(ext[0].fs, 'vfat');
    expect(ext[0].label, 'USB');
    expect(ext[1].total, 104857600000);
    expect(ext[1].used, 52428800000);
    expect(ext[1].mount, '/mnt/ssd');
    expect(ext[1].fs, 'ext4');
    expect(ext[1].label, 'SSD');
    expect(r.temps.length, 2);
    expect(r.temps[0].name, 'cpu');
    expect(r.temps[0].celsius, 45.5);
    expect(r.temps[0].source, TempSource.thermal);
    expect(r.temps[1].name, 'hwmon0');
    expect(r.temps[1].celsius, 38.0);
    expect(r.temps[1].source, TempSource.hwmon);
    expect(r.lightsOn, true);
  });

  test('junk', () {
    final r = RouterStatus.fromJson(data('router_junk'));
    expect(r.board!.model, 'Test Router A1');
    expect(r.board!.name, isNull);
    expect(r.board!.hostname, '5');
    expect(r.board!.kernel, isNull);
    expect(r.release, isNull);
    expect(r.hostname, '123');
    expect(r.uptime, 86400);
    expect(r.load, [0.25, 0.5]);
    expect(r.cpuPct, 12.5);
    expect(r.cores, 4);
    expect(r.mem!.total, 104857600);
    expect(r.mem!.used, isNull);
    expect(r.mem!.cached, 0);
    expect(r.mem!.available, isNull);
    expect(r.storage!.overlay!.total, 104857600);
    expect(r.storage!.overlay!.used, isNull);
    expect(r.storage!.overlay!.mount, '/overlay');
    expect(r.storage!.overlay!.label, isNull);
    expect(r.storage!.tmp, isNull);
    expect(r.storage!.external.length, 1);
    expect(r.storage!.external[0].label, 'USB');
    expect(r.temps.length, 1);
    expect(r.temps[0].name, 'cpu');
    expect(r.temps[0].celsius, 45.5);
    expect(r.temps[0].source, TempSource.unknown);
    expect(r.lightsOn, true);
  });

  test('empty', () {
    final r = RouterStatus.fromJson({});
    expect(r.board, isNull);
    expect(r.release, isNull);
    expect(r.load, isEmpty);
    expect(r.mem, isNull);
    expect(r.storage, isNull);
    expect(r.temps, isEmpty);
    expect(r.lightsOn, isNull);
    expect(StorageInfo.fromJson({}).external, isEmpty);
    expect(TempReading.fromJson({}).source, TempSource.unknown);
  });
}
