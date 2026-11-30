import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/modules/firewall_security/firewall_checks.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';

import 'support.dart';

FirewallConfig cfg(Map<String, Map<String, Object?>> s, {String? backend}) =>
    FirewallConfig.from(moduleOf(s, backend: backend ?? 'fw4'));

Map<String, Map<String, Object?>> base({
  List<Map<String, Map<String, Object?>>> more = const [],
  String wanForward = 'REJECT',
}) {
  final s = <String, Map<String, Object?>>{
    'd': sec('defaults', 'd', 0, {'forward': 'REJECT'}),
    'lan': sec('zone', 'lan', 1, {'name': 'lan', 'network': 'lan'}),
    'wan': sec('zone', 'wan', 2, {
      'name': 'wan',
      'forward': wanForward,
      'masq': '1',
    }),
    'f': sec('forwarding', 'f', 3, {'src': 'lan', 'dest': 'wan'}),
  };
  for (final m in more) {
    s.addAll(m);
  }
  return s;
}

void main() {
  group('ports', () {
    test('valid specs', () {
      expect(portsOf('80'), [(80, 80)]);
      expect(portsOf('80, 443'), [(80, 80), (443, 443)]);
      expect(portsOf('8000-8010'), [(8000, 8010)]);
      expect(portsOf('8000:8010'), [(8000, 8010)]);
      expect(portsOf(''), [(1, 65535)]);
      expect(portsOf('any'), [(1, 65535)]);
      expect(portsOf('*'), [(1, 65535)]);
    });

    test('bad specs give an empty list', () {
      for (final bad in ['0', '65536', '90-80', 'abc', '80,', '1-2-3']) {
        expect(portsOf(bad), isEmpty, reason: bad);
        expect(validPorts(bad), isFalse);
      }
    });

    test('overlap', () {
      expect(portsOverlap('80,443', '443'), isTrue);
      expect(portsOverlap('8000-8010', '8005'), isTrue);
      expect(portsOverlap('80', '8080'), isFalse);
      expect(portsOverlap('', '22'), isTrue);
      expect(portsOverlap('bad', '22'), isFalse);
    });
  });

  group('addresses', () {
    test('ipv4', () {
      expect(isIpv4('192.168.1.1'), isTrue);
      expect(isIpv4('256.1.1.1'), isFalse);
      expect(isIpv4('1.2.3'), isFalse);
      expect(isIpv4('1.2.3.4/24'), isFalse);
    });

    test('ipv6 including compression and v4 tail', () {
      expect(isIpv6('2001:db8::1'), isTrue);
      expect(isIpv6('::'), isTrue);
      expect(isIpv6('::1'), isTrue);
      expect(isIpv6('::ffff:192.0.2.1'), isTrue);
      expect(isIpv6('1:2:3:4:5:6:7:8'), isTrue);
      expect(isIpv6('1:2:3:4:5:6:7'), isFalse);
      expect(isIpv6('1::2::3'), isFalse);
      expect(isIpv6('12345::1'), isFalse);
      expect(isIpv6('::ffff:1.2.3'), isFalse);
    });

    test('cidr bounds', () {
      expect(isIpOrCidr('10.0.0.0/8'), isTrue);
      expect(isIpOrCidr('10.0.0.0/33'), isFalse);
      expect(isIpOrCidr('2001:db8::/32'), isTrue);
      expect(isIpOrCidr('2001:db8::/129'), isFalse);
      expect(isIpOrCidr('nope'), isFalse);
    });

    test('overlap', () {
      expect(addressesOverlap('10.0.0.0/8', '10.1.2.3'), isTrue);
      expect(addressesOverlap('10.0.0.0/24', '10.0.1.0/24'), isFalse);
      expect(addressesOverlap('192.168.0.0/16', '192.168.1.0/24'), isTrue);
      expect(addressesOverlap('2001:db8::/32', '2001:db8:1::5'), isTrue);
      expect(addressesOverlap('2001:db8::/32', '2001:db9::1'), isFalse);
      expect(
        addressesOverlap('::ffff:10.0.0.1', '::ffff:10.0.0.0/120'),
        isTrue,
      );
      expect(addressesOverlap('10.0.0.1', '2001:db8::1'), isFalse);
      expect(addressesOverlap('', '10.0.0.1'), isTrue);
      expect(addressesOverlap('any', '2001:db8::1'), isTrue);
      expect(addressesOverlap('*', ''), isTrue);
    });

    test('an explicit family narrows everything', () {
      expect(addressesOverlap('', '2001:db8::1', familyA: 'ipv4'), isFalse);
      expect(addressesOverlap('', '10.0.0.1', familyA: 'ipv4'), isTrue);
      expect(addressesOverlap('10.0.0.1', '', familyB: 'ipv6'), isFalse);
    });
  });

  group('protocols and families', () {
    test('overlap', () {
      expect(protosOverlap('', 'tcp'), isTrue);
      expect(protosOverlap('all', 'icmp'), isTrue);
      expect(protosOverlap('tcp udp', 'udp'), isTrue);
      expect(protosOverlap('tcpudp', 'udp'), isTrue);
      expect(protosOverlap('tcp_udp', 'tcp'), isTrue);
      expect(protosOverlap('tcp/udp', 'udp'), isTrue);
      expect(protosOverlap('tcp+udp', 'icmp'), isFalse);
      expect(protosOverlap('tcp', 'udp'), isFalse);
      expect(protosOverlap('icmpv6', 'icmp'), isTrue);
      expect(protosOverlap('gre', 'tcp'), isFalse);
      expect(protosOverlap('gre', 'any'), isTrue);
    });

    test('families', () {
      expect(familiesOverlap('any', 'ipv6'), isTrue);
      expect(familiesOverlap('', 'ipv4'), isTrue);
      expect(familiesOverlap('ipv4', 'ip4'), isTrue);
      expect(familiesOverlap('4', 'ipv4'), isTrue);
      expect(familiesOverlap('ipv4', 'ipv6'), isFalse);
      expect(familiesOverlap('ip6', '4'), isFalse);
    });

    test('the choice shown in a form', () {
      expect(protoChoice('tcpudp'), 'tcp udp');
      expect(protoChoice('tcp'), 'tcp');
      expect(protoChoice('icmpv6'), 'icmp');
      expect(protoChoice(''), 'any');
      expect(protoChoice('gre'), 'any');
    });
  });

  group('forward conflict', () {
    const existing = PortForward(
      section: 'a',
      name: 'Web',
      srcPort: '80',
      destIp: '192.168.1.5',
    );

    PortForward cand({
      String section = '',
      String src = 'wan',
      String dest = 'lan',
      String port = '80',
      String proto = 'tcp',
      String family = 'any',
      String srcIp = '',
    }) => PortForward(
      section: section,
      src: src,
      dest: dest,
      srcPort: port,
      proto: proto,
      family: family,
      srcIp: srcIp,
    );

    test('overlap is a conflict with a readable reason', () {
      final c = cand();
      expect(conflictingForward(c, [existing]), same(existing));
      expect(
        conflictReason(c, existing),
        'External port 80 (TCP) in zone "wan" conflicts with existing rule '
        '"Web".',
      );
    });

    test('disjoint ports and protocols are fine', () {
      expect(conflictingForward(cand(port: '8080'), [existing]), isNull);
      expect(conflictingForward(cand(proto: 'udp'), [existing]), isNull);
    });

    test('disabled, itself, other zone, other family, other sources', () {
      const off = PortForward(section: 'b', srcPort: '80', enabled: false);
      expect(conflictingForward(cand(), [off]), isNull);
      expect(conflictingForward(cand(section: 'a'), [existing]), isNull);
      expect(conflictingForward(cand(src: 'guest'), [existing]), isNull);
      const v6 = PortForward(section: 'c', srcPort: '80', family: 'ipv6');
      expect(conflictingForward(cand(family: 'ipv4'), [v6]), isNull);
      const from = PortForward(
        section: 'd',
        srcPort: '80',
        srcIp: '203.0.113.0/24',
      );
      expect(conflictingForward(cand(srcIp: '198.51.100.1'), [from]), isNull);
      expect(
        conflictingForward(cand(srcIp: '203.0.113.9'), [from]),
        same(from),
      );
      expect(conflictingForward(cand(dest: 'guest'), [existing]), isNull);
      expect(conflictingForward(cand(dest: '*'), [existing]), same(existing));
      expect(conflictingForward(cand(src: 'WAN'), [existing]), same(existing));
    });
  });

  group('management ports', () {
    const ports = {22, 80, 443, 8443};

    test('router address, any and loopback are exposed', () {
      for (final ip in ['192.168.1.1', 'any', '*', '127.0.0.1', 'localhost']) {
        expect(
          exposesManagement(
            devicePorts: '80',
            destIp: ip,
            managementPorts: ports,
            routerHost: '192.168.1.1',
          ),
          isTrue,
          reason: ip,
        );
      }
    });

    test('another device is not', () {
      expect(
        exposesManagement(
          devicePorts: '80',
          destIp: '192.168.1.50',
          managementPorts: ports,
          routerHost: '192.168.1.1',
        ),
        isFalse,
      );
    });

    test('custom ports count, other ports do not', () {
      expect(
        exposesManagement(
          devicePorts: '8000-9000',
          destIp: '192.168.1.1',
          managementPorts: ports,
          routerHost: '192.168.1.1',
        ),
        isTrue,
      );
      expect(
        exposesManagement(
          devicePorts: '8080',
          destIp: '192.168.1.1',
          managementPorts: ports,
          routerHost: '192.168.1.1',
        ),
        isFalse,
      );
    });
  });

  group('block preflight', () {
    test('unknown when unreadable, no LAN zone or no wan zone', () {
      expect(blockPreflight(cfg({}), port: '23').state, BlockState.unknown);
      final noWan = cfg({
        'lan': sec('zone', 'lan', 0, {'name': 'lan'}),
      });
      expect(blockPreflight(noWan, port: '23').state, BlockState.unknown);
      final noLan = cfg({
        'wan': sec('zone', 'wan', 0, {'name': 'wan', 'masq': '1'}),
      });
      expect(blockPreflight(noLan, port: '23').state, BlockState.unknown);
    });

    test('a forward lets it in, by name', () {
      final c = cfg(
        base(
          more: [
            {
              'r': sec('redirect', 'r', 4, {
                'name': 'Cam',
                'src': 'wan',
                'src_dport': '8080',
                'dest': 'lan',
                'dest_ip': '192.168.1.9',
                'proto': 'tcp',
              }),
            },
          ],
        ),
      );
      final hit = blockPreflight(c, port: '8080', proto: 'tcp');
      expect(hit.state, BlockState.allowed);
      expect(hit.by, 'Cam');
      expect(hit.zone, 'lan');
      expect(
        blockPreflight(c, port: '9090', proto: 'tcp').state,
        BlockState.blocked,
      );
      expect(
        blockPreflight(c, port: '8080', proto: 'udp').state,
        BlockState.blocked,
      );
      expect(
        blockPreflight(c, source: '203.0.113.5').state,
        BlockState.allowed,
      );
    });

    test('an accepting rule lets it in', () {
      final c = cfg(
        base(
          more: [
            {
              'u': sec('rule', 'u', 4, {
                'name': 'Allow-Ping',
                'src': 'wan',
                'proto': 'icmp',
                'target': 'ACCEPT',
              }),
              'v': sec('rule', 'v', 5, {
                'name': 'Off',
                'src': 'wan',
                'dest': 'lan',
                'target': 'ACCEPT',
                'enabled': '0',
                'dest_port': '23',
              }),
            },
          ],
        ),
      );
      final ping = blockPreflight(c, proto: 'icmp');
      expect(ping.state, BlockState.allowed);
      expect(ping.by, 'Allow-Ping');
      expect(
        blockPreflight(c, port: '23', proto: 'tcp').state,
        BlockState.blocked,
      );
    });

    test('falls back to the wan forward policy and the defaults', () {
      expect(blockPreflight(cfg(base()), port: '23').state, BlockState.blocked);
      final open = cfg(base(wanForward: 'ACCEPT'));
      expect(blockPreflight(open, port: '23').state, BlockState.allowed);
      final odd = cfg(base(wanForward: 'weird'));
      expect(blockPreflight(odd, port: '23').state, BlockState.blocked);
    });
  });

  group('reflection', () {
    final c = cfg(base());

    String? reason({
      FirewallConfig? config,
      bool editable = true,
      String family = 'any',
      String src = 'wan',
      String dest = 'lan',
      String ip = '192.168.1.50',
      List<String> subnets = const [],
    }) => reflectionReason(
      config: config ?? c,
      editable: editable,
      family: family,
      src: src,
      dest: dest,
      destIp: ip,
      subnets: subnets,
    );

    test('supported', () {
      expect(reason(), isNull);
      expect(reason(subnets: ['192.168.1.1/24']), isNull);
    });

    test('each reason in order', () {
      expect(
        reason(editable: false),
        "This sign-in can't change the firewall.",
      );
      final fw3 = cfg(base(), backend: 'fw3');
      expect(
        reason(config: fw3, family: 'ipv6'),
        "This router's firewall can't do this for IPv6.",
      );
      expect(
        reason(config: fw3, ip: '2001:db8::5'),
        "This router's firewall can't do this for IPv6.",
      );
      expect(
        reason(src: 'lan'),
        'Only works for ports opened from the internet side.',
      );
      expect(
        reason(src: 'nope'),
        'Only works for ports opened from the internet side.',
      );
      expect(reason(dest: 'wan'), 'The device must be on a home network zone.');
      expect(
        reason(dest: 'nope'),
        'The device must be on a home network zone.',
      );
      expect(reason(ip: ''), 'Enter one device address first.');
      expect(reason(ip: '10.0.0.0/8'), 'Enter one device address first.');
      expect(
        reason(ip: '10.1.1.1', subnets: ['192.168.1.1/24']),
        "That address isn't on the lan network.",
      );
    });

    test('masq6 decides for ipv6', () {
      expect(
        reason(ip: '2001:db8::5'),
        'Only works for ports opened from the internet side.',
      );
    });
  });

  test('zone subnets come from the interfaces of the zone', () {
    final net = NetworkData.fromJson({
      'interfaces': [
        {
          'name': 'lan',
          'ipv4': ['192.168.1.1/24'],
        },
        {
          'name': 'wan',
          'ipv4': ['203.0.113.2/24'],
        },
      ],
    });
    final c = cfg(base());
    expect(zoneSubnets(c, 'lan', net), ['192.168.1.1/24']);
    expect(zoneSubnets(c, 'lan', null), isEmpty);
  });
}
