// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';

void main() {
  test('host cleaning', () {
    expect(cleanHost('https://google.com'), 'google.com');
    expect(cleanHost('http://192.168.1.1'), '192.168.1.1');
    expect(cleanHost('http://[2001:db8::1]'), '2001:db8::1');
    expect(cleanHost('google.com/search?q=test'), 'google.com');
    expect(cleanHost('example.com?x=1'), 'example.com');
    expect(cleanHost('https://example.com/api/v1/test'), 'example.com');
    expect(cleanHost('google.com:443'), 'google.com');
    expect(cleanHost('192.168.1.1:8080'), '192.168.1.1');
    expect(cleanHost('[2606:4700:4700::1111]'), '2606:4700:4700::1111');
    expect(cleanHost('[2606:4700:4700::1111]:53'), '2606:4700:4700::1111');
    expect(cleanHost('2606:4700:4700::1111'), '2606:4700:4700::1111');
    expect(cleanHost('::1'), '::1');
    expect(cleanHost('   1.1.1.1   '), '1.1.1.1');
    expect(cleanHost('\tcloudflare.com\n'), 'cloudflare.com');
    expect(isV6('2606:4700::1111'), isTrue);
    expect(isV6('1.1.1.1'), isFalse);
    expect(isV6('::ffff:1.2.3.4'), isFalse);
  });

  group('ping', () {
    test('BusyBox output', () {
      final p = parsePing(
        '1.1.1.1',
        'PING 1.1.1.1 (1.1.1.1): 56 data bytes\n'
            '64 bytes from 1.1.1.1: seq=0 ttl=57 time=11.234 ms\n'
            '64 bytes from 1.1.1.1: seq=1 ttl=57 time=13.001 ms\n\n'
            '--- 1.1.1.1 ping statistics ---\n'
            '2 packets transmitted, 2 packets received, 0% packet loss\n'
            'round-trip min/avg/max = 11.234/12.117/13.001 ms\n',
        0,
      );
      expect((p.sent, p.received, p.avg, p.max), (2, 2, 12.117, 13.001));
      expect(p.success, isTrue);
      expect(p.error, isNull);
    });

    test('iputils output with partial loss', () {
      final p = parsePing(
        '8.8.8.8',
        'PING 8.8.8.8 (8.8.8.8) 56(84) bytes of data.\n'
            '64 bytes from 8.8.8.8: icmp_seq=1 ttl=117 time=20.5 ms\n'
            '64 bytes from 8.8.8.8: icmp_seq=3 ttl=117 time=22.1 ms\n\n'
            '--- 8.8.8.8 ping statistics ---\n'
            '5 packets transmitted, 2 received, 60% packet loss, time 4005ms\n'
            'rtt min/avg/max/mdev = 20.5/21.3/22.1/0.8 ms\n',
        0,
      );
      expect((p.sent, p.received, p.avg, p.max), (5, 2, 21.3, 22.1));
      expect(p.success, isTrue);
    });

    test('all lost has no error text', () {
      final p = parsePing(
        '10.9.9.9',
        '--- 10.9.9.9 ping statistics ---\n'
            '2 packets transmitted, 0 packets received, 100% packet loss\n',
        1,
      );
      expect((p.sent, p.received, p.success, p.error), (2, 0, false, null));
    });

    test('error-only output gives the last line', () {
      final p = parsePing(
        'nowhere.example',
        'ping: bad address\nping: bad address \'nowhere.example\'\n\n',
        1,
      );
      expect(p.received, 0);
      expect(p.error, "ping: bad address 'nowhere.example'");
      expect(parsePing('x', '', 1).error, isNull);
    });

    test('replies without a summary count as sent and received', () {
      final p = parsePing(
        '1.1.1.1',
        '64 bytes from 1.1.1.1: seq=0 ttl=57 time=10.0 ms\n'
            '64 bytes from 1.1.1.1: seq=1 ttl=57 time=20.0 ms\n',
        0,
      );
      expect((p.sent, p.received, p.avg, p.max), (2, 2, 15.0, 20.0));
    });
  });

  group('traceroute', () {
    test('names, bare addresses and timeouts', () {
      final r = parseTrace(
        '1.1.1.1',
        'traceroute to 1.1.1.1 (1.1.1.1), 15 hops max, 38 byte packets\n'
            ' 1  router.lan (192.168.1.1)  0.712 ms\n'
            ' 2  10.0.0.1  2.104 ms  3.5 ms\n'
            ' 3  *\n'
            ' 4  * * *\n'
            ' 5  edge.example  9.1 ms\n'
            ' 6  2001:db8::1  12.0 ms\n',
      );
      expect(r.error, isNull);
      expect(r.hops.map((h) => h.number), [1, 2, 3, 4, 5, 6]);
      expect((r.hops[0].host, r.hops[0].ip), ('router.lan', '192.168.1.1'));
      expect(r.hops[0].times, [0.712]);
      expect((r.hops[1].host, r.hops[1].ip), (null, '10.0.0.1'));
      expect(r.hops[1].times, [2.104, 3.5]);
      expect(r.hops[2].timeout, isTrue);
      expect(r.hops[3].timeout, isTrue);
      expect((r.hops[4].host, r.hops[4].ip), ('edge.example', null));
      expect(r.hops[5].ip, '2001:db8::1');
    });

    test('error output gives the last line', () {
      final r = parseTrace('x', 'traceroute: bad address \'x\'\n');
      expect(r.hops, isEmpty);
      expect(r.error, "traceroute: bad address 'x'");
      expect(parseTrace('x', '').error, isNull);
    });
  });

  group('nslookup', () {
    test('BusyBox form skips the server address', () {
      final r = parseLookup(
        'google.com',
        'Server:\t\t192.168.1.1\nAddress:\t192.168.1.1:53\n\n'
            'Non-authoritative answer:\nName:\tgoogle.com\n'
            'Address: 142.250.1.1\n\nName:\tgoogle.com\n'
            'Address: 2a00:1450::200e\n',
        0,
      );
      expect(r.server, '192.168.1.1');
      expect(r.v4, ['142.250.1.1']);
      expect(r.v6, ['2a00:1450::200e']);
      expect(r.addresses, ['142.250.1.1', '2a00:1450::200e']);
      expect(r.success, isTrue);
      expect(r.error, isNull);
    });

    test('bind form with #port and aliases', () {
      final r = parseLookup(
        'www.example.com',
        'Server:\t\t8.8.8.8\nAddress:\t8.8.8.8#53\n\n'
            'Non-authoritative answer:\n'
            'www.example.com\tcanonical name = example.com.\n'
            'Name:\texample.com\nAddress: 93.184.216.34#53\n'
            'Address: 93.184.216.34\n',
        0,
      );
      expect(r.server, '8.8.8.8');
      expect(r.aliases, ['example.com.']);
      expect(r.v4, ['93.184.216.34']);
    });

    test('old BusyBox numbered addresses use the fallback scan', () {
      final r = parseLookup(
        'example.com',
        'Server:    10.0.0.1\nAddress 1: 10.0.0.1 router.lan\n\n'
            'Address 1: 93.184.216.34 example.com\n'
            'Address 2: 2606:2800::1 example.com\n',
        0,
      );
      expect(r.v4, ['93.184.216.34']);
      expect(r.v6, ['2606:2800::1']);
    });

    test('an address with a failed AAAA and exit 1 still counts', () {
      final r = parseLookup(
        'openwrt.org',
        'Server:\t\t127.0.0.1\nAddress:\t127.0.0.1:53\n\n'
            'Non-authoritative answer:\nName:\topenwrt.org\n'
            'Address: 139.59.209.225\n\n'
            "*** Can't find openwrt.org: No answer\n",
        1,
      );
      expect(r.v4, ['139.59.209.225']);
      expect(r.success, isTrue);
      expect(r.error, isNull);
    });

    test('no records', () {
      final r = parseLookup(
        'nope.example',
        'Server:\t\t192.168.1.1\nAddress:\t192.168.1.1:53\n\n'
            "** server can't find nope.example: NXDOMAIN\n",
        1,
      );
      expect(r.addresses, isEmpty);
      expect(r.success, isFalse);
      expect(r.error, "** server can't find nope.example: NXDOMAIN");
      expect(parseLookup('x', '', 1).error, 'No DNS records found');
    });
  });

  test('route rows from the module', () {
    final rows = moduleRoutes(
      ModuleData.fromJson({
        'id': 'diagnostics',
        'status': {
          'routes': {
            'v4': [
              {
                'iface': 'wan',
                'destination': '0.0.0.0',
                'gateway': '192.168.0.1',
                'mask': '0.0.0.0',
              },
              {
                'iface': 'br-lan',
                'destination': '192.168.1.0',
                'gateway': '0.0.0.0',
                'mask': '255.255.255.0',
              },
              {
                'iface': 'wg0',
                'destination': '10.8.0.0',
                'gateway': '0.0.0.0',
                'mask': '255.255.0.0',
              },
            ],
          },
        },
      }),
    );
    expect(rows.map((r) => r.destination), [
      'default',
      '192.168.1.0/24',
      '10.8.0.0/16',
    ]);
    expect(rows.first.isDefault, isTrue);
    expect(rows.map((r) => r.gateway), ['192.168.0.1', null, null]);
    expect(rows.map((r) => r.iface), ['wan', 'br-lan', 'wg0']);
    expect(moduleRoutes(null), isEmpty);
  });

  test('ip route rows keep every table but the kernel local one', () {
    final rows = ipRoutes(
      'default via 192.168.0.1 dev wan proto static metric 10\n'
      '192.168.1.0/24 dev br-lan proto kernel scope link src 192.168.1.1\n'
      'default via 10.8.0.1 dev wg0 table 100\n'
      'unreachable 10.66.0.0/16 table vpn\n'
      'local 127.0.0.1 dev lo table local proto kernel scope host\n'
      'broadcast 192.168.1.255 dev br-lan table local proto kernel\n',
    );
    expect(rows.map((r) => (r.destination, r.gateway, r.iface, r.table)), [
      ('default', '192.168.0.1', 'wan', 'main'),
      ('192.168.1.0/24', null, 'br-lan', 'main'),
      ('default', '10.8.0.1', 'wg0', '100'),
      ('10.66.0.0/16', null, null, 'vpn'),
    ]);
  });
}
