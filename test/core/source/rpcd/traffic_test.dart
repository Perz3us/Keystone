import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';

import 'fixture_ubus.dart';

void main() {
  commonTests(
    'traffic',
    (s, rev) => s.traffic('live', rev: rev),
    allFail: false,
  );

  test('live fails when the only source fails', () async {
    final ubus = FixtureUbus(statuses: {'luci.bandix.getStatus': 7});
    await expectLater(
      sourceFor(ubus).traffic('live'),
      throwsA(
        isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.timeout),
      ),
    );
  });

  test('AW1000 live', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).traffic('live');
    final raw = reply.data!.raw;
    expect(raw['sources'], ['bandix', 'keystone.devices', 'nlbwmon']);
    expect((raw['wan'] as Map)['rx'], 4635251404);
    final devices = (raw['devices'] as List).cast<Map<String, Object?>>();
    expect(devices.first['mac'], 'e0:d4:64:aa:bb:02');
    expect(devices.first['name'], 'LAPTOP-TEST01');
    expectSchema(raw, 'traffic');
    expect((devices.first).keys, containsAll(['mac', 'down', 'up']));
    expectReadOnly(ubus);
  });

  test('AW1000 billing and month use keystone.devices', () async {
    for (final period in ['billing', 'month']) {
      final raw = (await sourceFor(FixtureUbus()).traffic(period)).data!.raw;
      expect(raw['period_start'], '2026-11-01');
      expect(raw['period_end'], '2026-11-30');
      expect((raw['wan'] as Map)['period_down'], 108571361506);
      expect((raw['devices'] as List).first['down'], 98694095554);
    }
  });

  test('month needs a period starting on the 1st', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/usage_mid_month']);
    await expectLater(
      sourceFor(ubus).traffic('month'),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.unsupported,
        ),
      ),
    );
    final billing = await sourceFor(ubus).traffic('billing');
    expect(billing.data!.raw['period_start'], '2026-11-15');
  });

  test('nlbw is the fallback source', () async {
    final ubus = FixtureUbus(
      overlays: ['synthetic/no_bandix', 'synthetic/nlbw_only'],
    );
    final raw = (await sourceFor(ubus).traffic('billing')).data!.raw;
    final device = (raw['devices'] as List).single as Map;
    expect(device['down'], 6);
    expect(device['up'], 8);
  });

  test('today is unsupported', () async {
    await expectLater(
      sourceFor(FixtureUbus()).traffic('today'),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.unsupported,
        ),
      ),
    );
  });

  test('no bandix makes live unsupported', () async {
    await expectLater(
      sourceFor(FixtureUbus(overlays: ['synthetic/no_bandix'])).traffic('live'),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.unsupported,
        ),
      ),
    );
  });

  test('week is badParam and calls nothing', () async {
    final ubus = FixtureUbus();
    await expectLater(
      sourceFor(ubus).traffic('week'),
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
}
