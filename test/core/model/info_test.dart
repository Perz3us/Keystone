import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/info.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('good', () {
    final i = Info.fromJson(data('info'));
    expect(i.api, [1]);
    expect(i.methods, ['home', 'devices', 'wifi']);
    expect(i.release!.version, '1.2.3');
    expect(i.release!.revision, 'r12345');
    expect(i.release!.target, 'ath79/generic');
    expect(i.release!.distribution, 'OpenWrt');
    expect(i.board!.model, 'Test Router A1');
    expect(i.board!.name, 'Test Router');
    expect(i.board!.hostname, 'test-router');
    expect(i.board!.kernel, '6.6.42');
    expect(i.pkg, PkgEngine.opkg);
    expect(i.firewall, FirewallKind.fw4);
    expect(i.modem, ModemSource.fiveGModem);
    expect(i.modems.length, 2);
    expect(i.modems[0].id, 'modem0');
    expect(i.modems[0].label, 'Test cellular modem');
    expect(i.modems[1].id, 'modem1');
    expect(i.modems[1].label, 'Test spare modem');
    expect(i.ubus, ['uci', 'network', 'system']);
    expect(i.configs, ['network', 'firewall', 'dhcp']);
    expect(i.bins, ['ip', 'uci', 'ubus']);
    expect(i.subscribe, true);
    expect(i.raw['pkg'], 'opkg');
  });

  test('junk', () {
    final i = Info.fromJson(data('info_junk'));
    expect(i.api, [1, 2, 3]);
    expect(i.methods, ['home', '5']);
    expect(i.release!.version, '7');
    expect(i.release!.revision, isNull);
    expect(i.release!.target, isNull);
    expect(i.release!.distribution, isNull);
    expect(i.board, isNull);
    expect(i.pkg, PkgEngine.unknown);
    expect(i.firewall, FirewallKind.unknown);
    expect(i.modem, ModemSource.unknown);
    expect(i.modems.length, 1);
    expect(i.modems[0].id, 'modem0');
    expect(i.ubus, isEmpty);
    expect(i.configs, isEmpty);
    expect(i.bins, ['1', '2.5', 'uci']);
    expect(i.subscribe, true);
  });

  test('empty', () {
    final i = Info.fromJson({});
    expect(i.api, isEmpty);
    expect(i.methods, isEmpty);
    expect(i.release, isNull);
    expect(i.board, isNull);
    expect(i.pkg, PkgEngine.unknown);
    expect(i.firewall, FirewallKind.unknown);
    expect(i.modem, ModemSource.unknown);
    expect(i.modems, isEmpty);
    expect(i.ubus, isEmpty);
    expect(i.configs, isEmpty);
    expect(i.bins, isEmpty);
    expect(i.subscribe, isNull);
  });
}
