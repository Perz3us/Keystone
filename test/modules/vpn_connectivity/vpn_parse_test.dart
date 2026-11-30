// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/modules/vpn_connectivity/vpn_parse.dart';

ModuleData _m(Map<String, Object?> configs, [Map<String, Object?>? status]) =>
    ModuleData.fromJson({
      'id': 'vpn',
      'configs': configs,
      'status': status ?? const {},
    });

void main() {
  test('odd shapes from old firmware read as nothing, never a crash', () {
    final d = parseVpn(
      _m(
        {
          'openvpn': {
            'x': {'.type': 'openvpn', 'enabled': 7},
          },
          'nextdns': 'bad',
        },
        {
          'wireguard': 'bad',
          'openvpn': ['bad'],
          'tailscale': 3,
          'services': 'bad',
        },
      ),
      null,
    );
    expect(d.wireguard, isEmpty);
    expect(d.openvpn.single.name, 'x');
    expect(d.tailscale.configured, isFalse);
    expect(d.nextdns.configured, isFalse);
    expect(parseVpn(null, null).openvpn, isEmpty);
  });

  test('OpenVPN running comes from procd instances when given', () {
    final d = parseVpn(
      _m(
        {
          'openvpn': {
            'a': {'.type': 'openvpn', 'enabled': '1'},
            'b': {'.type': 'openvpn', 'enabled': '1'},
            'c': {'.type': 'openvpn', 'disabled': '1'},
          },
        },
        {
          'openvpn': {
            'running': true,
            'instances': ['b'],
          },
        },
      ),
      null,
    );
    expect(d.openvpn.map((o) => (o.name, o.enabled, o.running)), [
      ('a', true, false),
      ('b', true, true),
      ('c', false, false),
    ]);
  });

  test('without instances, an enabled client runs when the service does', () {
    final d = parseVpn(
      _m(
        {
          'openvpn': {
            'a': {'.type': 'openvpn', 'enabled': '1'},
          },
        },
        {
          'openvpn': {'running': true},
        },
      ),
      null,
    );
    expect(d.openvpn.single.running, isTrue);
  });

  test('configs read separately fill in what the module left out', () {
    final m = _m({});
    expect(missingConfigs(m), ['nextdns', 'cloudflared']);
    final d = parseVpn(m, null, {
      'nextdns': {
        'main': UciSection.fromJson({'.type': 'nextdns', 'enabled': '0'}),
      },
    });
    expect(d.nextdns.configured, isTrue);
    expect(d.nextdns.enabled, isFalse);
    expect(d.nextdns.section, 'main');
  });
}
