import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/screens/wifi/channel_check.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';

import 'wifi_support.dart';

class Sink implements ApplySink {
  final List<String> begun = [];
  final List<ApplyResult?> ended = [];

  @override
  void begin(String what, Set<String> ids, SafeApply safe) => begun.add(what);

  @override
  void end(ApplyResult? result) => ended.add(result);
}

SafeApply instant(WifiUbus ubus, {DateTime Function()? now}) => SafeApply(
  ubus: ubus,
  pin: () {},
  unpin: () {},
  signIn: () async {},
  sleep: (_) async {},
  now: now ?? DateTime.now,
);

WifiWriter make(
  WifiUbus ubus, {
  bool reviewer = false,
  Sink? sink,
  SafeApply Function()? safe,
  WifiSource? source,
}) => WifiWriter(
  null,
  source ?? WifiSource(),
  WriteQueue(),
  reviewer,
  sink: sink,
  ubus: ubus,
  safe: safe ?? () => instant(ubus),
);

NetworkSettings settings({
  String ssid = 'Home',
  String encryption = 'psk2',
  String? key = 'password1',
  String cipher = 'auto',
  String dtim = '',
  bool ft = false,
  MacFilter? filter,
  List<String> macs = const [],
}) => NetworkSettings(
  ssid: ssid,
  encryption: encryption,
  network: 'lan',
  key: key,
  cipher: cipher,
  dtim: dtim,
  ft: ft,
  macfilter: filter,
  maclist: macs,
);

Map<String, Object?> values(WifiUbus u, String config) =>
    (u.sent('uci.set', config).single['values'] as Map).cast();

void main() {
  late WifiUbus ubus;

  setUp(() => ubus = WifiUbus());

  group('radio and network switches', () {
    test(
      'band off stages disabled and applies with rollback and confirm',
      () async {
        final result = await make(ubus).setRadioDisabled('radio0', true);
        expect(result, ApplyResult.done);
        expect(ubus.sent('uci.set').single, {
          'config': 'wireless',
          'section': 'radio0',
          'values': {'disabled': '1'},
        });
        expect(ubus.sent('uci.apply').single, {
          'rollback': true,
          'timeout': 60,
        });
        expect(ubus.called('uci.confirm'), isTrue);
      },
    );

    test('band on writes 0', () async {
      await make(ubus).setRadioDisabled('radio0', false);
      expect(values(ubus, 'wireless'), {'disabled': '0'});
    });

    test('direct applies without rollback and without confirm', () async {
      final result = await make(
        ubus,
      ).setNetworkDisabled('cfg01', true, what: 'Home', direct: true);
      expect(result, ApplyResult.done);
      expect(ubus.sent('uci.apply').single, {'rollback': false});
      expect(ubus.called('uci.confirm'), isFalse);
    });

    test('anonymous sections resolve to their real names', () async {
      await make(
        ubus,
      ).setNetworkDisabled('@wifi-iface[1]', true, what: 'Other');
      expect(ubus.sent('uci.set').single['section'], 'cfg02');
      final cfg = await make(ubus).sectionConfig('@wifi-iface[0]');
      expect(cfg?.name, 'cfg01');
      expect(cfg?.text('ssid'), 'TestHome');
      expect(await make(ubus).sectionConfig('@wifi-iface[9]'), isNull);
      expect((await make(ubus).sectionConfig('cfg02'))?.name, 'cfg02');
    });

    test('the apply state is fed and cleared', () async {
      final sink = Sink();
      await make(ubus, sink: sink).setRadioDisabled('radio0', true);
      expect(sink.begun, ['radio0']);
      expect(sink.ended, [ApplyResult.done]);
    });

    test('a direct write never shows the pending state', () async {
      final sink = Sink();
      await make(
        ubus,
        sink: sink,
      ).setRadioDisabled('radio0', true, what: '5 GHz', direct: true);
      expect(sink.begun, isEmpty);
      expect(sink.ended, isEmpty);
    });

    test('the pending label can be the band name', () async {
      final sink = Sink();
      await make(
        ubus,
        sink: sink,
      ).setRadioDisabled('radio0', true, what: '5 GHz');
      expect(sink.begun, ['5 GHz']);
    });
  });

  group('radio form', () {
    test('writes channel, width, country and strength', () async {
      await make(ubus).saveRadio(
        'radio0',
        disabled: false,
        channel: '44',
        htmode: 'VHT80',
        country: 'DE',
        txpower: 23,
        what: '5 GHz',
      );
      expect(values(ubus, 'wireless'), {
        'disabled': '0',
        'channel': '44',
        'htmode': 'VHT80',
        'country': 'DE',
        'txpower': '23',
      });
      expect(ubus.sent('uci.delete'), isEmpty);
    });

    test('auto strength deletes txpower', () async {
      await make(ubus).saveRadio(
        'radio0',
        disabled: false,
        channel: 'auto',
        htmode: 'HT20',
        country: 'US',
        what: '2.4 GHz',
      );
      expect(values(ubus, 'wireless').containsKey('txpower'), isFalse);
      expect(ubus.sent('uci.delete').single, {
        'config': 'wireless',
        'section': 'radio0',
        'options': ['txpower'],
      });
    });
  });

  group('edit network', () {
    test('stages exactly the listed options', () async {
      await make(ubus).saveNetwork('cfg01', settings(), what: 'Home');
      expect(values(ubus, 'wireless'), {
        'ssid': 'Home',
        'encryption': 'psk2',
        'ieee80211w': '1',
        'isolate': '0',
        'hidden': '0',
        'network': 'lan',
        'ieee80211r': '0',
        'ft_over_ds': '0',
        'ft_psk_generate_local': '0',
        'ieee80211k': '0',
        'ieee80211v': '0',
        'wmm': '1',
        'disassoc_low_ack': '1',
        'multicast_to_unicast': '0',
        'wds': '0',
        'key': 'password1',
      });
      expect(ubus.sent('uci.delete').single['options'], ['cipher']);
    });

    test('empty advanced numbers are not written, filled ones are', () async {
      await make(ubus).saveNetwork(
        'cfg01',
        settings(dtim: '3', cipher: 'ccmp'),
        what: 'Home',
      );
      final v = values(ubus, 'wireless');
      expect(v['dtim_period'], '3');
      expect(v['encryption'], 'psk2+ccmp');
      expect(v.containsKey('cipher'), isFalse);
      expect(v.containsKey('gtk_rekey'), isFalse);
      expect(v.containsKey('mobility_domain'), isFalse);
      expect(ubus.sent('uci.delete').single['options'], ['cipher']);
    });

    test('open networks delete the key, owe leaves it alone', () async {
      await make(ubus).saveNetwork(
        'cfg01',
        settings(encryption: 'none', key: ''),
        what: 'Home',
      );
      expect(values(ubus, 'wireless').containsKey('key'), isFalse);
      expect(ubus.sent('uci.delete').single['options'], ['cipher', 'key']);
      ubus.log.clear();
      await make(ubus).saveNetwork(
        'cfg01',
        settings(encryption: 'owe', key: 'zzz'),
        what: 'Home',
      );
      expect(values(ubus, 'wireless').containsKey('key'), isFalse);
      expect(ubus.sent('uci.delete').single['options'], ['cipher']);
    });

    test('addresses write to dhcp and delete empty name servers', () async {
      await make(ubus).saveNetwork(
        'cfg01',
        settings(),
        what: 'Home',
        dhcpSection: 'lan',
        dhcp: const DhcpSettings(
          start: '50',
          limit: '99',
          leasetime: '2h',
          ra: 'server',
        ),
      );
      expect(values(ubus, 'dhcp'), {
        'start': '50',
        'limit': '99',
        'leasetime': '2h',
        'ra': 'server',
      });
      expect(ubus.sent('uci.delete', 'dhcp').single['options'], ['dns']);
      expect(ubus.sent('uci.set').map((p) => p['config']), [
        'wireless',
        'dhcp',
      ]);
    });

    test('name servers are written as a list', () async {
      await make(ubus).saveNetwork(
        'cfg01',
        settings(),
        what: 'Home',
        dhcpSection: 'lan',
        dhcp: const DhcpSettings(dns: ['1.1.1.1', '9.9.9.9']),
      );
      expect(values(ubus, 'dhcp'), {
        'dns': ['1.1.1.1', '9.9.9.9'],
      });
      expect(ubus.sent('uci.delete', 'dhcp'), isEmpty);
    });
  });

  group('add, remove, access', () {
    test('add stages a new wifi-iface', () async {
      await make(ubus).addNetwork(
        'radio0',
        settings(
          ssid: 'Gadgets',
          filter: MacFilter.allow,
          macs: ['AA:BB:CC:DD:EE:FF'],
        ),
      );
      final add = ubus.sent('uci.add').single;
      expect(add['type'], 'wifi-iface');
      final v = (add['values'] as Map).cast<String, Object?>();
      expect(v['device'], 'radio0');
      expect(v['mode'], 'ap');
      expect(v['ssid'], 'Gadgets');
      expect(v['key'], 'password1');
      expect(v['macfilter'], 'allow');
      expect(v['maclist'], ['AA:BB:CC:DD:EE:FF']);
      expect(ubus.sent('uci.apply').single['rollback'], true);
    });

    test('remove deletes the section', () async {
      await make(
        ubus,
      ).removeNetwork('@wifi-iface[1]', what: 'Other', direct: true);
      expect(ubus.sent('uci.delete').single, {
        'config': 'wireless',
        'section': 'cfg02',
      });
      expect(ubus.sent('uci.apply').single['rollback'], false);
    });

    test(
      'access writes the filter and the list, deletes an empty list',
      () async {
        await make(ubus).saveAccess('cfg01', MacFilter.deny, [
          'AA:BB:CC:DD:EE:FF',
        ], what: 'Home');
        expect(values(ubus, 'wireless'), {
          'macfilter': 'deny',
          'maclist': ['AA:BB:CC:DD:EE:FF'],
        });
        ubus.log.clear();
        await make(
          ubus,
        ).saveAccess('cfg01', MacFilter.disable, [], what: 'Home');
        expect(values(ubus, 'wireless'), {'macfilter': 'disable'});
        expect(ubus.sent('uci.delete').single['options'], ['maclist']);
      },
    );
  });

  group('guest setup', () {
    GuestSetup guest() => const GuestSetup(
      radio: 'radio0',
      settings: NetworkSettings(
        ssid: 'MyHome_Guest',
        encryption: 'sae-mixed',
        network: 'guest',
        key: 'guestpass1',
        isolate: true,
      ),
    );

    test(
      'creates the network, dhcp, zone, rules, forwarding and wifi',
      () async {
        await make(ubus).setupGuest(guest());
        final adds = ubus.sent('uci.add');
        Map<String, Object?> v(Map<String, Object?> p) =>
            (p['values'] as Map).cast();
        expect(adds.map((p) => '${p['config']}.${p['type']}'), [
          'network.interface',
          'dhcp.dhcp',
          'firewall.zone',
          'firewall.rule',
          'firewall.rule',
          'firewall.forwarding',
          'wireless.wifi-iface',
        ]);
        expect(adds[0]['name'], 'guest');
        expect(v(adds[0]), {
          'proto': 'static',
          'ipaddr': '192.168.2.1',
          'netmask': '255.255.255.0',
        });
        expect(v(adds[1]), {
          'interface': 'guest',
          'start': '100',
          'limit': '150',
          'leasetime': '12h',
        });
        expect(v(adds[2])['input'], 'REJECT');
        expect(v(adds[2])['output'], 'ACCEPT');
        expect(v(adds[2])['forward'], 'REJECT');
        expect(v(adds[3])['name'], 'Allow-Guest-DHCP');
        expect(v(adds[3])['dest_port'], '67');
        expect(v(adds[4])['name'], 'Allow-Guest-DNS');
        expect(v(adds[4])['proto'], 'tcp udp');
        expect(v(adds[5]), {'src': 'guest', 'dest': 'wan'});
        expect(v(adds[6])['disabled'], '0');
        expect(v(adds[6])['network'], 'guest');
        expect(v(adds[6])['isolate'], '1');
        expect(ubus.sent('uci.apply').single['rollback'], true);
      },
    );

    test('skips parts that already exist and finds the wan zone', () async {
      ubus.configs['network']!['guest'] = {
        '.type': 'interface',
        '.name': 'guest',
        '.index': 5,
      };
      ubus.configs['dhcp']!['guest'] = {
        '.type': 'dhcp',
        '.name': 'guest',
        '.index': 5,
      };
      ubus.configs['firewall']!['z2'] = {
        '.type': 'zone',
        '.name': 'z2',
        '.index': 2,
        'name': 'guest',
      };
      ubus.configs['firewall']!['r1'] = {
        '.type': 'rule',
        '.name': 'r1',
        '.index': 3,
        'name': 'Allow-Guest-DHCP',
      };
      ubus.configs['firewall']!['z1'] = {
        '.type': 'zone',
        '.name': 'z1',
        '.index': 1,
        'name': 'upstream',
        'network': ['wan', 'wan6'],
      };
      await make(ubus).setupGuest(guest());
      final adds = ubus.sent('uci.add');
      expect(adds.map((p) => '${p['config']}.${p['type']}'), [
        'firewall.rule',
        'firewall.forwarding',
        'wireless.wifi-iface',
      ]);
      expect(adds[0]['values'], containsPair('name', 'Allow-Guest-DNS'));
      expect((adds[1]['values'] as Map)['dest'], 'upstream');
    });

    test('a guest on the home network only adds the wifi-iface', () async {
      await make(ubus).setupGuest(
        const GuestSetup(
          radio: 'radio0',
          settings: NetworkSettings(
            ssid: 'Guests',
            encryption: 'psk2',
            network: 'lan',
            key: 'guestpass1',
          ),
        ),
      );
      expect(ubus.sent('uci.add').single['config'], 'wireless');
    });
  });

  group('apply outcomes', () {
    test('no confirm method reports unprotected', () async {
      ubus.hasConfirm = false;
      final result = await make(ubus).setRadioDisabled('radio0', true);
      expect(result, ApplyResult.unprotected);
      expect(ubus.sent('uci.apply').single, {'rollback': false});
    });

    test('undone passes through', () async {
      late SafeApply safe;
      var asked = false;
      safe = SafeApply(
        ubus: ubus,
        pin: () {},
        unpin: () {},
        signIn: () async {},
        sleep: (_) async {
          if (!asked) {
            asked = true;
            safe.undo();
          }
        },
      );
      final result = await make(
        ubus,
        safe: () => safe,
      ).setRadioDisabled('radio0', true);
      expect(result, ApplyResult.undone);
      expect(ubus.called('uci.rollback'), isTrue);
    });

    test('rolled back passes through', () async {
      ubus.failures['session.access'] = CoreError.unreachable();
      var clock = DateTime(2026);
      final result = await make(
        ubus,
        safe: () => SafeApply(
          ubus: ubus,
          pin: () {},
          unpin: () {},
          signIn: () async {},
          now: () => clock,
          sleep: (d) async => clock = clock.add(const Duration(seconds: 30)),
        ),
      ).setRadioDisabled('radio0', true);
      expect(result, ApplyResult.rolledBack);
    });

    test('denied is thrown and the staged changes are reverted', () async {
      ubus.failures['uci.set'] = CoreError.denied();
      await expectLater(
        make(ubus).saveNetwork('cfg01', settings(), what: 'Home'),
        throwsA(
          isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.denied),
        ),
      );
      expect(ubus.sent('uci.revert').single['config'], 'wireless');
      expect(ubus.called('uci.apply'), isFalse);
    });

    test('no session means sessionLost', () async {
      final writer = WifiWriter(null, WifiSource(), WriteQueue(), false);
      await expectLater(
        writer.setRadioDisabled('radio0', true),
        throwsA(
          isA<CoreError>().having(
            (e) => e.kind,
            'kind',
            CoreErrorKind.sessionLost,
          ),
        ),
      );
    });

    test('reviewer mode makes no router call', () async {
      final writer = make(ubus, reviewer: true);
      expect(await writer.setRadioDisabled('radio0', true), ApplyResult.done);
      expect(await writer.sectionConfig('cfg01'), isA<UciSection>());
      expect(await writer.networks(), contains('lan'));
      expect(await writer.dhcpFor('lan'), isNull);
      expect(ubus.log, isEmpty);
    });
  });

  group('reads', () {
    test('the key is asked every time and never cached', () async {
      final source = WifiSource();
      final writer = make(ubus, source: source);
      expect(await writer.key('default'), 'testkey12345678');
      expect(await writer.key('default'), 'testkey12345678');
      expect(source.keyAsks, ['default', 'default']);
      source.key = null;
      expect(await writer.key('default'), isNull);
      expect(
        ubus.log.any((e) => '${e.$2}'.contains('testkey12345678')),
        isFalse,
      );
    });

    test('networks, dhcp and the lan address come from uci', () async {
      final writer = make(ubus);
      expect(await writer.networks(), ['lan', 'wan']);
      expect((await writer.dhcpFor('lan'))?.name, 'lan');
      expect(await writer.dhcpFor('wan'), isNull);
      expect(await writer.lanAddress(), ('192.168.1.1', '255.255.255.0'));
      ubus.configs.remove('network');
      expect(await writer.networks(), ['lan', 'wan', 'guest']);
      expect(await writer.lanAddress(), isNull);
    });

    test('caps fall back to null on errors and parse replies', () async {
      final writer = make(ubus);
      final radio = await writer.radioCaps('radio0');
      expect(radio.countries, isNull);
      expect(radio.channels, isNull);
      expect(radio.htmodes, isNull);
      ubus.iwinfo['countrylist'] = {
        'results': [
          {'code': 'US', 'country': 'United States'},
          {'iso3166': 'DE', 'country': 'Germany'},
        ],
      };
      ubus.iwinfo['freqlist'] = {
        'results': [
          {'channel': 36},
          {'channel': 52, 'restricted': true},
          {'channel': 40},
        ],
      };
      ubus.iwinfo['info'] = {
        'htmodes': ['HT20', 'VHT80'],
      };
      ubus.iwinfo['txpowerlist'] = {
        'results': [
          {'dbm': 20, 'mw': 100},
        ],
      };
      final caps = await writer.radioCaps('radio0');
      expect(caps.countries, [('US', 'United States'), ('DE', 'Germany')]);
      expect(caps.channels, [36, 40]);
      expect(caps.htmodes, ['HT20', 'VHT80']);
      expect(caps.txpowers, [(20, 100)]);
      final calls = ubus.log
          .where((e) => e.$1.startsWith('iwinfo'))
          .map((e) => e.$1);
      expect(calls, isNot(contains('iwinfo.encryption')));
      expect(calls, isNot(contains('iwinfo.ciphers')));
      expect(calls, isNot(contains('iwinfo.htmodelist')));
    });

    test(
      'capability reads are pinned so a denied call cannot re-login',
      () async {
        final session = FakeSession(ubus);
        ubus.failures['iwinfo.info'] = CoreError.denied();
        final writer = WifiWriter(session, WifiSource(), WriteQueue(), false);
        final caps = await writer.radioCaps('radio0');
        expect(caps.htmodes, isNull);
        expect(session.pins, 4);
        expect(session.unpins, 4);
      },
    );
  });

  group('scan', () {
    test('returns rows', () async {
      ubus.iwinfo['scan'] = {
        'results': [
          {'ssid': 'a', 'channel': 6},
          'junk',
        ],
      };
      final rows = await make(ubus).scan('phy0-ap0');
      expect(rows.single['channel'], 6);
    });

    test('unsupported errors map to ScanUnsupported', () async {
      for (final error in [
        CoreError.methodMissing(),
        CoreError.notFound(),
        CoreError.ubus(8),
        CoreError.ubus(2),
        CoreError.ubus(5),
      ]) {
        ubus.failures['iwinfo.scan'] = error;
        await expectLater(
          make(ubus).scan('x'),
          throwsA(isA<ScanUnsupported>()),
        );
      }
      ubus.failures['iwinfo.scan'] = CoreError.timeout();
      await expectLater(make(ubus).scan('x'), throwsA(isA<ScanFailed>()));
    });
  });

  group('outcome text', () {
    test('every result has its words', () {
      expect(applyText(ApplyResult.done, done: 'ok'), 'ok');
      expect(applyText(ApplyResult.done), isNull);
      expect(
        applyText(ApplyResult.done, done: 'ok', direct: true),
        'Saved. This phone may need to rejoin the Wi-Fi.',
      );
      expect(
        applyText(ApplyResult.unprotected),
        "Saved. This router can't undo changes by itself, so there was no safety net.",
      );
      expect(
        applyText(ApplyResult.rolledBack),
        'The router lost touch with this phone after the change, so it put the old settings back.',
      );
      expect(applyText(ApplyResult.undone), 'Put back the old settings.');
    });
  });
}
