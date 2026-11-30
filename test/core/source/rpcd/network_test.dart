import 'package:flutter_test/flutter_test.dart';

import 'fixture_ubus.dart';

void main() {
  commonTests('network', (s, rev) => s.network(rev: rev));

  test('AW1000 network', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).network();
    final list = (reply.data!.raw['interfaces'] as List)
        .cast<Map<String, Object?>>();
    expect(list.map((i) => i['name']), ['lan', 'modem', 'openvpn']);
    final modem = list[1];
    expectSchema(reply.data!.raw, 'network');
    expect(
      (modem).keys,
      containsAll([
        'name',
        'proto',
        'up',
        'device',
        'ipv4',
        'ipv6',
        'gateway',
        'dns',
        'uptime',
        'rx',
        'tx',
        'wan',
        'kind',
      ]),
    );
    expect(modem['wan'], isTrue);
    expect(modem['kind'], 'mobile');
    expect(list[0]['kind'], 'lan');
    expect(list[0]['wan'], isFalse);
    expect((list[0]['ports'] as List).length, 7);
    expect(list[2]['kind'], 'other');
    expectReadOnly(ubus);
  });

  test('swconfig ports come from luci getSwconfigPortState', () async {
    final ubus = FixtureUbus(overlays: ['old_2107']);
    final reply = await sourceFor(ubus).network();
    final lan = (reply.data!.raw['interfaces'] as List)
        .cast<Map<String, Object?>>()
        .firstWhere((i) => i['name'] == 'lan');
    expect(lan['ports'], isNotEmpty);
    expect(ubus.calls('luci.getSwconfigPortState'), isNotEmpty);
  });

  test('DSA router never reads swconfig ports', () async {
    final ubus = FixtureUbus();
    await sourceFor(ubus).network();
    expect(ubus.calls('luci.getSwconfigPortState'), isEmpty);
  });

  test('a missing luci object is not an error', () async {
    final reply = await sourceFor(
      FixtureUbus(overlays: ['old_1806']),
    ).network();
    expect(reply.errors, isEmpty);
  });
}
