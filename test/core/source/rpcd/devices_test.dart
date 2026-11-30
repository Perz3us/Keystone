import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';

import 'fixture_ubus.dart';

Future<List<Map<String, Object?>>> _list(
  FixtureUbus ubus, {
  bool offline = true,
}) async {
  final reply = await sourceFor(ubus).devices(offline: offline);
  return (reply.data!.raw['devices'] as List).cast<Map<String, Object?>>();
}

String _neigh(
  String mac,
  String state, {
  String used = '1/1/1',
  String ip = '10.0.0.2',
}) => '$ip dev br-lan lladdr $mac ref 1 used ${used}probes 1 $state\n';

FixtureUbus _custom({
  String leases = '',
  String neigh = '',
  Map<String, Object?>? dhcp,
  Map<String, Object?>? firewall,
  Map<String, Object?>? wireless,
  Map<String, Object?>? ethers,
}) {
  return FixtureUbus(
    overlays: ['synthetic/no_bandix', 'synthetic/no_hostapd'],
    inline: {
      'file__read__tmp_dhcp.leases': {'data': leases},
      'file__exec__ip_neigh': {'code': 0, 'stdout': neigh},
      'network.wireless__status': <String, Object?>{},
      'luci-rpc__getHostHints': {
        'AA:BB:CC:DD:EE:01': {
          'name': 'hint-name',
          'ipaddrs': ['10.0.0.2'],
        },
      },
      'file__read__etc_ethers':
          ethers ?? {'data': 'aa:bb:cc:dd:ee:01 ethers-name\n'},
      'uci__get__dhcp': dhcp ?? {'values': <String, Object?>{}},
      'uci__get__firewall': firewall ?? {'values': <String, Object?>{}},
      'uci__get__wireless': wireless ?? {'values': <String, Object?>{}},
    },
  );
}

void main() {
  commonTests('devices', (s, rev) => s.devices(offline: true, rev: rev));

  test('AW1000 devices', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).devices(offline: true);
    final raw = reply.data!.raw;
    expect(raw['ap_mode'], isFalse);
    final list = (raw['devices'] as List).cast<Map<String, Object?>>();
    expect(list.map((d) => d['mac']), [
      'e0:d4:64:aa:bb:02',
      '20:47:da:aa:bb:03',
      '2a:95:c4:aa:bb:01',
      '2a:58:d0:aa:bb:04',
    ]);
    final laptop = list.first;
    expectSchema(
      laptop,
      'device',
      present: [
        'mac',
        'ipv4',
        'name',
        'hostname',
        'online',
        'conn',
        'ssid',
        'iface',
        'band',
        'signal',
        'rx_rate',
        'tx_rate',
        'bytes',
        'rates',
        'lease',
        'paused',
        'banned',
      ],
    );
    expect(laptop['online'], isTrue);
    expect(laptop['band'], '5g');
    expect(laptop['name'], 'LAPTOP-TEST01');
    expect(list[1]['band'], '2g');
    expect(list.last['online'], isFalse);
    expect(list.last['last_seen'], 1794920384);
    expect(list.map((d) => d['mac']), isNot(contains('ec:6c:9a:aa:bb:10')));
    expect(reply.data!.devices.length, 4);
    expectNoJunk(raw);
    expectReadOnly(ubus);
  });

  test('hostapd and iwinfo rates agree in kbit/s', () async {
    final hostapd = await _list(FixtureUbus());
    final iwinfo = await _list(FixtureUbus(overlays: ['synthetic/no_hostapd']));
    Map<String, Object?> pick(List<Map<String, Object?>> l) =>
        l.firstWhere((d) => d['mac'] == '2a:95:c4:aa:bb:01');
    expect(pick(hostapd)['rx_rate'], pick(iwinfo)['rx_rate']);
    expect(pick(hostapd)['tx_rate'], pick(iwinfo)['tx_rate']);
    expect(pick(iwinfo)['connected'], 13206);
  });

  test('Wi-Fi clients still show when network.wireless is denied', () async {
    final status = jsonDecode(
      File(
        '$routerDir/aw1000/network.wireless__status.json',
      ).readAsStringSync(),
    );
    final list = await _list(
      FixtureUbus(
        overlays: ['synthetic/no_hostapd'],
        statuses: {'network.wireless__status': 6},
        inline: {'luci-rpc__getWirelessDevices': status},
      ),
    );
    final laptop = list.firstWhere((d) => d['mac'] == 'e0:d4:64:aa:bb:02');
    expect(laptop['conn'], 'wifi');
    expect(laptop['band'], '5g');
  });

  test('offline filter', () async {
    final all = await _list(FixtureUbus());
    final online = await _list(FixtureUbus(), offline: false);
    expect(online.length, all.length - 1);
    expect(online.every((d) => d['online'] == true), isTrue);
  });

  test('device detail', () async {
    final reply = await sourceFor(FixtureUbus()).device('20:47:DA:AA:BB:03');
    final raw = reply.data!.raw;
    expect(raw['mac'], '20:47:da:aa:bb:03');
    expect(raw['vendor_oui'], '20:47:da');
    expect((raw['usage'] as Map)['down'], 1098120514);
    expect((raw['usage'] as Map)['period_start'], '2026-11-01');
  });

  test('unknown device is not found with the agent code', () async {
    await expectLater(
      sourceFor(FixtureUbus()).device('02:00:00:00:00:99'),
      throwsA(
        isA<CoreError>()
            .having((e) => e.kind, 'kind', CoreErrorKind.notFound)
            .having((e) => e.agentCode, 'code', AgentErrorCode.notFound),
      ),
    );
  });

  test('bad mac gives badParam and calls nothing', () async {
    final ubus = FixtureUbus();
    await expectLater(
      sourceFor(ubus).device('aa:bb'),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.badParam,
        ),
      ),
    );
    expect(ubus.log, isEmpty);
  });

  test('name precedence', () async {
    const leases = '1900000000 aa:bb:cc:dd:ee:01 10.0.0.2 dhcp-name *\n';
    final neigh = _neigh('aa:bb:cc:dd:ee:01', 'REACHABLE');
    var list = await _list(_custom(leases: leases, neigh: neigh));
    expect(list.single['name'], 'dhcp-name');
    expect(list.single['hostname'], 'dhcp-name');
    list = await _list(_custom(neigh: neigh));
    expect(list.single['name'], 'hint-name');
    var ubus = _custom(neigh: neigh);
    ubus.inline['luci-rpc__getHostHints'] = <String, Object?>{};
    list = await _list(ubus);
    expect(list.single['name'], 'ethers-name');
    ubus = _custom(
      leases: leases,
      neigh: neigh,
      dhcp: {
        'values': {
          'h': {
            '.type': 'host',
            '.name': 'h',
            '.index': 0,
            'mac': 'AA:BB:CC:DD:EE:01',
            'name': 'static-name',
            'ip': '10.0.0.9',
          },
        },
      },
    );
    list = await _list(ubus);
    expect(list.single['name'], 'static-name');
    expect(list.single['lease'], {
      'static': true,
      'static_name': 'static-name',
    });
  });

  test('online rules', () async {
    Future<bool> online(String state, {String used = '1/1/1'}) async {
      final list = await _list(
        _custom(neigh: _neigh('aa:bb:cc:dd:ee:01', state, used: used)),
      );
      return list.isNotEmpty && list.single['online'] == true;
    }

    for (final s in ['REACHABLE', 'DELAY', 'PROBE', 'PERMANENT']) {
      expect(await online(s), isTrue, reason: s);
    }
    expect(await online('STALE', used: '200/400/300'), isTrue);
    expect(await online('STALE', used: '301/400/900'), isFalse);
    final failed = await _list(
      _custom(neigh: _neigh('aa:bb:cc:dd:ee:01', 'FAILED')),
    );
    expect(failed, isEmpty);
    final arp = _custom();
    arp.inline['file__exec__ip_neigh'] = {'_status': 6};
    arp.inline['file__read__proc_net_arp'] = {
      'data':
          'IP address HW type Flags HW address Mask Device\n'
          '10.0.0.2 0x1 0x2 aa:bb:cc:dd:ee:01 * br-lan\n'
          '10.0.0.3 0x1 0x0 aa:bb:cc:dd:ee:02 * br-lan\n',
    };
    final list = await _list(arp);
    expect(list.map((d) => d['mac']), ['aa:bb:cc:dd:ee:01']);
    expect(list.single['online'], isTrue);
    expect(list.single['conn'], 'wired');
  });

  test('an enabled drop rule for the MAC counts as paused', () async {
    final ubus = _custom(
      neigh: _neigh('aa:bb:cc:dd:ee:01', 'REACHABLE'),
      firewall: {
        'values': {
          'k': {
            '.type': 'rule',
            '.name': 'k',
            '.index': 0,
            'name': 'Keystone_Block_AABBCCDDEE01',
            'target': 'DROP',
            'src_mac': ['AA:BB:CC:DD:EE:01'],
          },
        },
      },
    );
    final raw = (await sourceFor(ubus).devices(offline: true)).data!.raw;
    final list = (raw['devices'] as List).cast<Map<String, Object?>>();
    expect(list.single['paused'], isTrue);
  });

  test('a block whose end time has passed is not paused', () async {
    Future<Object?> paused(String stop) async {
      final ubus = _custom(
        neigh: _neigh('aa:bb:cc:dd:ee:01', 'REACHABLE'),
        firewall: {
          'values': {
            'k': {
              '.type': 'rule',
              '.name': 'k',
              '.index': 0,
              'name': 'Keystone_Block_AABBCCDDEE01',
              'target': 'DROP',
              'src_mac': ['AA:BB:CC:DD:EE:01'],
              'stop_date': stop,
              'utc_time': '1',
            },
          },
        },
      );
      final raw = (await sourceFor(ubus).devices(offline: true)).data!.raw;
      return ((raw['devices'] as List).single as Map)['paused'];
    }

    expect(await paused('2020-01-01T00:00:00'), isNot(true));
    expect(await paused('2020-01-01'), isNot(true));
    expect(await paused('2099-01-01T00:00:00'), isTrue);
  });

  test('paused, banned and ap_mode', () async {
    final ubus = _custom(
      neigh: _neigh('aa:bb:cc:dd:ee:01', 'REACHABLE'),
      firewall: {
        'values': {
          'r1': {
            '.type': 'rule',
            '.name': 'r1',
            '.index': 0,
            'name': 'Pause_Internet_x',
            'src_mac': ['AA:BB:CC:DD:EE:01'],
          },
          'r2': {
            '.type': 'rule',
            '.name': 'r2',
            '.index': 1,
            'name': 'Pause_Internet_y',
            'src_mac': 'aa:bb:cc:dd:ee:02',
            'enabled': '0',
          },
        },
      },
      wireless: {
        'values': {
          'w': {
            '.type': 'wifi-iface',
            '.name': 'w',
            '.index': 0,
            'macfilter': 'deny',
            'maclist': 'aa:bb:cc:dd:ee:01 aa:bb:cc:dd:ee:03',
          },
        },
      },
    );
    final raw = (await sourceFor(ubus).devices(offline: true)).data!.raw;
    final list = (raw['devices'] as List).cast<Map<String, Object?>>();
    expect(list.single['paused'], isTrue);
    expect(list.single['banned'], isTrue);
    expect(raw['ap_mode'], isTrue);
    final ignore = _custom(
      dhcp: {
        'values': {
          'lan': {'.type': 'dhcp', '.name': 'lan', '.index': 0, 'ignore': '1'},
        },
      },
    );
    expect(
      (await sourceFor(ignore).devices(offline: true)).data!.raw['ap_mode'],
      isTrue,
    );
    final server = _custom(
      dhcp: {
        'values': {
          'lan': {'.type': 'dhcp', '.name': 'lan', '.index': 0},
        },
      },
    );
    expect(
      (await sourceFor(server).devices(offline: true)).data!.raw['ap_mode'],
      isFalse,
    );
  });

  test('sort order online first, then name, nameless last, then mac', () async {
    const leases =
        '0 aa:bb:cc:dd:ee:04 10.0.0.4 beta *\n'
        '0 aa:bb:cc:dd:ee:03 10.0.0.3 Alpha *\n'
        '0 aa:bb:cc:dd:ee:02 10.0.0.2 zulu *\n'
        '0 aa:bb:cc:dd:ee:09 10.0.0.9 * *\n'
        '0 aa:bb:cc:dd:ee:08 10.0.0.8 * *\n';
    final neigh =
        _neigh('aa:bb:cc:dd:ee:04', 'REACHABLE', ip: '10.0.0.4') +
        _neigh('aa:bb:cc:dd:ee:03', 'REACHABLE', ip: '10.0.0.3') +
        _neigh('aa:bb:cc:dd:ee:09', 'REACHABLE', ip: '10.0.0.9') +
        _neigh('aa:bb:cc:dd:ee:08', 'REACHABLE', ip: '10.0.0.8');
    final ubus = _custom(leases: leases, neigh: neigh);
    ubus.inline['luci-rpc__getHostHints'] = <String, Object?>{};
    ubus.inline['file__read__etc_ethers'] = {'data': ''};
    final list = await _list(ubus);
    expect(list.map((d) => d['mac']), [
      'aa:bb:cc:dd:ee:03',
      'aa:bb:cc:dd:ee:04',
      'aa:bb:cc:dd:ee:08',
      'aa:bb:cc:dd:ee:09',
      'aa:bb:cc:dd:ee:02',
    ]);
  });

  test('600 devices are capped at 512', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/big_leases']);
    final list = await _list(ubus);
    expect(list.length, 512);
    final reply = await sourceFor(ubus).home();
    expect((reply.data!.raw['devices'] as Map)['known'], 600);
  });

  test('missing luci-rpc uses lease files and no hints', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/no_luci_rpc']);
    final list = await _list(ubus);
    expect(list.length, 4);
    expect(ubus.calls('luci-rpc.getHostHints'), isEmpty);
    expect(ubus.calls('luci-rpc.getDHCPLeases'), isEmpty);
  });

  test('lease files missing fall back to luci-rpc', () async {
    final ubus = FixtureUbus(statuses: {'file.read': 4});
    final reply = await sourceFor(ubus).devices(offline: true);
    expect(reply.errors.containsKey('leases'), isFalse);
    expect(ubus.calls('luci-rpc.getDHCPLeases'), isNotEmpty);
  });

  test('no leases anywhere gives a leases section error', () async {
    final ubus = FixtureUbus(
      overlays: ['synthetic/no_luci_rpc'],
      statuses: {'file.read': 4},
    );
    final reply = await sourceFor(ubus).devices(offline: true);
    expect(reply.errors['leases'], SectionError.missing);
  });

  test('file exec denied falls back to arp and skips iwinfo text', () async {
    final ubus = FixtureUbus(
      overlays: ['synthetic/exec_denied', 'synthetic/no_hostapd'],
    );
    final reply = await sourceFor(ubus).devices(offline: true);
    expect(reply.errors.containsKey('neighbours'), isFalse);
    expect(
      ubus.calls('file.read').any((c) => c.params['path'] == '/proc/net/arp'),
      isTrue,
    );
    expect(
      ubus
          .calls('file.exec')
          .every((c) => c.params['command'] != '/usr/bin/iwinfo'),
      isTrue,
    );
  });

  test('neighbours and arp both failing gives a section error', () async {
    final ubus = FixtureUbus(
      statuses: {'file.exec': 6, 'file__read__proc_net_arp': 6},
    );
    final reply = await sourceFor(ubus).devices(offline: true);
    expect(reply.errors['neighbours'], SectionError.denied);
    expect(reply.data!.raw['devices'], isNotEmpty);
  });

  test('no bandix leaves out rates, top and last_seen', () async {
    final list = await _list(FixtureUbus(overlays: ['synthetic/no_bandix']));
    for (final d in list) {
      expect(d.containsKey('rates'), isFalse);
      expect(d.containsKey('last_seen'), isFalse);
    }
  });

  test('device fails with the first error when every source failed', () async {
    await expectLater(
      sourceFor(FixtureUbus(statuses: {'*': 7})).device('20:47:da:aa:bb:03'),
      throwsA(
        isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.timeout),
      ),
    );
  });

  test('neighbours on the WAN device are ignored', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/wan_neigh']);
    final list = await _list(ubus);
    expect(list.map((d) => d['mac']), isNot(contains('02:00:00:00:99:99')));
    expect(list.length, 4);
  });

  test('a LAN client on eth0 is kept', () async {
    final list = await _list(FixtureUbus(overlays: ['synthetic/eth0_neigh']));
    expect(list.map((d) => d['mac']), contains('02:00:00:00:77:77'));
  });

  test('a stat timeout is not cached', () async {
    final ubus = FixtureUbus(
      overlays: ['old_1806'],
      statuses: {'file__stat__usr_lib_opkg_status': 7},
    );
    final source = sourceFor(ubus);
    expect((await source.info()).data!.pkg, PkgEngine.none);
    ubus.statuses.clear();
    expect((await source.info()).data!.pkg, PkgEngine.opkg);
  });

  test('a down secondary wired WAN gateway is dropped', () async {
    final list = await _list(
      FixtureUbus(overlays: ['synthetic/eth0_neigh', 'synthetic/wan2_neigh']),
    );
    final macs = list.map((d) => d['mac']);
    expect(macs, isNot(contains('02:00:00:00:88:88')));
    expect(macs, contains('02:00:00:00:77:77'));
  });

  test(
    'a failed interface dump keeps every neighbour not on a wan-named device',
    () async {
      final list = await _list(
        FixtureUbus(
          overlays: ['synthetic/eth0_neigh'],
          statuses: {'network.interface.dump': 7},
        ),
      );
      final macs = list.map((d) => d['mac']);
      expect(macs, contains('02:00:00:00:77:77'));
      expect(macs, contains('2a:95:c4:aa:bb:01'));
    },
  );

  test('a dhcpv6 interface on br-lan does not block lan clients', () async {
    final list = await _list(
      FixtureUbus(
        overlays: [
          'synthetic/eth0_neigh',
          'synthetic/wan2_neigh',
          'synthetic/lan6_dhcpv6',
        ],
      ),
    );
    final macs = list.map((d) => d['mac']);
    expect(macs, contains('2a:95:c4:aa:bb:01'));
    expect(macs, isNot(contains('02:00:00:00:88:88')));
  });

  test('a bin stat timeout gives a bins section, not a failed info', () async {
    final source = sourceFor(
      FixtureUbus(statuses: {'file__stat__usr_bin_etherwake': 7}),
    );
    final info = await source.info();
    expect(info.data, isNotNull);
    expect(info.errors['bins'], SectionError.timeout);
  });

  test('a static alias on the wan port keeps the gateway blocked', () async {
    final list = await _list(
      FixtureUbus(
        overlays: [
          'synthetic/eth0_neigh',
          'synthetic/wan2_neigh',
          'synthetic/modem_alias',
        ],
      ),
    );
    final macs = list.map((d) => d['mac']);
    expect(macs, isNot(contains('02:00:00:00:88:88')));
    expect(macs, contains('02:00:00:00:77:77'));
  });

  test('a bridged wan gateway is still dropped', () async {
    final list = await _list(
      FixtureUbus(
        overlays: [
          'synthetic/eth0_neigh',
          'synthetic/wan2_neigh',
          'synthetic/bridged_wan',
        ],
      ),
    );
    final macs = list.map((d) => d['mac']);
    expect(macs, isNot(contains('02:00:00:00:88:88')));
    expect(macs, contains('2a:95:c4:aa:bb:01'));
  });
}
