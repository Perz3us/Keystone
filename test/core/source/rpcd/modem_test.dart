import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/modem.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

import 'fixture_ubus.dart';

Future<dynamic> _info(String overlay) async =>
    (await sourceFor(FixtureUbus(overlays: [overlay])).info()).data;

void main() {
  commonTests('modem', (s, rev) => s.modem(rev: rev), allFail: false);

  test('AW1000 5G Modem', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).modem(full: true);
    final raw = reply.data!.raw;
    expect(raw['source'], '5gmodem');
    expect(raw['id'], '4_1_');
    expect(raw['name'], 'Quectel RG500Q-EA');
    expect(raw['firmware'], 'RG500QEAAAR13A01M4G');
    expect(raw['imei'], '350000000000001');
    final summary = raw['summary'] as Map<String, Object?>;
    expectSchema(
      summary,
      'modem_summary',
      present: [
        'operator',
        'mcc',
        'mnc',
        'roaming',
        'mode',
        'signal_pct',
        'rsrp',
        'rsrq',
        'sinr',
        'rssi',
        'bands',
        'connected',
        'conn_time',
        'ipv4',
        'apn',
        'temp',
      ],
    );
    expect(summary['rsrp'], -93);
    expect(summary['bands'], ['B3']);
    expect(summary['conn_time'], 47707);
    expect(summary['temp'], 39);
    final cells = (raw['cells'] as List).cast<Map<String, Object?>>();
    expect(cells.first['role'], 'pcell');
    expect(cells.first['bandwidth_mhz'], 20);
    expect(cells.length, 1);
    expect((raw['sim'] as Map)['state'], 'ready');
    expect((raw['raw'] as Map).containsKey('ipaddr6'), isFalse);
    expect(reply.data!.summary?.rsrp, -93);
    expectReadOnly(ubus);
  });

  test('without full the identity fields stay out', () async {
    final raw = (await sourceFor(FixtureUbus()).modem()).data!.raw;
    for (final key in ['id', 'name', 'firmware', 'imei', 'locks']) {
      expect(raw.containsKey(key), isFalse, reason: key);
    }
    expect((raw['raw'] as Map).containsKey('imei'), isFalse);
  });

  test('unknown modem id is not found', () async {
    await expectLater(
      sourceFor(FixtureUbus()).modem(id: 'zz'),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.notFound,
        ),
      ),
    );
  });

  test('QModem ubus', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/qmodem']);
    final caps = await _info('synthetic/qmodem');
    final raw = (await sourceFor(ubus).modem(full: true, caps: caps)).data!.raw;
    expect(raw['source'], 'qmodem');
    final summary = raw['summary'] as Map<String, Object?>;
    expect(summary['mode'], '5g_sa');
    expect(summary['rsrp'], -95);
    expect(summary['sinr'], 12.5);
    expect(summary['bands'], ['n78']);
    expect(summary['temp'], 39);
    expect(summary['conn_time'], 18986);
    expect(summary['operator'], 'Test Mobile');
    expect((raw['sim'] as Map)['state'], 'ready');
    expect((raw['locks'] as Map)['bands'], containsAll(['B1', 'B3', 'n78']));
    expect(raw['name'], 'RM520N-GL');
    expect(ubus.calls('qmodem.get_current_band').single.params, {
      'config_section': 'modem_1',
    });
    final slim = (await sourceFor(ubus).modem(caps: caps)).data!.raw;
    expect(slim.containsKey('locks'), isFalse);
    expectReadOnly(ubus);
  });

  test('QModem band call failing leaves out locks', () async {
    final ubus = FixtureUbus(
      overlays: ['synthetic/qmodem'],
      statuses: {'qmodem.get_current_band': 3},
    );
    final raw = (await sourceFor(ubus).modem(full: true)).data!.raw;
    expect(raw.containsKey('locks'), isFalse);
    expect(raw['summary'], isNotNull);
  });

  test('QModem script', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/qmodem_script']);
    final raw = (await sourceFor(ubus).modem(full: true)).data!.raw;
    expect(raw['source'], 'qmodem_script');
    expect((raw['summary'] as Map)['rsrp'], -95);
    expect((raw['locks'] as Map)['bands'], contains('n78'));
    expectReadOnly(ubus);
  });

  test('ModemManager', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/modemmanager']);
    final raw = (await sourceFor(ubus).modem(full: true)).data!.raw;
    expect(raw['source'], 'modemmanager');
    expect(raw['name'], 'EM7565');
    expect(raw['firmware'], 'SWI9X50C');
    final summary = raw['summary'] as Map<String, Object?>;
    expect(summary['mode'], '4g');
    expect(summary['mcc'], '413');
    expect(summary['mnc'], '02');
    expect(summary['signal_pct'], 75);
    expect(summary['rsrp'], -95);
    expect(summary['roaming'], isFalse);
    expectReadOnly(ubus);
  });

  test('ModemManager with signal polling off leaves signal out', () async {
    final ubus = FixtureUbus(
      overlays: ['synthetic/modemmanager'],
      statuses: {'file__exec__mmcli_m0_signal': 4},
    );
    final summary = (await sourceFor(ubus).modem()).data!.raw['summary'] as Map;
    expect(summary.containsKey('rsrp'), isFalse);
    expect(summary['signal_pct'], 75);
  });

  test('no modem is unsupported', () async {
    await expectLater(
      sourceFor(FixtureUbus(overlays: ['no_wifi_no_modem'])).modem(),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.unsupported,
        ),
      ),
    );
  });

  test('stale 5G Modem stamp gives bad_data and no summary', () async {
    final caps = (await sourceFor(FixtureUbus()).info()).data;
    final reply = await sourceFor(
      FixtureUbus(overlays: ['synthetic/stale_modem']),
    ).modem(caps: caps);
    expect(reply.errors['modem'], SectionError.badData);
    expect(reply.data!.raw.containsKey('summary'), isFalse);
  });

  group('normalising', () {
    test('junk values', () {
      expect(cleanText('-'), isNull);
      expect(cleanText('--'), isNull);
      expect(cleanText(''), isNull);
      expect(cleanText('N/A'), isNull);
      expect(cleanText('Unknown'), isNull);
      expect(cleanText(' &amp;x&lt;&gt;&quot;&#39;&nbsp; '), '&x<>"\'');
      expect(parseNum('39 &deg;C'), 39);
      expect(parseNum('-95 dBm'), -95);
      expect(parseNum('12.5dB'), 12.5);
      expect(parseNum('-'), isNull);
      expect(parseDuration('0d, 05:16:26'), 18986);
      expect(parseDuration('1d, 00:00:01'), 86401);
      expect(parseDuration('02:00:00'), 7200);
      expect(parseDuration('soon'), isNull);
    });

    test('numeric *_sec wins over the duration string', () {
      final read = parseFiveG({
        'conn_time': '0d, 00:00:10',
        'conn_time_sec': '99',
        'mode': 'NR5G-NSA | n78',
      });
      expect(read.summary['conn_time'], 99);
      expect(read.summary['mode'], '5g_nsa');
    });

    test('mode words', () {
      expect(modeOf('SA'), '5g_sa');
      expect(modeOf('NR5G-SA'), '5g_sa');
      expect(modeOf('ENDC'), '5g_nsa');
      expect(modeOf('LTE'), '4g');
      expect(modeOf('HSPA+'), '3g');
      expect(modeOf('WCDMA'), '3g');
      expect(modeOf('EDGE'), '2g');
      expect(modeOf('GSM'), '2g');
      expect(modeOf('xyz'), isNull);
    });

    test('raw is capped at 8 KB', () {
      final big = <String, Object?>{
        for (var i = 0; i < 500; i++) 'key$i': 'v' * 100,
      };
      final raw = cleanRaw(big, full: true);
      expect(raw.length, lessThan(500));
      expect(raw.length, greaterThan(10));
    });
  });

  test('identity labels are removed from raw without full, any case', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/qmodem']);
    final raw = (await sourceFor(ubus).modem()).data!.raw['raw'] as Map;
    expect(raw.keys.map((k) => '$k'.toLowerCase()), isNot(contains('imei')));
    final full =
        (await sourceFor(ubus).modem(full: true)).data!.raw['raw'] as Map;
    expect(full.keys.map((k) => '$k'.toLowerCase()), contains('imei'));
  });

  test('FDD and TDD LTE modes are 4g', () {
    expect(modeOf('FDD LTE'), '4g');
    expect(modeOf('TDD LTE'), '4g');
  });
}
