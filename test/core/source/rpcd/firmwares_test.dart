import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/rpcd_source.dart';
import 'package:keystone/core/source/source.dart';

import 'fixture_ubus.dart';

const String _mac = '20:47:da:aa:bb:03';

List<(String, Future<Reply<Object>> Function(RpcdSource))> _methods() => [
  ('info', (s) => s.info()),
  ('home', (s) => s.home()),
  ('devices', (s) => s.devices(offline: true)),
  ('device', (s) => s.device(_mac)),
  ('wifi', (s) => s.wifi()),
  ('wifi_key', (s) => s.wifiKey('default_radio0')),
  ('modem', (s) => s.modem(full: true)),
  ('router', (s) => s.router()),
  ('network', (s) => s.network()),
  ('traffic live', (s) => s.traffic('live')),
  ('traffic billing', (s) => s.traffic('billing')),
  for (final id in const [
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
  ])
    ('module $id', (s) => s.module(id)),
  ('diag', (s) => s.diag('ping', '127.0.0.1', count: 1)),
];

Future<void> _everyMethod(
  FixtureUbus ubus, {
  Set<AgentErrorCode> allowed = const {
    AgentErrorCode.unsupported,
    AgentErrorCode.notFound,
  },
  Set<String> mustWork = const {'info', 'home', 'devices', 'network', 'router'},
}) async {
  final worked = <String>{};
  for (final (name, call) in _methods()) {
    try {
      final reply = await call(sourceFor(ubus));
      final raw = (reply.data as dynamic).raw as Map<String, Object?>;
      expect(raw, isNotNull, reason: name);
      worked.add(name);
    } on CoreError catch (error) {
      final ok =
          error.kind == CoreErrorKind.notFound ||
          error.kind == CoreErrorKind.denied ||
          (error.kind == CoreErrorKind.agent &&
              allowed.contains(error.agentCode));
      expect(ok, isTrue, reason: '$name threw $error');
    }
  }
  expect(worked, containsAll(mustWork));
  expectReadOnly(ubus);
}

void main() {
  test(
    'OpenWrt 21.02 style router (swconfig, opkg, fw3, no hostapd)',
    () async {
      final ubus = FixtureUbus(overlays: ['old_2107']);
      await _everyMethod(ubus);
      final info = (await sourceFor(ubus).info()).data!;
      expect(info.pkg, PkgEngine.opkg);
      expect(info.firewall, FirewallKind.fw3);
      expect(ubus.calls('hostapd.phy0-ap0.get_clients'), isEmpty);
      expect(ubus.calls('luci.getUnixtime'), isEmpty);
      expect(ubus.log.where((c) => c.method == 'scan'), isEmpty);
      final devices = (await sourceFor(ubus).devices(offline: true)).data!;
      expect(devices.devices, isNotEmpty);
      expect(devices.devices.any((d) => d.raw['signal'] != null), isTrue);
    },
  );

  test('18.06 style router with no luci and no luci-rpc', () async {
    final ubus = FixtureUbus(overlays: ['old_1806']);
    await _everyMethod(ubus);
    expect(
      ubus.log.where((c) => c.object == 'luci' || c.object == 'luci-rpc'),
      isEmpty,
    );
    final devices = (await sourceFor(ubus).devices(offline: true)).data!;
    expect(devices.devices, isNotEmpty);
    expect(devices.devices.first.raw['name'], isNotNull);
    final net =
        (await sourceFor(ubus).network()).data!.raw['interfaces'] as List;
    expect(net, isNotEmpty);
  });

  test('router with no Wi-Fi and no modem', () async {
    final ubus = FixtureUbus(overlays: ['no_wifi_no_modem']);
    await _everyMethod(ubus);
    final wifi = (await sourceFor(ubus).wifi()).data!;
    expect(wifi.radios, isEmpty);
    expect(wifi.networks, isEmpty);
    final home = await sourceFor(ubus).home();
    expect(home.errors['modem'], SectionError.missing);
    final traffic = sourceFor(ubus).traffic('live');
    await expectLater(
      traffic,
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.unsupported,
        ),
      ),
    );
  });

  test('login where file and uci get are denied still answers', () async {
    final ubus = FixtureUbus(overlays: ['denied_partial']);
    await _everyMethod(
      ubus,
      mustWork: const {'info', 'home', 'devices', 'network', 'router', 'wifi'},
    );
    final devices = await sourceFor(ubus).devices(offline: true);
    expect(devices.errors['neighbours'], SectionError.denied);
    expect(devices.data!.devices, isNotEmpty);
    final info = (await sourceFor(ubus).info()).data!;
    expect(info.firewall, FirewallKind.fw4);
    await expectLater(
      sourceFor(ubus).wifiKey('default_radio0'),
      throwsA(
        isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.denied),
      ),
    );
  });

  test(
    'non-root login with only the luci-base ACLs fails with denied',
    () async {
      final ubus = FixtureUbus(overlays: ['denied']);
      for (final (name, call) in _methods()) {
        await expectLater(
          call(sourceFor(ubus)),
          throwsA(
            isA<CoreError>().having(
              (e) => e.kind,
              'kind',
              CoreErrorKind.denied,
            ),
          ),
          reason: name,
        );
      }
      expectReadOnly(ubus);
    },
  );

  test('status 2, 3 and 4 on every optional call never fail a reply', () async {
    for (final status in [2, 3, 4]) {
      final ubus = FixtureUbus(
        statuses: {
          'luci.bandix.getStatus': status,
          'luci-rpc.getHostHints': status,
          'luci-rpc.getDHCPLeases': status,
          'keystone.history.info': status,
          'keystone.devices.usage': status,
          'iwinfo.info': status,
          'iwinfo.freqlist': status,
          'luci.getMountPoints': status,
          'luci.getFeatures': status,
        },
      );
      final home = await sourceFor(ubus).home();
      expect(home.data!.raw.containsKey('internet'), isTrue);
      expect(
        (await sourceFor(ubus).devices(offline: true)).data!.devices,
        isNotEmpty,
      );
      expect((await sourceFor(ubus).router()).data!.raw['mem'], isNotNull);
      expect((await sourceFor(ubus).wifi()).data!.radios, isNotEmpty);
      expect(
        (await sourceFor(ubus).info()).data!.pkg,
        isNot(PkgEngine.unknown),
      );
    }
  });

  test('missing numeric fields and string numbers are tolerated', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/loose_types']);
    final router = (await sourceFor(ubus).router()).data!.raw;
    expect(router['uptime'], 100);
    expect((router['load'] as List).first, 1);
    final home = (await sourceFor(ubus).home()).data!.raw;
    expect(home.containsKey('wan_bytes'), isFalse);
  });

  test('the fallback never logs or prints', () {
    final files = Directory(
      'lib/core/source/rpcd',
    ).listSync().whereType<File>();
    for (final file in files) {
      final text = file.readAsStringSync();
      expect(text, isNot(contains('core/log.dart')), reason: file.path);
      expect(text, isNot(contains('print(')), reason: file.path);
      expect(text, isNot(contains('developer')), reason: file.path);
    }
  });
}
