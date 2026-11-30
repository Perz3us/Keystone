// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/modules/services_system/services_models.dart';
import 'package:keystone/modules/services_system/services_parse.dart';

ModuleData _d({Map<String, Object?>? configs, Map<String, Object?>? status}) =>
    ModuleData.fromJson({
      'id': 'services',
      'configs': ?configs,
      'status': ?status,
    });

void main() {
  test('services from the module reply, with and without running', () {
    final s = parseServices(
      _d(
        status: {
          'services': [
            {'name': 'dnsmasq', 'enabled': true, 'running': true},
            {'name': 'sqm', 'enabled': false, 'running': false},
            {'name': 'ddns', 'enabled': true},
            {'name': 'x'},
            {'enabled': true},
            'junk',
          ],
        },
      ),
    );
    expect(s.map((e) => e.name), ['dnsmasq', 'sqm', 'ddns', 'x']);
    expect(s[2].running, isTrue);
    expect(s[3].running, isFalse);
    expect(parseServices(_d()), isEmpty);
    expect(parseServices(null), isEmpty);
  });

  test('cron text: comments, blanks, CRLF, short lines and order', () {
    final lines = parseCron(
      _d(
        status: {
          'cron':
              '# a note about this file\r\n'
              '\n'
              '# 0 1 * * * zeta\n'
              '0 4 * * * beta\r\n'
              '*/5 * * * * alpha\n'
              'reboot now\n'
              '30 2 * * * . /usr/share/keystone-history/common.sh && ks_restart_guarded router # keystone-restart\n',
        },
      ),
    );
    expect(lines.first.isTask, isFalse);
    expect(lines.first.raw, '# a note about this file');
    final tasks = lines.where((l) => l.isTask).toList();
    expect(tasks.last.command, 'zeta');
    expect(tasks.last.off, isTrue);
    expect(tasks.where((t) => !t.off).map((t) => t.command), [
      '. /usr/share/keystone-history/common.sh && ks_restart_guarded router # keystone-restart',
      'alpha',
      'beta',
      'reboot now',
    ]);
    final short = tasks.firstWhere((t) => t.command == 'reboot now');
    expect(short.expression, '');
    expect(short.line, 'reboot now');
    expect(parseCron(_d()), isEmpty);
  });

  test('ddns missing config means not installed', () {
    expect(parseDdns(_d(), const []).installed, isFalse);
  });

  test('ddns on from global, else the service, else the names', () {
    ModuleData cfg(Map<String, Object?> ddns) => _d(configs: {'ddns': ddns});
    final named = {
      'a': {'.type': 'service', 'enabled': '1'},
      'b': {'.type': 'service', 'enabled': '0', 'domain': 'b.example.com'},
    };
    final withGlobal = parseDdns(
      cfg({
        'global': {'.type': 'ddns', 'is_enabled': '0'},
        ...named,
      }),
      const [],
    );
    expect(withGlobal.on, isFalse);
    expect(withGlobal.hasGlobal, isTrue);
    expect(withGlobal.names.map((n) => n.name), ['a', 'b']);
    final svc = parseDdns(cfg({'b': named['b']!}), const [
      RouterService(name: 'ddns', enabled: true, running: false),
    ]);
    expect(svc.on, isTrue);
    expect(svc.hasGlobal, isFalse);
    expect(parseDdns(cfg(named), const []).on, isTrue);
    expect(parseDdns(cfg({'b': named['b']!}), const []).on, isFalse);
    final noFlag = parseDdns(
      cfg({
        'global': {'.type': 'ddns'},
      }),
      const [RouterService(name: 'ddns', enabled: false, running: false)],
    );
    expect(noFlag.hasGlobal, isTrue);
    expect(noFlag.on, isFalse);
  });

  test('ddns option defaults and the masked password', () {
    final n = DdnsName.read('x', {'password': '__set__', 'use_https': 'no'});
    expect(n.password, '');
    expect(n.enabled, isTrue);
    expect(n.service, 'cloudflare.com-v4');
    expect(n.interface, 'wan');
    expect(n.ipSource, 'web');
    expect(n.ipNetwork, 'wan');
    expect(n.ipUrl, 'http://checkip.dyndns.com');
    expect(n.https, isFalse);
    expect(n.checkInterval, 10);
    expect(n.checkUnit, 'minutes');
    expect(n.forceInterval, 24);
    expect(n.forceUnit, 'hours');
    expect(DdnsName.read('y', {'enabled': 'true'}).enabled, isTrue);
    expect(DdnsName.read('y', {'enabled': '0'}).enabled, isFalse);
  });

  test('values only carry the options for the chosen source and service', () {
    const n = DdnsName(name: 'x', ipSource: 'interface', ipInterface: 'wwan0');
    final v = n.values();
    expect(v['ip_interface'], 'wwan0');
    expect(v.containsKey('ip_url'), isFalse);
    expect(v.containsKey('update_url'), isFalse);
    expect(n.values(withPassword: false).containsKey('password'), isFalse);
    const c = DdnsName(name: 'x', service: 'custom', updateUrl: 'https://u');
    expect(c.values()['update_url'], 'https://u');
    expect(c.values()['ip_url'], 'http://checkip.dyndns.com');
  });

  test('a new name takes the first free section name', () {
    expect(const DdnsState().freeName(), 'myddns_ipv4');
    expect(
      const DdnsState(names: [DdnsName(name: 'myddns_ipv4')]).freeName(),
      'myddns_ipv4_2',
    );
    expect(
      const DdnsState(
        names: [
          DdnsName(name: 'myddns_ipv4'),
          DdnsName(name: 'myddns_ipv4_2'),
        ],
      ).freeName(),
      'myddns_ipv4_3',
    );
  });
}
