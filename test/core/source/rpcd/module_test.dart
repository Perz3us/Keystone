import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';

import 'fixture_ubus.dart';

const List<String> _ids = [
  'wireless',
  'firewall',
  'services',
  'vpn',
  'packages',
  'backup',
  'reboot',
  'parental',
  'diagnostics',
  'sqm',
  'adguard',
  'logs',
  'storage',
  'system',
  'passwall',
  'phone',
  'tools',
  'bandix',
];

Future<Map<String, Object?>> _status(
  String id, {
  FixtureUbus? ubus,
  Map<String, Object?> params = const {},
}) async {
  final reply = await sourceFor(
    ubus ?? FixtureUbus(),
  ).module(id, params: params);
  return (reply.data!.raw['status'] as Map).cast<String, Object?>();
}

void main() {
  commonTests('module', (s, rev) => s.module('firewall', rev: rev));

  test('every module id answers or is unsupported on the AW1000', () async {
    final ubus = FixtureUbus();
    for (final id in _ids) {
      try {
        final reply = await sourceFor(ubus).module(id);
        expectSchema(
          reply.data!.raw,
          'module',
          present: ['id', 'configs', 'status'],
        );
        expect(reply.data!.raw['id'], id);
      } on CoreError catch (error) {
        expect(error.agentCode, AgentErrorCode.unsupported, reason: id);
        expect(const ['adguard', 'passwall'], contains(id));
      }
    }
    expectReadOnly(ubus);
  });

  test('statuses on the AW1000', () async {
    expect((await _status('wireless'))['radios'], hasLength(2));
    final fw = await _status('firewall');
    expect(fw['backend'], 'fw4');
    expect(fw['rules'], greaterThan(3));
    expect(fw['zones'], ['lan', 'wan', 'tailscale']);
    final packages = await _status('packages');
    expect(packages['engine'], 'apk');
    expect(packages['free_bytes'], 498151424);
    final backup = await _status('backup');
    expect(backup['sysupgrade'], isTrue);
    expect(backup['backup_files'], greaterThan(10));
    final diag = await _status('diagnostics');
    expect((diag['conntrack'] as Map)['count'], 407);
    expect(diag['dns_servers'], ['203.0.113.1', '203.0.113.2']);
    expect((diag['routes'] as Map)['v4'], isNotEmpty);
    final storage = await _status('storage');
    expect((storage['block'] as List), hasLength(3));
    final services = await _status('services');
    expect((services['services'] as List), isNotEmpty);
    expect(services['leases_count'], 3);
    expect(services['cron'], contains('passwall-tailscale'));
    final sqm = await _status('sqm');
    expect(sqm['interfaces'], contains('modem'));
    final shaping = await _status(
      'sqm',
      ubus: FixtureUbus(
        inline: {
          'file__list__var_run_sqm': {
            'entries': [
              {'name': 'wwan0.state'},
              {'name': 'wwan0.debug.log'},
              {'name': 'eth1.state'},
            ],
          },
        },
      ),
    );
    expect(shaping['running'], ['wwan0', 'eth1']);
    final tools = await _status('tools');
    expect(tools['wol'], isTrue);
    expect(tools['hosts'], hasLength(3));
    final bandix = await _status('bandix');
    expect(bandix.containsKey('running'), isTrue);
    final system = await _status('system');
    expect(system['cores'], 4);
  });

  test('secrets are masked', () async {
    final reply = await sourceFor(FixtureUbus()).module('wireless');
    final text = jsonEncode(reply.data!.raw);
    expect(text, isNot(contains('fixture-key')));
    final wireless = (reply.data!.raw['configs'] as Map)['wireless'] as Map;
    expect((wireless['default_radio0'] as Map)['key'], '__set__');
    final ubus = FixtureUbus(overlays: ['synthetic/wireguard']);
    final vpn = await sourceFor(ubus).module('vpn');
    final network = (vpn.data!.raw['configs'] as Map)['network'] as Map;
    expect(network.keys.toSet(), {'wg0', 'peer'});
    expect((network['wg0'] as Map)['private_key'], '__set__');
    expect((network['peer'] as Map).containsKey('preshared_key'), isFalse);
    expect(jsonEncode(vpn.data!.raw), isNot(contains('PRIV')));
  });

  test('logs filter in Dart and respect params', () async {
    final ubus = FixtureUbus();
    final status = await _status(
      'logs',
      ubus: ubus,
      params: {'lines': 50, 'grep': 'dropbear'},
    );
    final lines = (status['lines'] as List).cast<Map<String, Object?>>();
    expect(lines, isNotEmpty);
    expect(
      lines.every(
        (l) =>
            '${l['source']}'.contains('dropbear') ||
            '${l['text']}'.toLowerCase().contains('dropbear'),
      ),
      isTrue,
    );
    expect(ubus.calls('file.exec').single.params['params'], ['-l', '50']);
    final kernel = await _status(
      'logs',
      params: {'kind': 'kernel', 'lines': 5},
    );
    expect((kernel['lines'] as List).length, 5);
    final first = (kernel['lines'] as List).first as Map;
    expect(first['ts'], isA<int>());
    expect(first['uptime'], isA<double>());
    expect('${first['line']}', startsWith('['));
    expect('${first['line']}', contains('${first['stamp']}]'));
    expect(lines.every((l) => '${l['line']}'.contains('${l['text']}')), isTrue);
  });

  test('bad params give badParam and call nothing', () async {
    final ubus = FixtureUbus();
    final source = sourceFor(ubus);
    final bad = <(String, Map<String, Object?>)>[
      ('nope', {}),
      ('logs', {'lines': 0}),
      ('logs', {'lines': 1001}),
      ('logs', {'kind': 'other'}),
      ('logs', {'grep': 'a;b'}),
      ('logs', {'grep': 'x' * 41}),
    ];
    for (final (id, params) in bad) {
      await expectLater(
        source.module(id, params: params),
        throwsA(
          isA<CoreError>().having(
            (e) => e.agentCode,
            'code',
            AgentErrorCode.badParam,
          ),
        ),
        reason: '$id $params',
      );
    }
    expect(ubus.log, isEmpty);
  });

  test('missing config makes the module unsupported', () async {
    await expectLater(
      sourceFor(FixtureUbus()).module('sqm', params: const {}).then((r) => r),
      completes,
    );
    final ubus = FixtureUbus(overlays: ['no_wifi_no_modem']);
    await expectLater(
      sourceFor(ubus).module('wireless'),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.unsupported,
        ),
      ),
    );
  });

  test('exec denied leaves exec based keys out', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/exec_denied']);
    final backup = await _status('backup', ubus: ubus);
    expect(backup.containsKey('backup_files'), isFalse);
    expect(backup['sysupgrade'], isTrue);
    final storage = await _status('storage', ubus: ubus);
    expect(storage.containsKey('block'), isFalse);
    expect(storage['mounts'], isNotEmpty);
  });

  test('service state comes from the real instances', () async {
    final services = (await _status('services'))['services'] as List;
    Map<String, Object?> named(String name) =>
        (services.firstWhere((s) => (s as Map)['name'] == name) as Map)
            .cast<String, Object?>();
    expect(named('5gmodem-mm-inhibit')['running'], isTrue);
    expect(named('aria2')['running'], isFalse);
  });

  test('services reads the encrypted DNS configs when present', () async {
    Future<Map> configs(Map<String, Object?> inline) async {
      final reply = await sourceFor(
        FixtureUbus(inline: inline),
      ).module('services');
      return reply.data!.raw['configs'] as Map;
    }

    final none = await configs({});
    for (final c in [
      'https-dns-proxy',
      'stubby',
      'smartdns',
      'nextdns',
      'cloudflared',
    ]) {
      expect(none.containsKey(c), isFalse, reason: c);
    }
    final some = await configs({
      'uci__get__https-dns-proxy': {
        'values': {
          'p': {'.type': 'https-dns-proxy', 'listen_port': '5053'},
        },
      },
      'uci__get__stubby': {
        'values': {
          's': {'.type': 'resolver', 'tls_auth_name': 'dns.quad9.net'},
        },
      },
    });
    expect((some['https-dns-proxy'] as Map)['p'], isNotNull);
    expect((some['stubby'] as Map)['s'], isNotNull);
    expect(some.containsKey('smartdns'), isFalse);
  });

  test('crontab file, then crontab -l, then neither', () async {
    expect(await _status('services'), contains('cron'));
    final listed = await _status(
      'services',
      ubus: FixtureUbus(
        statuses: {'file__read__etc_crontabs_root': 4},
        inline: {
          'file__exec__usr_bin_crontab': {
            'code': 0,
            'stdout': '0 4 * * * reboot\n',
          },
        },
      ),
    );
    expect(listed['cron'], '0 4 * * * reboot\n');
    final neither = await _status(
      'services',
      ubus: FixtureUbus(statuses: {'file__read__etc_crontabs_root': 4}),
    );
    expect(neither.containsKey('cron'), isFalse);
  });

  test('WEP keys and tokens are masked', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/wep']);
    final reply = await sourceFor(ubus).module('wireless');
    final text = jsonEncode(reply.data!.raw);
    expect(text, isNot(contains('WEPSECRET1')));
    expect(text, isNot(contains('TOKSECRET')));
    final section =
        ((reply.data!.raw['configs'] as Map)['wireless'] as Map)['w'] as Map;
    expect(section['key1'], '__set__');
    expect(section['token'], '__set__');
  });

  test('busybox top with the SMP CPU column', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/busybox_top']);
    final status = await _status('system', ubus: ubus);
    final processes = (status['processes'] as List)
        .cast<Map<String, Object?>>();
    expect(processes.first['name'], '/usr/sbin/uhttpd -f');
    expect(processes.first['cpu_pct'], 12);
    expect(processes.first['pid'], 1234);
    expect(processes.first.containsKey('rss'), isFalse);
  });

  test('logread times are shifted by the router timezone', () async {
    final clock = DateTime.fromMillisecondsSinceEpoch(
      1795812863000,
      isUtc: true,
    );
    final reply = await sourceFor(
      FixtureUbus(),
      clock: () => clock,
    ).module('logs', params: {'lines': 50});
    final lines = ((reply.data!.raw['status'] as Map)['lines'] as List)
        .cast<Map>();
    expect(lines.first['ts'], 1795832271 - 19800);
  });

  test('vpn status names running OpenVPN clients and the daemons', () async {
    Map<String, Object?> svc(String name, Map<String, bool> instances) => {
      name: {
        'instances': {
          for (final e in instances.entries) e.key: {'running': e.value},
        },
      },
    };
    final vpn = await _status(
      'vpn',
      ubus: FixtureUbus(
        inline: {
          'service__list': {
            ...svc('openvpn', {'office': true, 'home': false}),
            ...svc('tailscale', {'instance1': true}),
            ...svc('nextdns', {'instance1': false}),
          },
          'file__stat__usr_sbin_tailscale': {'type': 'file', 'size': 1},
          'file__exec__usr_sbin_tailscale': {
            'code': 0,
            'stdout': jsonEncode({
              'BackendState': 'Running',
              'Self': {
                'HostName': 'home-router',
                'TailscaleIPs': ['100.64.0.15'],
              },
              'Peer': {'a': {}, 'b': {}},
            }),
          },
        },
      ),
    );
    expect(vpn['openvpn'], {
      'running': true,
      'instances': ['office'],
    });
    expect(vpn['services'], {
      'tailscale': true,
      'nextdns': false,
      'cloudflared': false,
    });
    final ts = vpn['tailscale'] as Map;
    expect(ts['host_name'], 'home-router');
    expect(ts['peers'], 2);
    expect(ts['ips'], ['100.64.0.15']);
  });

  test('the memoized uci map is not changed by the vpn filter', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/wireguard']);
    final source = sourceFor(ubus);
    final first = await source.module('vpn');
    final second = await source.module('vpn');
    expect(
      ((first.data!.raw['configs'] as Map)['network'] as Map).keys.toSet(),
      ((second.data!.raw['configs'] as Map)['network'] as Map).keys.toSet(),
    );
  });
}
