import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';

import 'fixture_ubus.dart';

void main() {
  commonTests('wifi', (s, rev) => s.wifi(rev: rev));

  test('AW1000 wifi', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).wifi();
    final raw = reply.data!.raw;
    final radios = (raw['radios'] as List).cast<Map<String, Object?>>();
    final networks = (raw['networks'] as List).cast<Map<String, Object?>>();
    expect(radios.length, 2);
    expectSchema(
      radios.first,
      'radio',
      present: [
        'id',
        'band',
        'channel',
        'auto_channel',
        'htmode',
        'txpower',
        'country',
        'up',
        'disabled',
        'hwmodes',
        'channels',
      ],
    );
    expect(radios.first['band'], '5g');
    expect(radios.first['channel'], 36);
    expect(radios.first['txpower'], 23);
    expect(networks.length, 3);
    expectSchema(
      networks.first,
      'wifi_network',
      present: [
        'id',
        'radio',
        'ssid',
        'mode',
        'encryption',
        'hidden',
        'disabled',
        'up',
        'ifname',
        'network',
        'guest',
        'stations',
        'macfilter',
        'maclist_count',
      ],
    );
    expect(networks.first['stations'], 2);
    expect(networks[0]['guest'], isFalse);
    expect(networks[2]['guest'], isTrue);
    expect(networks[2]['up'], isFalse);
    expect(reply.data!.radios.length, 2);
    expect(reply.data!.networks.length, 3);
    expectReadOnly(ubus);
  });

  test('wifi reply never holds a key', () async {
    final reply = await sourceFor(FixtureUbus()).wifi();
    final text = jsonEncode(reply.data!.raw);
    expect(text, isNot(contains('fixture-key')));
    expect(text, isNot(contains('"key"')));
  });

  test('wifi_key returns the key and is not part of rev', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).wifiKey('default_radio1');
    expect(reply.data!.raw['key'], 'fixture-key');
    expect(reply.data!.raw['ssid'], 'NoobWRT');
    expect(reply.data!.raw['encryption'], 'psk2');
    expect(reply.rev, isNull);
    await expectLater(
      sourceFor(FixtureUbus()).wifiKey('nope'),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.notFound,
        ),
      ),
    );
  });

  test('anonymous sections use the @wifi-iface form', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/anon_wifi']);
    final raw = (await sourceFor(ubus).wifi()).data!.raw;
    final net = (raw['networks'] as List).single as Map<String, Object?>;
    expect(net['id'], '@wifi-iface[0]');
    expect(net['network'], ['lan', 'guest']);
    expect(net['guest'], isTrue);
    final key = await sourceFor(ubus).wifiKey('@wifi-iface[0]');
    expect(key.data!.raw['key'], 'secret-1');
  });

  test('bad ids give badParam and call nothing', () async {
    final ubus = FixtureUbus();
    await expectLater(
      sourceFor(ubus).wifiKey('a;b'),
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

  test('iwinfo failing leaves live fields out', () async {
    final ubus = FixtureUbus(
      statuses: {'iwinfo.info': 6, 'iwinfo.freqlist': 6},
    );
    final raw = (await sourceFor(ubus).wifi()).data!.raw;
    final radio = (raw['radios'] as List).first as Map<String, Object?>;
    expect(radio['channel'], 36);
    expect(radio['txpower'], 25);
    expect(radio.containsKey('channels'), isFalse);
  });

  test('router without wireless gives empty lists', () async {
    final reply = await sourceFor(
      FixtureUbus(overlays: ['no_wifi_no_modem']),
    ).wifi();
    expect(reply.data!.raw['radios'], isEmpty);
    expect(reply.data!.raw['networks'], isEmpty);
    expect(reply.errors['status'], SectionError.missing);
  });
}
