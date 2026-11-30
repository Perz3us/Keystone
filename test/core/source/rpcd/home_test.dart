import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';

import 'fixture_ubus.dart';

void main() {
  commonTests('home', (s, rev) => s.home(rev: rev), counter: true);

  test('AW1000 home', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).home();
    final raw = reply.data!.raw;
    expectSchema(
      raw,
      'home',
      present: [
        'internet',
        'wan_bytes',
        'modem',
        'devices',
        'rates',
        'top',
        'system',
        'wifi',
      ],
    );
    expectSchema(raw, 'home');
    expect(
      (raw['internet'] as Map<String, Object?>).keys,
      containsAll([
        'up',
        'iface',
        'device',
        'proto',
        'ipv4',
        'gateway',
        'dns',
        'uptime',
      ]),
    );
    final internet = raw['internet'] as Map<String, Object?>;
    expect(internet['iface'], 'modem');
    expect(internet['device'], 'wwan0');
    expect(internet.containsKey('ipv6'), isFalse);
    expect((raw['wan_bytes'] as Map)['rx'], 4635251404);
    expect(raw['devices'], {'online': 3, 'known': 4});
    expect((raw['wifi'] as Map)['radios'], 2);
    expect((raw['wifi'] as Map)['home_ssid'], 'NoobWRT');
    expect((raw['system'] as Map)['load'], 0.68);
    expect((raw['system'] as Map)['mem_used_pct'], 43.9);
    final modem = raw['modem'] as Map<String, Object?>;
    expect(modem['rsrp'], -93);
    expect(modem['bands'], ['B3']);
    expect((raw['top'] as List).length, lessThanOrEqualTo(5));
    expect(reply.data!.modem?.rsrp, -93);
    expect(reply.errors, isEmpty);
    expectNoJunk(raw);
    expectReadOnly(ubus);
  });

  test('no bandix leaves out rates and top', () async {
    final reply = await sourceFor(
      FixtureUbus(overlays: ['synthetic/no_bandix']),
    ).home();
    expect(reply.data!.raw.containsKey('rates'), isFalse);
    expect(reply.data!.raw.containsKey('top'), isFalse);
  });

  test('no modem sets errors.modem to missing', () async {
    final reply = await sourceFor(
      FixtureUbus(overlays: ['no_wifi_no_modem']),
    ).home();
    expect(reply.errors['modem'], SectionError.missing);
    expect(reply.data!.raw.containsKey('modem'), isFalse);
  });

  test('stale 5G Modem stamp gives bad_data', () async {
    final info = await sourceFor(FixtureUbus()).info();
    final reply = await sourceFor(
      FixtureUbus(overlays: ['synthetic/stale_modem']),
    ).home(caps: info.data);
    expect(reply.errors['modem'], SectionError.badData);
  });

  test('a denied call degrades only its section', () async {
    final ubus = FixtureUbus(statuses: {'luci.bandix.getStatus': 6});
    final reply = await sourceFor(ubus).home();
    expect(reply.errors['rates'], SectionError.denied);
    expect(reply.data!.raw.containsKey('internet'), isTrue);
  });
}
