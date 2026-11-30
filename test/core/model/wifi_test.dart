import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/wifi.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('wifi good', () {
    final w = WifiData.fromJson(data('wifi'));
    expect(w.radios.length, 2);
    final r0 = w.radios[0];
    expect(r0.id, 'radio0');
    expect(r0.band, Band.g5);
    expect(r0.channel, 36);
    expect(r0.autoChannel, false);
    expect(r0.htmode, 'HE80');
    expect(r0.txpower, 23.0);
    expect(r0.country, 'US');
    expect(r0.up, true);
    expect(r0.disabled, false);
    expect(r0.hwmodes, ['HE20', 'HE40', 'HE80']);
    expect(r0.channels, [36, 40, 44, 48]);
    final r1 = w.radios[1];
    expect(r1.id, 'radio1');
    expect(r1.band, Band.g2);
    expect(r1.channel, 6);
    expect(r1.autoChannel, true);
    expect(r1.htmode, 'HT20');
    expect(r1.txpower, 20.0);
    expect(r1.country, 'US');
    expect(r1.up, false);
    expect(r1.disabled, true);
    expect(r1.hwmodes, ['HT20']);
    expect(r1.channels, [1, 6, 11]);
    expect(w.networks.length, 2);
    final n0 = w.networks[0];
    expect(n0.id, 'default');
    expect(n0.radio, 'radio0');
    expect(n0.ssid, 'TestHome');
    expect(n0.mode, 'ap');
    expect(n0.encryption, 'psk2');
    expect(n0.hidden, false);
    expect(n0.disabled, false);
    expect(n0.up, true);
    expect(n0.ifname, 'phy0-ap0');
    expect(n0.network, ['lan']);
    expect(n0.guest, false);
    expect(n0.stations, 3);
    expect(n0.macfilter, MacFilter.disable);
    expect(n0.maclistCount, 0);
    final n1 = w.networks[1];
    expect(n1.id, 'guest');
    expect(n1.radio, 'radio1');
    expect(n1.ssid, 'TestHome Guest');
    expect(n1.mode, 'ap');
    expect(n1.encryption, 'none');
    expect(n1.hidden, true);
    expect(n1.disabled, false);
    expect(n1.up, true);
    expect(n1.ifname, 'phy1-ap1');
    expect(n1.network, ['guest']);
    expect(n1.guest, true);
    expect(n1.stations, 1);
    expect(n1.macfilter, MacFilter.allow);
    expect(n1.maclistCount, 4);
    expect(n1.raw.containsKey('key'), false);
  });

  test('wifi junk', () {
    final w = WifiData.fromJson(data('wifi_junk'));
    expect(w.radios.length, 1);
    final r = w.radios[0];
    expect(r.id, 'radio0');
    expect(r.band, Band.unknown);
    expect(r.channel, 36);
    expect(r.autoChannel, true);
    expect(r.htmode, 'HE80');
    expect(r.txpower, 23.0);
    expect(r.country, 'US');
    expect(r.up, false);
    expect(r.disabled, true);
    expect(r.hwmodes, ['HE20', '5']);
    expect(r.channels, [36, 40]);
    expect(w.networks.length, 2);
    final n0 = w.networks[0];
    expect(n0.mode, '5');
    expect(n0.hidden, false);
    expect(n0.disabled, true);
    expect(n0.up, true);
    expect(n0.ifname, isNull);
    expect(n0.network, ['lan', '7']);
    expect(n0.guest, false);
    expect(n0.stations, 3);
    expect(n0.macfilter, MacFilter.unknown);
    expect(n0.maclistCount, 0);
    expect(n0.raw.containsKey('key'), false);
    expect(n0.raw['id'], 'default');
    final n1 = w.networks[1];
    expect(n1.hidden, isNull);
    expect(n1.network, isEmpty);
    expect(n1.guest, true);
    expect(n1.stations, isNull);
    expect(n1.macfilter, MacFilter.allow);
    expect(n1.maclistCount, 4);
  });

  test('wifi network never keeps key', () {
    final input = <String, Object?>{'id': 'x', 'key': 'secret123'};
    final n = WifiNetwork.fromJson(input);
    expect(n.raw.containsKey('key'), false);
    expect(n.raw['id'], 'x');
    expect(input.containsKey('key'), true);
  });

  test('wifi key', () {
    final k = WifiKey.fromJson(data('wifi_key'));
    expect(k.ssid, 'TestHome');
    expect(k.encryption, 'psk2');
    expect(k.key, 'testkey12345678');
    final j = WifiKey.fromJson(data('wifi_key_junk'));
    expect(j.ssid, 'TestHome');
    expect(j.encryption, 'psk2');
    expect(j.key, '12345');
  });

  test('empty', () {
    final w = WifiData.fromJson({});
    expect(w.radios, isEmpty);
    expect(w.networks, isEmpty);
    expect(WifiRadio.fromJson({}).band, Band.unknown);
    expect(WifiRadio.fromJson({}).hwmodes, isEmpty);
    expect(WifiRadio.fromJson({}).channels, isEmpty);
    expect(WifiNetwork.fromJson({}).macfilter, MacFilter.unknown);
    expect(WifiNetwork.fromJson({}).network, isEmpty);
    expect(WifiKey.fromJson({}).key, isNull);
  });
}
