import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/screens/network/network_screen.dart';

NetInterface _i(
  String name,
  String proto, {
  bool up = true,
  String? ip,
  String? gw,
}) => NetInterface.fromJson({
  'name': name,
  'up': up,
  'proto': proto,
  'uptime': up ? 7200 : 0,
  'device': 'eth0',
  'ipv4': [?ip],
  'gateway': gw,
  'rx': 2000000000,
  'tx': 300000000,
});

Widget _app(Widget w) => MaterialApp(theme: keystoneLight(), home: w);

void main() {
  test('connections in plain words', () {
    expect(connectionName('wan', 'dhcp'), 'Internet');
    expect(connectionName('lan', 'static'), 'Home network');
    expect(connectionName('modem', 'qmiraw'), 'Mobile internet');
    expect(connectionName('modem6', 'dhcpv6'), 'Mobile internet, IPv6');
    expect(connectionName('wg0', 'wireguard'), 'VPN · wg0');
    expect(connectionName('iot', 'static'), 'iot');
    expect(connectionName('openvpn', 'none'), 'VPN · openvpn');
    expect(protocolWords('pppoe'), 'Dial-up login (PPPoE)');
  });

  test('reads the dump: drops loopback, puts the internet first', () {
    final list = readConnections(
      NetworkData.fromJson({
        'interfaces': [
          {'name': 'loopback', 'up': true, 'proto': 'static'},
          {'name': 'lan', 'up': true, 'proto': 'static'},
          {'name': 'wan', 'up': false, 'proto': 'dhcp'},
          {'name': 'modem', 'up': true, 'proto': 'qmiraw'},
        ],
      }),
    );
    expect([for (final i in list) i.name], ['modem', 'lan', 'wan']);
  });

  testWidgets('the list opens each connection', (t) async {
    final opened = <String>[];
    var addresses = 0;
    await t.pumpWidget(
      _app(
        NetworkView(
          connections: [
            _i('modem', 'qmiraw', ip: '10.55.85.5'),
            _i('wan', 'dhcp', up: false),
          ],
          onOpen: (i) => opened.add(i.label),
          onAddresses: () => addresses++,
        ),
      ),
    );
    expect(find.text('Up 2 hours · 10.55.85.5'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await t.tap(find.text('Mobile internet'));
    await t.tap(find.text('Addresses and DNS'));
    expect(opened, ['modem']);
    expect(addresses, 1);
  });

  test('address, mask, gateway and IPv6 read from the core reply', () {
    final i = NetInterface.fromJson({
      'name': 'wan',
      'ipv4': ['10.0.0.2/24'],
      'ipv6': ['fd00::2/64'],
      'gateway': '0.0.0.0',
    });
    expect(i.address, '10.0.0.2');
    expect(i.netmask, '24');
    expect(i.via, isNull);
    expect(i.v6, ['fd00::2']);
    expect(i.port, 'N/A');
    expect(i.protocol, 'N/A');
  });

  testWidgets('turning off the one Keystone uses warns first', (t) async {
    final calls = <bool>[];
    await t.pumpWidget(
      _app(
        ConnectionView(
          connection: _i('lan', 'static', ip: '192.168.1.1'),
          signsInThrough: true,
          onSwitch: calls.add,
        ),
      ),
    );
    expect(find.text('Fixed address'), findsOneWidget);
    expect(find.text('2.0 GB down · 300 MB up'), findsOneWidget);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(find.textContaining('cuts this app off'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await t.pumpAndSettle();
    expect(calls, [false]);
  });
}
