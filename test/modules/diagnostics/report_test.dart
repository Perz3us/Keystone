// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/modules/diagnostics/report.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';

import 'fakes.dart';

final _now = DateTime.utc(2026, 5, 4, 3, 2, 1);

const _router = {
  'board': {'model': 'Test Router A1', 'kernel': '6.6.42', 'system': 'ARMv8'},
  'release': {'version': '24.10.0', 'target': 'mediatek/filogic'},
  'hostname': 'home-router',
  'uptime': 90061,
  'load': [0.25, 0.5, 0.755],
  'mem': {'total': 104857600, 'available': 52428800, 'used': 10},
  'temps': [
    {'name': 'cpu', 'celsius': 45.5},
    {'name': 'wifi', 'celsius': 50},
  ],
};

void main() {
  group('masking', () {
    test('private and special addresses stay', () {
      for (final ip in [
        '',
        'default',
        '0.0.0.0',
        '0.0.0.0/0',
        '*',
        '-',
        '127.0.0.1',
        '::1',
        '10.1.2.3',
        '192.168.1.1',
        '172.16.0.1',
        '172.31.255.1',
        '100.64.0.1',
        '100.127.1.1',
        '169.254.1.1',
        '224.0.0.1',
        '239.255.255.250',
        '255.255.255.255',
        '1.1.1.1',
        '1.0.0.1',
        '8.8.8.8',
        '8.8.4.4',
        '9.9.9.9',
        '149.112.112.112',
        '208.67.222.222',
        '208.67.220.220',
        '192.168.1.0/24',
      ]) {
        expect(maskIp(ip), ip, reason: ip);
      }
    });

    test('public addresses are hidden', () {
      expect(maskIp('203.0.113.45'), '203.0.xxx.xxx');
      expect(maskIp('172.32.0.1'), '172.32.xxx.xxx');
      expect(maskIp('100.128.0.1'), '100.128.xxx.xxx');
      expect(maskIp('203.0.113.0/24'), '203.0.xxx.xxx/24');
      expect(
        maskIp('2001:db8:85a3::8a2e:370:7334'),
        '2001:db8:xxxx:xxxx::xxxx',
      );
      expect(maskIp('fe80::1'), '[REDACTED_IP]');
      expect(maskIp('Point-to-Point (wan)'), '[REDACTED_IP]');
      expect(maskMac('aa:bb:cc:dd:ee:ff'), 'aa:bb:cc:xx:xx:xx');
      expect(maskMac('AA-BB-CC-DD-EE-FF'), 'AA:BB:CC:xx:xx:xx');
      expect(maskMac('aa:bb'), '[REDACTED_MAC]');
    });

    test('free text: MACs first, then dotted quads', () {
      expect(
        redactText(
          'dhcp from 203.0.113.9 mac aa:bb:cc:dd:ee:ff to 192.168.1.5',
        ),
        'dhcp from 203.0.xxx.xxx mac aa:bb:cc:xx:xx:xx to 192.168.1.5',
      );
    });
  });

  group('reachability', () {
    Future<String> message(FakeSource source) async =>
        (await reachability(Tools(source))).message;

    Object? answer(
      String tool,
      String host,
      int? count, {
      bool gateway = true,
      bool public = true,
      bool names = true,
    }) {
      if (tool == 'nslookup') {
        return names ? healthyDiag(tool, host, count) : ('', 1);
      }
      final ok = host.startsWith('192.168.') || host.startsWith('10.')
          ? gateway
          : public;
      return ok ? healthyDiag(tool, host, count) : (pingLost(host), 1);
    }

    test('every branch', () async {
      expect(await message(FakeSource()), 'Connected to the internet');
      expect(
        await message(
          FakeSource(diag: (t, h, n) => answer(t, h, n, gateway: false)),
        ),
        "Connected to the internet (provider doesn't answer pings)",
      );
      expect(
        await message(
          FakeSource(diag: (t, h, n) => answer(t, h, n, public: false)),
        ),
        'Connected to the internet (pings are blocked)',
      );
      expect(
        await message(
          FakeSource(diag: (t, h, n) => answer(t, h, n, names: false)),
        ),
        "The internet answers, but website names don't work",
      );
      expect(
        await message(
          FakeSource(
            diag: (t, h, n) => answer(t, h, n, public: false, names: false),
          ),
        ),
        "192.168.10.1 answers, but the internet doesn't",
      );
      expect(
        await message(
          FakeSource(
            diag: (t, h, n) =>
                answer(t, h, n, gateway: false, public: false, names: false),
          ),
        ),
        'Neither your provider nor the internet answers',
      );
      expect(
        await message(
          FakeSource(
            interfaces: [lanIface],
            diagnostics: diagnosticsStatus(routes: []),
            diag: (t, h, n) => CoreError.timeout(),
          ),
        ),
        'No internet connection found',
      );
    });

    test('point-to-point and AP mode', () async {
      final ppp = await reachability(
        Tools(
          FakeSource(
            interfaces: [
              wanIface(proto: 'pppoe', gateway: null, name: 'pppoe-wan'),
            ],
            diagnostics: diagnosticsStatus(
              routes: [
                defaultRoute(iface: 'pppoe-wan')..['gateway'] = '0.0.0.0',
              ],
            ),
          ),
        ),
      );
      expect(ppp.gateway, 'Point-to-Point (pppoe-wan)');
      expect(
        ppp.message,
        'Connected to the internet via Point-to-Point (pppoe-wan)',
      );
      final ap = await reachability(
        Tools(
          FakeSource(
            interfaces: [lanIface],
            diagnostics: diagnosticsStatus(
              routes: [defaultRoute(gateway: '192.168.1.254', iface: 'br-lan')],
            ),
          ),
        ),
      );
      expect((ap.wanName, ap.gateway), ('br-lan (AP mode)', '192.168.1.254'));
    });

    test('public falls back to IPv6, names try three domains', () async {
      final source = FakeSource(
        diag: (t, h, n) => t == 'ping' && !h.startsWith('192.')
            ? (pingLost(h), 1)
            : t == 'nslookup' && h != 'cloudflare.com'
            ? ('', 1)
            : healthyDiag(t, h, n),
      );
      final r = await reachability(Tools(source));
      expect((r.publicOk, r.namesOk), (true, true));
      expect(
        source.diags.map((d) => '${d.$1} ${d.$2}'),
        containsAll([
          'ping6 2606:4700:4700::1111',
          'nslookup openwrt.org',
          'nslookup google.com',
          'nslookup cloudflare.com',
        ]),
      );
    });
  });

  test('the full report', () async {
    final source = FakeSource(
      status: Map.of(_router),
      logs: {
        'system': [
          'dhcp ack 192.168.1.20 aa:bb:cc:dd:ee:ff',
          'wan up 203.0.113.9',
        ],
        'kernel': ['eth0: link up'],
      },
    );
    final text = await buildReport(
      tools: Tools(source),
      tables: Future.value(
        const NetTables(
          routes: [
            RouteRow(
              'default',
              gateway: '203.0.113.1',
              iface: 'wan',
              table: 'main',
            ),
            RouteRow('192.168.1.0/24', iface: 'br-lan'),
          ],
          neighbours: [
            NeighbourRow(
              '192.168.1.20',
              mac: 'aa:bb:cc:dd:ee:ff',
              iface: 'br-lan',
              state: 'reachable',
            ),
            NeighbourRow('203.0.113.1'),
          ],
          conntrack: Conntrack(812, 16384),
        ),
      ),
      host: '192.168.1.1',
      now: _now,
    );
    expect(text, '''# Router report
Generated: 2026-05-04T03:02:01.000Z (UTC)
Public IPs and MACs: hidden

## Router
- **Hostname**: home-router
- **Hardware Model**: Test Router A1
- **Architecture / Target**: ARMv8 / mediatek/filogic
- **Firmware / Release**: 24.10.0
- **Kernel Version**: 6.6.42
- **System Uptime**: 1d 1h 1m
- **Load Average**: 0.25, 0.50, 0.76
- **Memory**: 50.0 MB / 100.0 MB used (50%)
- **Temperature**: cpu: 45.5°C, wifi: 50.0°C
- **Storage**: Standard OpenWrt rootfs & overlay mounted

## Internet
- **Status**: Connected to the internet
- **WAN Interface**: wan
- **WAN IP**: 192.168.10.2
- **Default Gateway**: 192.168.10.1 (Reachable: Yes, 12.3 ms)
- **Public DNS (1.1.1.1)**: Reachable: Yes, 12.3 ms
- **DNS Resolution**: works

### Network Interfaces
```
WAN: wan (IP: 192.168.10.2)
LAN: br-lan (192.168.1.1)
```

## Routes
| Destination | Gateway | Interface | Table |
| :--- | :--- | :--- | :--- |
| default | 203.0.xxx.xxx | wan | main |
| 192.168.1.0/24 | - | br-lan | main |

## Neighbors and connections
- **NAT Connections**: 812 / 16384 (5.0%)
| IP Address | MAC Address | Interface | State |
| :--- | :--- | :--- | :--- |
| 192.168.1.20 | aa:bb:cc:xx:xx:xx | br-lan | REACHABLE |
| 203.0.xxx.xxx | - | - |  |

## System log
```
test: dhcp ack 192.168.1.20 aa:bb:cc:xx:xx:xx
test: wan up 203.0.xxx.xxx
```

## Kernel log
```
test: eth0: link up
```
''');
    expect(
      source.calls,
      containsAll(['router', 'module logs system', 'module logs kernel']),
    );
  });

  test('an empty reply set uses every fallback text', () async {
    final source =
        FakeSource(interfaces: null, diag: (t, h, n) => CoreError.timeout())
          ..interfaces = null
          ..diagnostics = null
          ..firewall = null;
    final text = await buildReport(
      tools: Tools(source),
      tables: Future<NetTables?>.error(CoreError.timeout()),
      host: '10.0.0.1',
      now: _now,
    );
    expect(text, '''# Router report
Generated: 2026-05-04T03:02:01.000Z (UTC)
Public IPs and MACs: hidden

## Router
- **Hostname**: 10.0.0.1
- **Hardware Model**: OpenWrt Device
- **Architecture / Target**: Unknown / Unknown
- **Firmware / Release**: Unknown
- **Kernel Version**: Unknown
- **System Uptime**: Unknown
- **Load Average**: Unknown
- **Memory**: Unknown
- **Storage**: Standard OpenWrt rootfs & overlay mounted

## Internet
- **Status**: No internet connection found
- **WAN Interface**: N/A
- **WAN IP**: N/A
- **Default Gateway**: N/A (Reachable: No)
- **Public DNS (1.1.1.1)**: Reachable: No
- **DNS Resolution**: failed

### Network Interfaces
```
WAN: Not configured or disconnected
LAN: br-lan (10.0.0.1)
```

## Routes
_No routing entries found._

## Neighbors and connections
_No ARP neighbor entries found._

## System log
```
No recent syslog entries.
```

## Kernel log
```
No recent kernel messages.
```
''');
  });
}
