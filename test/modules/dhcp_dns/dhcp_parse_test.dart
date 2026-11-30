// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_models.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_parse.dart';

ModuleData _dhcp(Map<String, Object?> dhcp) => ModuleData.fromJson({
  'id': 'services',
  'configs': {'dhcp': dhcp},
});

Device _dev(String mac, {String? ip, bool online = true, int? expires}) =>
    Device.fromJson({
      'mac': mac,
      'ipv4': ?ip,
      'online': online,
      'hostname': 'h-$mac',
      if (expires != null) 'lease': {'expires': expires},
    });

void main() {
  test('dnsmasq options and their defaults', () {
    final d = parseDns(
      _dhcp({
        'x': {
          '.type': 'dnsmasq',
          'server': ['1.1.1.1', '8.8.8.8'],
          'domain': 'home',
          'rebind_protection': '1',
          'doh_backup_server': 'https://dns.google/dns-query',
        },
      }),
    );
    expect(d.servers, ['1.1.1.1', '8.8.8.8']);
    expect(d.domain, 'home');
    expect(d.rebind, isTrue);
    expect(d.dohBackup, ['https://dns.google/dns-query']);
    final empty = parseDns(
      _dhcp({
        'x': {'.type': 'dnsmasq'},
      }),
    );
    expect(empty.domain, 'lan');
    expect(empty.rebind, isFalse);
    expect(parseDns(null).servers, isEmpty);
  });

  test('host sections: string, list, spaces, dashes, IPv6 or DUID only', () {
    final f = parseFixed(
      _dhcp({
        'a': {
          '.type': 'host',
          'mac': 'aa:bb:cc:dd:ee:01',
          'ip': '192.168.1.5',
          'name': 'nas',
        },
        'b': {
          '.type': 'host',
          'mac': ['aa:bb:cc:dd:ee:02', 'aa:bb:cc:dd:ee:03'],
          'ip': '192.168.1.6',
        },
        'c': {
          '.type': 'host',
          'mac': 'aa:bb:cc:dd:ee:04 aa:bb:cc:dd:ee:05',
          'ip': '192.168.1.7',
        },
        'd': {'.type': 'host', 'mac': 'AA-BB-CC-DD-EE-06', 'ip': '192.168.1.8'},
        'e': {'.type': 'host', 'mac': 'aa:bb:cc:dd:ee:07'},
        'f': {'.type': 'host', 'mac': 'aa:bb:cc:dd:ee:08', 'duid': '0001'},
        'g': {'.type': 'host', 'mac': 'nonsense', 'ip': '192.168.1.9'},
        'h': {'.type': 'domain', 'name': 'x'},
      }),
    );
    expect(f.map((e) => e.section), ['a', 'b', 'c', 'd', 'f']);
    expect(f[1].macs, hasLength(2));
    expect(f[2].macs, hasLength(2));
    expect(f[3].mac, 'AA-BB-CC-DD-EE-06');
    expect(fixedMacs(f), contains('AA:BB:CC:DD:EE:06'));
    expect(f.first.name, 'nas');
  });

  test(
    'given out now: real time left, online only, fixed MACs dropped, numeric order',
    () {
      const now = 1000000;
      final fixed = [
        const FixedAddress(
          section: 'a',
          macs: ['aa:bb:cc:dd:ee:09'],
          ip: '192.168.1.9',
        ),
      ];
      final given = parseGiven(
        [
          _dev('aa:bb:cc:dd:ee:01', ip: '192.168.1.10', expires: now + 3600),
          _dev('aa:bb:cc:dd:ee:02', ip: '192.168.1.2', expires: now - 5),
          _dev(
            'aa:bb:cc:dd:ee:03',
            ip: '192.168.1.3',
            expires: now + 60,
            online: false,
          ),
          _dev('aa:bb:cc:dd:ee:04', ip: '192.168.1.4'),
          _dev('aa:bb:cc:dd:ee:05'),
          _dev('aa:bb:cc:dd:ee:06', expires: now + 120),
          _dev('aa:bb:cc:dd:ee:09', ip: '192.168.1.9', expires: now + 60),
        ],
        fixed,
        now,
      );
      expect(given.map((g) => g.ip), [
        '192.168.1.2',
        '192.168.1.4',
        '192.168.1.10',
        '',
      ]);
      expect(endsWords(given[0].secondsLeft), 'Ends in 1 min');
      expect(endsWords(given[1].secondsLeft), 'Fixed');
      expect(endsWords(given[2].secondsLeft), 'Ends in 1 h 0 min');
      expect(given[3].mac, 'AA:BB:CC:DD:EE:06');
    },
  );

  test('ends words at the edges', () {
    expect(endsWords(1), 'Ends in 1 min');
    expect(endsWords(59), 'Ends in 1 min');
    expect(endsWords(60), 'Ends in 1 min');
    expect(endsWords(3599), 'Ends in 60 min');
    expect(endsWords(3600), 'Ends in 1 h 0 min');
    expect(endsWords(86399), 'Ends in 23 h 59 min');
    expect(endsWords(86400), 'Ends in 1 d 0 h');
    expect(endsWords(null), 'Fixed');
  });

  test('subnets come from the dhcp pools and the interface address', () {
    final s = parseSubnets(
      _dhcp({
        'lan': {
          '.type': 'dhcp',
          'interface': 'lan',
          'start': '50',
          'limit': '20',
        },
        'wan': {'.type': 'dhcp', 'interface': 'wan', 'ignore': '1'},
      }),
      NetworkData.fromJson({
        'interfaces': [
          {
            'name': 'lan',
            'ipv4': ['192.168.8.1/24'],
          },
        ],
      }),
    );
    expect(s.single.gateway, '192.168.8.1');
    expect(s.single.start, 50);
    expect(s.single.contains('192.168.8.77'), isTrue);
    expect(s.single.contains('192.168.9.77'), isFalse);
  });

  test(
    'agent replies without the encrypted DNS configs are listed for one read each',
    () {
      final all = ModuleData.fromJson({
        'id': 'services',
        'configs': {for (final c in doConfigs) c: <String, Object?>{}},
      });
      expect(missingDoConfigs(all), isEmpty);
      expect(missingDoConfigs(_dhcp({})), doConfigs);
      expect(missingDoConfigs(null), isEmpty);
    },
  );
}
