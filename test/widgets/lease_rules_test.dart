// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_models.dart';
import 'package:keystone/widgets/lease_rules.dart';

LeaseInput input({
  String mac = 'AA:BB:CC:00:00:01',
  String name = 'desk',
  String ip = '192.168.1.50',
  String ip6 = '',
  String duid = '',
  bool custom = false,
  String customLease = '12h',
  String? routerIp = '192.168.1.1',
  List<Neighbour> neighbours = const [],
  List<Hint> hints = const [],
}) => LeaseInput(
  mac: mac,
  name: name,
  ip: ip,
  ip6: ip6,
  duid: duid,
  custom: custom,
  customLease: customLease,
  routerIp: routerIp,
  neighbours: neighbours,
  hints: hints,
);

void main() {
  test('MAC forms', () {
    expect(parseMac('aa-bb-cc-dd-ee-ff'), 'AA:BB:CC:DD:EE:FF');
    expect(parseMac('mac is aabb.ccdd.eeff here'), 'AA:BB:CC:DD:EE:FF');
    expect(parseMac('aabbccddeeff'), 'AA:BB:CC:DD:EE:FF');
    expect(parseMac('hello'), isNull);
    expect(leaseMac('aa-bb'), 'AA:BB');
  });

  test('pasted MACs in any case and wrapping come out the same', () {
    for (final pasted in [
      '3c:5a:b4:01:9e:7f',
      '3C:5A:B4:01:9E:7F',
      '3C-5A-B4-01-9E-7F',
      '3C5A.B401.9E7F',
      '3c5ab4019e7f',
      '[3c:5a:b4:01:9e:7f]',
      'hw addr: 3c5ab4019e7f (wlan1)',
    ]) {
      expect(parseMac(pasted), '3C:5A:B4:01:9E:7F', reason: pasted);
    }
    for (final junk in ['not_a_mac', '98765', '']) {
      expect(parseMac(junk), isNull, reason: junk);
    }
  });

  test('a good lease has no problems', () {
    expect(input().problems(), isEmpty);
  });

  test('field checks', () {
    expect(input(mac: '', duid: '').problems().keys, contains(LeaseField.mac));
    expect(input(mac: 'zz').problems()[LeaseField.mac], contains('valid MAC'));
    expect(input(mac: 'DUID:1').problems(), isEmpty);
    expect(input(duid: '12').problems()[LeaseField.duid], isNotNull);
    expect(input(duid: '00:01:02').problems(), isEmpty);
    expect(input(name: '').problems()[LeaseField.name], contains('empty'));
    expect(input(name: 'a b').problems()[LeaseField.name], contains('spaces'));
    expect(input(name: 'a!').problems()[LeaseField.name], contains('letters'));
    expect(
      input(ip: '', ip6: '').problems()[LeaseField.ip],
      contains('IPv4 or'),
    );
    expect(input(ip: '300.1.1.1').problems()[LeaseField.ip], contains('valid'));
    expect(input(ip: '', ip6: '::100').problems(), isEmpty);
    expect(input(ip6: 'xyz').problems()[LeaseField.ip6], isNotNull);
    expect(input(ip6: '[2405:201::100]').problems(), isEmpty);
    expect(
      input(custom: true, customLease: '').problems()[LeaseField.lease],
      contains('Specify'),
    );
    expect(
      input(custom: true, customLease: '3x').problems()[LeaseField.lease],
      contains('Invalid'),
    );
    expect(input(custom: true, customLease: 'Infinite').problems(), isEmpty);
  });

  test('conflicts', () {
    expect(
      input(ip: '192.168.1.1').problems()[LeaseField.ip],
      contains('gateway'),
    );
    final other = input(
      neighbours: [(mac: 'aa:bb:cc:00:00:02', ip: '192.168.1.50', name: 'TV')],
    );
    expect(other.problems()[LeaseField.ip], contains('"TV"'));
    final self = input(
      neighbours: [(mac: 'aa-bb-cc-00-00-01', ip: '192.168.1.50', name: 'Me')],
    );
    expect(self.problems(), isEmpty);
    final hinted = input(
      hints: hintsFrom({
        'AA:BB:CC:00:00:03': {
          'staticLeaseName': 'nas',
          'ipaddrs': ['192.168.1.50'],
        },
      }),
    );
    expect(hinted.problems()[LeaseField.ip], contains('"nas"'));
  });

  test('free address', () {
    const lan = Subnet(
      name: 'lan',
      gateway: '192.168.1.1',
      start: 100,
      limit: 3,
    );
    expect(
      suggestFreeIp(subnets: [lan], near: '', taken: ['192.168.1.100']),
      '192.168.1.101',
    );
    expect(
      suggestFreeIp(
        subnets: [lan],
        near: '192.168.1.7',
        taken: ['192.168.1.100', '192.168.1.101', '192.168.1.102'],
      ),
      '192.168.1.10',
    );
    expect(
      suggestFreeIp(subnets: const [], near: '10.0.0.9', taken: const []),
      startsWith('10.0.0.'),
    );
  });

  test('lease from a picked end time', () {
    expect(leaseFromGap(const Duration(seconds: 60)), isNull);
    expect(leaseFromGap(const Duration(minutes: 30)), '30m');
    expect(leaseFromGap(const Duration(hours: 5)), '5h');
    expect(leaseFromGap(const Duration(days: 3)), '3d');
    expect(leaseFromGap(const Duration(days: 14)), '2w');
  });

  test('placeholder names are dropped', () {
    expect(leaseName('Unknown'), '');
    expect(leaseName(' Living room TV '), 'Living-room-TV');
  });
}
