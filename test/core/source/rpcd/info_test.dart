import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';

import 'fixture_ubus.dart';

void main() {
  test('AW1000 info', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).info();
    final data = reply.data!;
    expectSchema(
      data.raw,
      'info',
      present: [
        'api',
        'methods',
        'release',
        'board',
        'pkg',
        'firewall',
        'modem',
        'modems',
        'ubus',
        'configs',
        'bins',
      ],
    );
    expect(data.api, isEmpty);
    expect(data.methods, isEmpty);
    expect(data.release!.version, '25.12.5');
    expect(data.pkg, PkgEngine.apk);
    expect(data.firewall, FirewallKind.fw4);
    expect(data.modem, ModemSource.fiveGModem);
    expect(data.modems.single.id, '4_1_');
    expect(data.modems.single.label, 'Quectel RG500Q-EA');
    expect(
      data.ubus,
      containsAll(['luci-rpc', 'luci.bandix', 'keystone.history', 'hostapd']),
    );
    expect(data.ubus, isNot(contains('qmodem')));
    expect(data.configs, containsAll(['wireless', 'bandix', 'sqm']));
    expect(data.bins, contains('sysupgrade'));
    expect(reply.origin.name, 'rpcd');
    expect(reply.up, 48171);
    expectNoJunk(data.raw);
    expectReadOnly(ubus);
  });

  test('rev and same', () async {
    final first = await sourceFor(FixtureUbus()).info();
    final again = await sourceFor(FixtureUbus()).info();
    expect(again.rev, first.rev);
    expect(first.rev, matches(RegExp(r'^[0-9a-f]{32}$')));
    final changed = FixtureUbus(overlays: ['old_2107']);
    expect((await sourceFor(changed).info()).rev, isNot(first.rev));
  });

  test('old OpenWrt 21.02 style router', () async {
    final data = (await sourceFor(
      FixtureUbus(overlays: ['old_2107']),
    ).info()).data!;
    expect(data.pkg, PkgEngine.opkg);
    expect(data.firewall, FirewallKind.fw3);
    expect(data.modem, ModemSource.none);
    expect(data.ubus, isNot(contains('hostapd')));
  });

  test('18.06 style router with no luci', () async {
    final ubus = FixtureUbus(overlays: ['old_1806']);
    final data = (await sourceFor(ubus).info()).data!;
    expect(data.pkg, PkgEngine.opkg);
    expect(data.firewall, FirewallKind.fw3);
    expect(data.ubus, isNot(contains('luci')));
    expectReadOnly(ubus);
  });

  test('no Wi-Fi and no modem router', () async {
    final data = (await sourceFor(
      FixtureUbus(overlays: ['no_wifi_no_modem']),
    ).info()).data!;
    expect(data.modem, ModemSource.none);
    expect(data.modems, isEmpty);
    expect(data.configs, isNot(contains('wireless')));
    expect(data.pkg, PkgEngine.apk);
  });

  test('modem stacks', () async {
    final qmodem = (await sourceFor(
      FixtureUbus(overlays: ['synthetic/qmodem']),
    ).info()).data!;
    expect(qmodem.modem, ModemSource.qmodem);
    expect(qmodem.modems.single.id, 'modem_1');
    expect(qmodem.modems.single.label, 'Quectel RM520N');
    final script = (await sourceFor(
      FixtureUbus(overlays: ['synthetic/qmodem_script']),
    ).info()).data!;
    expect(script.modem, ModemSource.qmodemScript);
    final mm = (await sourceFor(
      FixtureUbus(overlays: ['synthetic/modemmanager']),
    ).info()).data!;
    expect(mm.modem, ModemSource.modemManager);
    expect(mm.modems.single.id, '0');
    final stale = (await sourceFor(
      FixtureUbus(overlays: ['synthetic/stale_modem']),
    ).info()).data!;
    expect(stale.modem, ModemSource.fiveGModem);
  });

  test('uci qmodem absent and no 5gmodem dir gives none', () async {
    final data = (await sourceFor(
      FixtureUbus(
        overlays: ['no_wifi_no_modem'],
        statuses: {'file__list__tmp_5gmodem': 4},
      ),
    ).info()).data!;
    expect(data.modem, ModemSource.none);
  });

  test('fully denied login fails with denied', () async {
    final ubus = FixtureUbus(overlays: ['denied']);
    await expectLater(
      sourceFor(ubus).info(),
      throwsA(isA<Object>().having((e) => '$e', 'text', contains('refused'))),
    );
  });

  test('read-only list probing when list is denied', () async {
    final ubus = FixtureUbus(statuses: {'list.*': 6});
    final data = (await sourceFor(ubus).info()).data!;
    expect(data.ubus, contains('luci-rpc'));
    expectReadOnly(ubus);
  });

  test(
    'a modem detection timeout is a section error and is not cached',
    () async {
      final ubus = FixtureUbus(statuses: {'file__list__tmp_5gmodem': 7});
      final source = sourceFor(ubus);
      final first = await source.info();
      expect(first.errors['modem'], SectionError.timeout);
      ubus.statuses.clear();
      final second = await source.info();
      expect(second.errors.containsKey('modem'), isFalse);
      expect(second.data!.modem, ModemSource.fiveGModem);
      final polls = ubus.calls('file.list').length;
      await source.info();
      await source.modem();
      expect(ubus.calls('file.list').length, polls);
    },
  );

  test('a slow mmcli list is a modem timeout, then retried', () async {
    final ubus = FixtureUbus(
      overlays: ['synthetic/modemmanager'],
      statuses: {'file__exec__mmcli_L': 7},
    );
    final source = sourceFor(ubus);
    expect((await source.info()).errors['modem'], SectionError.timeout);
    ubus.statuses.clear();
    final data = (await source.info()).data!;
    expect(data.modem, ModemSource.modemManager);
    expect(data.modems.single.id, '0');
  });
}
