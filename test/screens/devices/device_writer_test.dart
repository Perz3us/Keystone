// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/source/rpcd/devices.dart' show stopDate;
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/screens/devices/rate_cap.dart';
import 'package:keystone/screens/devices/device_access.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/screens/devices/device_writer.dart';
import 'package:keystone/screens/devices/qos_script.dart';

import '../../support/device_of.dart';

const _mac = 'AA:BB:CC:00:00:01';

class _Bus implements Ubus {
  _Bus({this.firewall = const {}, this.wireless = const {}});

  Json firewall;
  Json wireless;
  final calls = <String>[];
  final sent = <Json>[];
  final failing = <String>{};
  List<String> hostapd = const ['hostapd.phy0-ap0'];
  int timeCode = 0;

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    final name = '$object.$method';
    calls.add(name);
    sent.add(params);
    if (failing.contains(name)) throw CoreError.fromUbusStatus(6);
    if (name == 'uci.get') {
      return {'values': params['config'] == 'wireless' ? wireless : firewall};
    }
    if (name == 'uci.add') return {'section': 'cfgnew'};
    if (name == 'file.exec') {
      final script = (params['params'] as List?)?.last;
      return {'code': script == timeProbe ? timeCode : 0};
    }
    return const {};
  }

  @override
  Future<Json> list(String object) async {
    if (object == 'hostapd.*') return {for (final h in hostapd) h: const {}};
    return {
      'uci': {'apply': const {}, 'confirm': const {}},
    };
  }

  List<String> scripts() => [
    for (var i = 0; i < calls.length; i++)
      if (calls[i] == 'file.exec') (sent[i]['params'] as List)[1] as String,
  ];
}

SafeApply _safe(_Bus bus) {
  var now = DateTime(2026, 11, 30);
  return SafeApply(
    ubus: bus,
    pin: () {},
    unpin: () {},
    signIn: () async {},
    now: () => now,
    sleep: (d) async {
      await Future<void>.delayed(Duration.zero);
      now = now.add(d);
    },
  );
}

Json _rule(
  String key,
  String name,
  List<String> macs, {
  String target = 'DROP',
  String? family,
}) => {
  '.type': 'rule',
  '.name': key,
  'name': name,
  'src_mac': macs,
  'target': target,
  'family': ?family,
};

void main() {
  group('reading block rules', () {
    test('a legacy REJECT rule counts as a block', () {
      final rules = fwRules({
        'legacy': _rule('legacy', 'nointernet_wireless_clients', [
          _mac,
        ], target: 'REJECT'),
        'open': {'.type': 'rule', '.name': 'open', 'target': 'ACCEPT'},
      });
      expect(policyOf(_mac, rules).blocked, isTrue);
      expect(blockedMacs(rules), {_mac});
    });

    test('a disabled rule or another MAC is not a block', () {
      final rules = fwRules({
        'off': {
          ..._rule('off', 'x', [_mac]),
          'enabled': '0',
        },
        'other': _rule('other', 'y', ['AA:BB:CC:00:00:02']),
      });
      expect(policyOf(_mac, rules).level, CutLevel.none);
    });

    test('a rule naming the bare MAC matches', () {
      final rules = fwRules({
        'k': _rule('k', 'Keystone_Block_AABBCC000001', const []),
      });
      expect(policyOf(_mac, rules).blocked, isTrue);
    });

    test('an IPv6-only rule leaves IPv4 on', () {
      final p = policyOf(
        _mac,
        fwRules({
          'v6': _rule('v6', 'Keystone_Block_IPv6_AABBCC000001', [
            _mac,
          ], family: 'ipv6'),
        }),
      );
      expect(p.level, CutLevel.v6Only);
    });
  });

  group('policy to uci', () {
    test('a block adds one rule for the device', () {
      final ops = policyOps(DeviceAccess.denied(_mac), const [], ipv6: false);
      expect(ops.single, isA<FwAdd>());
      final add = ops.single as FwAdd;
      expect(add.values['name'], 'Keystone_Block_AABBCC000001');
      expect(add.values['dest'], 'wan');
      expect(add.values['src_mac'], [_mac]);
      expect(add.values.containsKey('family'), isFalse);
    });

    test('an existing app rule is updated, not doubled', () {
      final rules = fwRules({
        'old': _rule('old', 'Yala_Block_AABBCC000001', [_mac]),
      });
      final ops = policyOps(DeviceAccess.denied(_mac), rules, ipv6: false);
      expect((ops.single as FwSet).key, 'old');
      expect(
        (ops.single as FwSet).values['name'],
        'Keystone_Block_AABBCC000001',
      );
    });

    test('unblocking removes a rule left by the old app name', () {
      final rules = fwRules({
        'old': _rule('old', 'Yala_Block_AABBCC000001', [_mac]),
      });
      final ops = policyOps(DeviceAccess.open(_mac), rules, ipv6: false);
      expect((ops.single as FwDelete).key, 'old');
    });

    test('unblocking deletes a single-MAC rule and trims a shared one', () {
      final rules = fwRules({
        'one': _rule('one', 'Pause_Internet_x', [_mac]),
        'many': _rule('many', 'Ban_Client_List', [_mac, 'AA:BB:CC:00:00:02']),
      });
      final ops = policyOps(DeviceAccess.open(_mac), rules, ipv6: false);
      expect((ops[0] as FwDelete).key, 'one');
      expect((ops[1] as FwSet).values['src_mac'], ['AA:BB:CC:00:00:02']);
    });

    test('an IPv6-only block needs firewall support', () {
      const p = DeviceAccess(mac: _mac, v6On: false);
      expect(policyOps(p, const [], ipv6: false), isEmpty);
      final ops = policyOps(p, const [], ipv6: true);
      expect((ops.single as FwAdd).values['family'], 'ipv6');
    });
  });

  group('shell values', () {
    const bad = r'aa:bb:cc:00:00:01"; reboot; echo "';

    test('every script refuses a value that is not a MAC', () {
      for (final build in <void Function()>[
        () => blockFlush(bad),
        () => banScript(bad, ruleSaved: false),
        () => banScript(bad, ruleSaved: true),
        () => kickScript(bad, 'phy0-ap0'),
        () => unbanScript(bad),
        () => dropRuleScript(bad, const ['Ban_Client_']),
        () => dropFilterScript(bad),
        () => leaseScript(bad),
      ]) {
        expect(build, throwsArgumentError);
      }
    });

    test('kick refuses an interface name with shell characters', () {
      expect(() => kickScript(_mac, r'wlan0$(reboot)'), throwsArgumentError);
      expect(kickScript(_mac, 'phy0-ap0.sta1'), contains('"phy0-ap0.sta1"'));
      expect(kickScript(_mac, ''), contains('-n ""'));
    });

    test('MACs in either case and separator still build', () {
      expect(leaseScript('aa-bb-cc-0-0-1'), contains('aa:bb:cc:0:0:1'));
      expect(unbanScript(_mac.toLowerCase()), contains(_mac));
    });

    test('unban deletes fw4 drops by handle', () {
      final s = unbanScript(_mac);
      expect(s, contains('nft delete rule inet fw4 \$hook handle'));
      expect(s, isNot(contains('mac saddr')));
    });

    test('a ban with a bad MAC fails without running anything', () async {
      final bus = _Bus();
      final w = DeviceWriter(bus, () => _safe(bus));
      await expectLater(w.ban(bad), throwsArgumentError);
      expect(bus.scripts(), isEmpty);
      expect(await w.refreshLease(bad), isFalse);
      expect(bus.scripts(), isEmpty);
    });
  });

  group('writer', () {
    test('a block is staged, applied with rollback, then flushed', () async {
      final bus = _Bus();
      final w = DeviceWriter(bus, () => _safe(bus));
      final done = w.setPolicy(DeviceAccess.denied(_mac), ipv6: false);
      bus.firewall = {
        'cfgnew': _rule('cfgnew', 'Keystone_Block_AABBCC000001', [_mac]),
      };
      expect(await done, isTrue);
      expect(bus.calls, containsAllInOrder(['uci.add', 'uci.apply']));
      expect(bus.calls, contains('uci.confirm'));
      expect(bus.scripts().single, contains('/etc/keystone/block.fw'));
      expect(bus.calls, isNot(contains('rc.init')));
    });

    test('a block the router did not keep reports a failure', () async {
      final bus = _Bus();
      final w = DeviceWriter(bus, () => _safe(bus));
      expect(
        await w.setPolicy(DeviceAccess.denied(_mac), ipv6: false),
        isFalse,
      );
    });

    test('a failed stage is reverted and rethrown', () async {
      final bus = _Bus()..failing.add('uci.add');
      final w = DeviceWriter(bus, () => _safe(bus));
      await expectLater(
        w.setPolicy(DeviceAccess.denied(_mac), ipv6: false),
        throwsA(isA<CoreError>()),
      );
      expect(bus.calls.last, 'uci.revert');
    });

    test('unblocking reloads the firewall instead of flushing', () async {
      final bus = _Bus(
        firewall: {
          'r': _rule('r', 'Keystone_Block_AABBCC000001', [_mac]),
        },
      );
      final w = DeviceWriter(bus, () => _safe(bus));
      final done = w.setPolicy(DeviceAccess.open(_mac), ipv6: false);
      bus.firewall = {};
      expect(await done, isTrue);
      expect(bus.calls, contains('uci.delete'));
      expect(bus.calls, contains('rc.init'));
      expect(bus.scripts(), isEmpty);
    });

    test('a ban kicks on every hostapd and saves the ban rule', () async {
      final bus = _Bus()
        ..hostapd = const ['hostapd.phy0-ap0', 'hostapd.phy1-ap0'];
      final w = DeviceWriter(bus, () => _safe(bus));
      expect(await w.ban(_mac, iface: 'phy0-ap0', seconds: 60), isTrue);
      final kicks = [
        for (var i = 0; i < bus.calls.length; i++)
          if (bus.calls[i].endsWith('.del_client')) bus.sent[i],
      ];
      expect(kicks, hasLength(2));
      expect(kicks.first['ban_time'], 60000);
      expect(kicks.first['deauth'], isTrue);
      final added = bus.sent[bus.calls.indexOf('uci.add')];
      expect((added['values'] as Map)['name'], 'Ban_Client_List');
      expect(bus.calls, contains('uci.commit'));
      expect(bus.scripts().any((s) => s.contains('hostapd_cli')), isTrue);
    });

    test('an unban drops the ban rule and the Wi-Fi deny entry', () async {
      final bus = _Bus(
        firewall: {
          'b': _rule('b', 'Ban_Client_List', [_mac]),
        },
        wireless: {
          'w': {
            '.type': 'wifi-iface',
            '.name': 'w',
            'macfilter': 'deny',
            'maclist': [_mac, 'AA:BB:CC:00:00:02'],
          },
        },
      );
      final w = DeviceWriter(bus, () => _safe(bus));
      expect(await w.unban(_mac), isTrue);
      expect(bus.sent[bus.calls.indexOf('uci.delete')]['section'], 'b');
      final set = bus.sent[bus.calls.lastIndexOf('uci.set')];
      expect(set['values'], {
        'maclist': ['AA:BB:CC:00:00:02'],
      });
      expect(bus.calls, contains('network.wireless.up'));
    });

    test('speed limits write the script and apply it', () async {
      final bus = _Bus();
      final w = DeviceWriter(bus, () => _safe(bus));
      final limit = RateCap(
        mac: _mac,
        ipAddress: '192.168.1.5',
        downAmount: 10,
        upAmount: 2,
        updatedAt: DateTime(2026),
      );
      expect(await w.setLimits([limit]), isTrue);
      final writes = [
        for (var i = 0; i < bus.calls.length; i++)
          if (bus.calls[i] == 'file.write') bus.sent[i]['path'],
      ];
      expect(writes, [qosScriptPath, qosInitPath]);
      expect(bus.scripts().single, contains(' apply '));
      await w.setLimits(const []);
      expect(bus.scripts().last, contains(' stop '));
    });

    test(
      'writing speed limits removes the QoS files of older builds',
      () async {
        final bus = _Bus();
        final w = DeviceWriter(bus, () => _safe(bus));
        await w.setLimits(const []);
        final script = bus.scripts().last;
        expect(script, contains('$oldQosScriptPath stop'));
        expect(script, contains('$oldQosInitPath disable'));
        expect(script, contains('rm -f $oldQosScriptPath $oldQosInitPath'));
        expect(script, contains(oldQosNftPath));
      },
    );

    test('a refused file write falls back to the shell', () async {
      final bus = _Bus()..failing.add('file.write');
      final w = DeviceWriter(bus, () => _safe(bus));
      expect(await w.setLimits(const []), isTrue);
      expect(bus.scripts().first, startsWith("cat << 'EOF' >"));
    });

    test(
      'the lease refresh drops the lease and reconnects the device',
      () async {
        final bus = _Bus();
        final w = DeviceWriter(bus, () => _safe(bus));
        expect(await w.refreshLease(_mac), isTrue);
        final script = bus.scripts().single;
        expect(script, contains('/tmp/dhcp.leases'));
        expect(script, contains('aa:bb:cc:00:00:01'));
        expect(script, contains('ban_time'));
      },
    );
  });

  group('access points', () {
    final main = [
      deviceOf(
        macAddress: 'AA:00:00:00:00:01',
        isConnected: true,
        conn: 'wired',
      ),
      deviceOf(
        macAddress: 'AA:00:00:00:00:02',
        isConnected: true,
        conn: 'wifi',
      ),
      deviceOf(
        macAddress: 'AA:00:00:00:00:03',
        isConnected: false,
        conn: 'wifi',
      ),
    ];

    test('a device on the AP Wi-Fi shows the AP, the main Wi-Fi wins', () {
      final merged = mergeAps(main, [
        deviceOf(macAddress: 'AA:00:00:00:00:01', isConnected: true, ap: 'Up'),
        deviceOf(macAddress: 'AA:00:00:00:00:02', isConnected: true, ap: 'Up'),
        deviceOf(macAddress: 'AA:00:00:00:00:03', ap: 'Up'),
        deviceOf(macAddress: 'AA:00:00:00:00:04', isConnected: true, ap: 'Up'),
      ]);
      expect(merged.ap, {'AA:00:00:00:00:01': 'Up', 'AA:00:00:00:00:03': 'Up'});
      expect(merged.extra.map(apOf), ['Up']);
      expect(merged.extra.single.mac, 'aa:00:00:00:00:04');
    });
  });

  group('timed blocks', () {
    final end = DateTime.utc(2099, 1, 2, 3, 4, 5);
    DeviceAccess timed() => DeviceAccess.denied(_mac, endsAt: end);
    Json added(_Bus bus) =>
        bus.sent[bus.calls.indexOf('uci.add')]['values'] as Json;

    test('the rule carries its end time in UTC', () async {
      final bus = _Bus();
      final w = DeviceWriter(bus, () => _safe(bus));
      await w.setPolicy(timed(), ipv6: false);
      expect(added(bus)['stop_date'], '2099-01-02T03:04:05');
      expect(added(bus)['utc_time'], '1');
      expect(stopDate(DateTime.utc(2026, 12, 1, 9)), '2026-12-01T09:00:00');
    });

    test('a firewall without time matching gets the plain rule', () async {
      final bus = _Bus()..timeCode = 1;
      final w = DeviceWriter(bus, () => _safe(bus));
      await w.setPolicy(timed(), ipv6: false);
      expect(added(bus).containsKey('stop_date'), isFalse);
      expect(added(bus)['target'], 'DROP');
    });

    test('a probe that cannot run falls back too', () async {
      final bus = _Bus()..failing.add('file.exec');
      final w = DeviceWriter(bus, () => _safe(bus));
      await w.setPolicy(timed(), ipv6: false);
      expect(added(bus).containsKey('stop_date'), isFalse);
    });

    test('a block with no end time is unchanged', () async {
      final bus = _Bus();
      final w = DeviceWriter(bus, () => _safe(bus));
      await w.setPolicy(DeviceAccess.denied(_mac), ipv6: false);
      expect(added(bus).keys, isNot(contains('stop_date')));
      expect(bus.scripts(), isNot(contains(timeProbe)));
    });

    test('blocking for good drops an old end time from the rule', () async {
      final bus = _Bus(
        firewall: {
          'k': {
            ..._rule('k', 'Keystone_Block_AABBCC000001', [_mac]),
            'stop_date': '2099-01-01T00:00:00',
            'utc_time': '1',
          },
        },
      );
      final w = DeviceWriter(bus, () => _safe(bus));
      await w.setPolicy(DeviceAccess.denied(_mac), ipv6: false);
      final del = bus.sent[bus.calls.indexOf('uci.delete')];
      expect(del['section'], 'k');
      expect(del['options'], ['stop_date', 'utc_time']);
    });

    test('reading removes our rules whose end has passed', () async {
      final bus = _Bus(
        firewall: {
          'old': {
            ..._rule('old', 'Keystone_Block_AABBCC000001', [_mac]),
            'stop_date': '2020-01-01T00:00:00',
          },
          'live': {
            ..._rule('live', 'Keystone_Block_AABBCC000002', [
              'AA:BB:CC:00:00:02',
            ]),
            'stop_date': '2099-01-01T00:00:00',
          },
          'theirs': {
            ..._rule('theirs', 'Someone_else', ['AA:BB:CC:00:00:03']),
            'stop_date': '2020-01-01',
          },
        },
      );
      final w = DeviceWriter(bus, () => _safe(bus));
      final left = await w.pruned();
      expect([for (final r in left) r.key], ['live', 'theirs']);
      final deleted = [
        for (var i = 0; i < bus.calls.length; i++)
          if (bus.calls[i] == 'uci.delete') bus.sent[i]['section'],
      ];
      expect(deleted, ['old']);
      expect(bus.calls, contains('uci.apply'));
      expect(policyOf(_mac, fwRules(bus.firewall)).level, CutLevel.none);
      expect(blockedMacs(left), {'AA:BB:CC:00:00:02'});
    });

    test('nothing to remove sends nothing', () async {
      final bus = _Bus(
        firewall: {
          'k': _rule('k', 'Keystone_Block_AABBCC000001', [_mac]),
        },
      );
      await DeviceWriter(bus, () => _safe(bus)).pruned();
      expect(bus.calls, ['uci.get']);
    });
  });
}
