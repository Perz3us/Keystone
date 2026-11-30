import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/network.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('good', () {
    final n = NetworkData.fromJson(data('network'));
    expect(n.interfaces.length, 2);
    final w = n.interfaces[0];
    expect(w.name, 'wan');
    expect(w.proto, 'dhcp');
    expect(w.up, true);
    expect(w.device, 'eth0.2');
    expect(w.ipv4, ['192.168.10.2']);
    expect(w.ipv6, ['fd00::2']);
    expect(w.gateway, '192.168.10.1');
    expect(w.dns, ['192.168.10.1']);
    expect(w.uptime, 3600);
    expect(w.rx, 123456789);
    expect(w.tx, 9876543);
    expect(w.wan, true);
    expect(w.kind, IfaceKind.wan);
    expect(w.ports.length, 1);
    expect(w.ports[0].name, 'eth0');
    expect(w.ports[0].up, true);
    expect(w.ports[0].speed, 1000);
    expect(w.ports[0].duplex, Duplex.full);
    final l = n.interfaces[1];
    expect(l.name, 'lan');
    expect(l.proto, 'static');
    expect(l.up, true);
    expect(l.device, 'br-lan');
    expect(l.ipv4, ['192.168.1.1']);
    expect(l.ipv6, isEmpty);
    expect(l.gateway, '');
    expect(l.dns, ['192.168.1.1']);
    expect(l.uptime, 86400);
    expect(l.rx, 987654321);
    expect(l.tx, 123456789);
    expect(l.wan, false);
    expect(l.kind, IfaceKind.lan);
    expect(l.ports.length, 2);
    expect(l.ports[0].name, 'eth1');
    expect(l.ports[0].up, true);
    expect(l.ports[0].speed, 100);
    expect(l.ports[0].duplex, Duplex.half);
    expect(l.ports[1].name, 'eth2');
    expect(l.ports[1].up, false);
    expect(l.ports[1].speed, 0);
    expect(l.ports[1].duplex, Duplex.full);
  });

  test('junk', () {
    final n = NetworkData.fromJson(data('network_junk'));
    expect(n.interfaces.length, 1);
    final w = n.interfaces[0];
    expect(w.name, 'wan');
    expect(w.proto, 'dhcp');
    expect(w.up, true);
    expect(w.device, 'eth0.2');
    expect(w.ipv4, ['192.168.10.2', '5']);
    expect(w.ipv6, isEmpty);
    expect(w.dns, isEmpty);
    expect(w.gateway, isNull);
    expect(w.uptime, 3600);
    expect(w.rx, 123456789);
    expect(w.tx, 9876543);
    expect(w.wan, false);
    expect(w.kind, IfaceKind.unknown);
    expect(w.ports.length, 1);
    expect(w.ports[0].name, 'eth0');
    expect(w.ports[0].up, true);
    expect(w.ports[0].speed, 1000);
    expect(w.ports[0].duplex, Duplex.unknown);
  });

  test('empty', () {
    expect(NetworkData.fromJson({}).interfaces, isEmpty);
    final i = NetInterface.fromJson({});
    expect(i.kind, IfaceKind.unknown);
    expect(i.ipv4, isEmpty);
    expect(i.ipv6, isEmpty);
    expect(i.dns, isEmpty);
    expect(i.ports, isEmpty);
    expect(NetPort.fromJson({}).duplex, Duplex.unknown);
  });
}
