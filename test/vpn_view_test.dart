// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/modules/vpn_connectivity/screens/vpn_connectivity_screen.dart';
import 'package:keystone/modules/vpn_connectivity/vpn_models.dart';
import 'package:keystone/modules/vpn_connectivity/vpn_parse.dart';

List<VpnItem> items(
  Map<String, Object?> configs,
  Map<String, Object?> status, {
  List<Map<String, Object?>> interfaces = const [],
}) => vpnItems(
  parseVpn(
    ModuleData.fromJson({'id': 'vpn', 'configs': configs, 'status': status}),
    NetworkData.fromJson({'interfaces': interfaces}),
  ),
);

void main() {
  test('only what is set up is listed, in plain words', () {
    final list = items(
      {
        'openvpn': {
          'sample_client': {'.type': 'openvpn', 'enabled': '0'},
          'office': {'.type': 'openvpn', 'enabled': '1'},
        },
        'tailscale': {
          'settings': {'.type': 'settings'},
        },
      },
      {
        'wireguard': [
          {'interface': 'wg0', 'public_key': 'p1'},
        ],
        'openvpn': {'running': false},
        'tailscale': {
          'backend_state': 'Running',
          'host_name': 'Home',
          'ips': ['100.64.0.15', 'fd7a::1'],
          'peers': 4,
        },
      },
      interfaces: [
        {'name': 'wg0', 'proto': 'wireguard', 'up': true},
      ],
    );
    expect(list.map((i) => i.title), [
      'WireGuard · wg0',
      'OpenVPN · office',
      'Tailscale · Home',
    ]);
    expect(list[0].line, 'On · 1 peer');
    expect(list[0].on, isNull, reason: 'WireGuard opens its Network page');
    expect(list[1].line, 'On, not connected yet');
    expect(list[2].line, 'Connected · 100.64.0.15 · 4 devices');
  });

  test('Tailscale waiting for a sign-in says so', () {
    final list = items(
      {
        'tailscale': {
          'settings': {'.type': 'settings'},
        },
      },
      {
        'tailscale': {'backend_state': 'NeedsLogin'},
      },
    );
    expect(list.single.line, startsWith('Needs signing in'));
  });

  test('Cloudflare shows Up and NextDNS its profile', () {
    final list = items(
      {
        'nextdns': {
          'main': {
            '.type': 'nextdns',
            'enabled': '1',
            'profile': ['abc'],
          },
        },
        'cloudflared': {
          'main': {'.type': 'cloudflared', 'enabled': '1'},
        },
      },
      {
        'services': {'nextdns': true, 'cloudflared': true},
      },
    );
    expect(list.map((i) => (i.title, i.line)), [
      ('NextDNS', 'Filtering names · abc'),
      ('Cloudflare Tunnel', 'Up'),
    ]);
  });

  testWidgets('switches toggle; WireGuard opens', (tester) async {
    final toggled = <String>[];
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VpnView(
            items: const [
              VpnItem(
                kind: VpnKind.wireguard,
                id: 'wg0',
                title: 'WireGuard · wg0',
                line: 'On',
              ),
              VpnItem(
                kind: VpnKind.nextdns,
                id: 'nextdns',
                title: 'NextDNS',
                line: 'Off',
                on: false,
              ),
            ],
            onToggle: (i, on) => toggled.add('${i.id}:$on'),
            onOpen: (i) => opened.add(i.id),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.tap(find.text('WireGuard · wg0'));
    expect(toggled, ['nextdns:true']);
    expect(opened, ['wg0']);
  });

  testWidgets('nothing set up explains what would show', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VpnView(items: const [], onToggle: (_, _) {}, onOpen: (_) {}),
        ),
      ),
    );
    expect(find.textContaining('No other VPN is set up'), findsOneWidget);
  });
}
