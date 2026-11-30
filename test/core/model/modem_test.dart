import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/modem.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('good', () {
    final m = Modem.fromJson(data('modem'));
    expect(m.source, ModemSource.fiveGModem);
    expect(m.id, 'modem0');
    expect(m.name, 'Test 5G modem');
    expect(m.firmware, '1.2.3');
    expect(m.imei, '000000000000001');
    final s = m.summary!;
    expect(s.operatorName, 'Test Mobile');
    expect(s.mcc, '310');
    expect(s.mnc, '260');
    expect(s.roaming, false);
    expect(s.mode, ModemMode.fiveGNsa);
    expect(s.signalPct, 78.5);
    expect(s.rsrp, -67.5);
    expect(s.rsrq, -9.5);
    expect(s.sinr, 18.25);
    expect(s.rssi, -71.5);
    expect(s.bands, ['n78', 'n41']);
    expect(s.connected, true);
    expect(s.connTime, 7200);
    expect(s.ipv4, '10.0.0.5');
    expect(s.apn, 'internet');
    expect(s.temp, 42.5);
    expect(m.cells.length, 2);
    final c0 = m.cells[0];
    expect(c0.role, CellRole.pcell);
    expect(c0.rat, Rat.nr);
    expect(c0.band, 'n78');
    expect(c0.earfcn, 123456);
    expect(c0.pci, 42);
    expect(c0.bandwidthMhz, 100.0);
    expect(c0.rsrp, -67.5);
    expect(c0.rsrq, -9.5);
    expect(c0.sinr, 18.25);
    expect(c0.rssi, -71.5);
    final c1 = m.cells[1];
    expect(c1.role, CellRole.scell);
    expect(c1.rat, Rat.lte);
    expect(c1.band, 'b3');
    expect(c1.earfcn, 1850);
    expect(c1.pci, 43);
    expect(c1.bandwidthMhz, 20.0);
    expect(c1.rsrp, -89.5);
    expect(c1.rsrq, -11.5);
    expect(c1.sinr, 9.25);
    expect(c1.rssi, -93.5);
    expect(m.sim!.slot, 0);
    expect(m.sim!.iccid, '0000000000000000000');
    expect(m.sim!.state, 'ready');
    expect(m.locks!.bands, ['n78']);
    expect(m.locks!.cells.length, 2);
    expect(m.locks!.cells[0].earfcn, 123456);
    expect(m.locks!.cells[0].pci, 42);
    expect(m.locks!.cells[1].earfcn, 123457);
    expect(m.locks!.cells[1].pci, 43);
    expect(m.values, {
      'temperature': 42,
      'signal': -67.5,
      'roaming': false,
      'vendor': 'Test Vendor',
    });
    expect(m.raw['source'], '5gmodem');
  });

  test('junk', () {
    final m = Modem.fromJson(data('modem_junk'));
    expect(m.source, ModemSource.unknown);
    expect(m.id, '5');
    expect(m.name, isNull);
    expect(m.firmware, '1.2.3');
    expect(m.imei, '123456789012345');
    final s = m.summary!;
    expect(s.operatorName, 'Test Mobile');
    expect(s.mcc, isNull);
    expect(s.mnc, isNull);
    expect(s.roaming, false);
    expect(s.mode, ModemMode.fiveGSa);
    expect(s.signalPct, 78.5);
    expect(s.rsrp, isNull);
    expect(s.rsrq, isNull);
    expect(s.sinr, 18.25);
    expect(s.rssi, isNull);
    expect(s.bands, ['n78', '5']);
    expect(s.connected, true);
    expect(s.connTime, 7200);
    expect(s.ipv4, '10');
    expect(s.apn, isNull);
    expect(s.temp, 42.5);
    expect(m.cells.length, 1);
    final c = m.cells[0];
    expect(c.role, CellRole.unknown);
    expect(c.rat, Rat.lte);
    expect(c.band, 'n78');
    expect(c.earfcn, 123456);
    expect(c.pci, isNull);
    expect(c.bandwidthMhz, 100.0);
    expect(c.rsrp, -67.5);
    expect(c.rsrq, -9.5);
    expect(c.sinr, isNull);
    expect(c.rssi, -71.5);
    expect(m.sim!.slot, 0);
    expect(m.sim!.iccid, isNull);
    expect(m.sim!.state, '5');
    expect(m.locks!.bands, isEmpty);
    expect(m.locks!.cells.length, 1);
    expect(m.locks!.cells[0].earfcn, 1);
    expect(m.locks!.cells[0].pci, 2);
    expect(m.values, {
      'temperature': '42',
      'signal': -67.5,
      'roaming': false,
      'vendor': 'Test Vendor',
    });
  });

  test('empty', () {
    final m = Modem.fromJson({});
    expect(m.source, ModemSource.unknown);
    expect(m.summary, isNull);
    expect(m.cells, isEmpty);
    expect(m.sim, isNull);
    expect(m.locks, isNull);
    expect(m.values, isEmpty);
    expect(Modem.fromJson({'raw': 'x'}).values, isEmpty);
    expect(ModemSummary.fromJson({}).mode, ModemMode.unknown);
    expect(ModemSummary.fromJson({}).bands, isEmpty);
    expect(Cell.fromJson({}).role, CellRole.unknown);
    expect(Cell.fromJson({}).rat, Rat.unknown);
    expect(ModemLocks.fromJson({}).bands, isEmpty);
    expect(ModemLocks.fromJson({}).cells, isEmpty);
  });
}
