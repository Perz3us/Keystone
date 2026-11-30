// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_writer.dart';

import '../system_backup_upgrade/support.dart';

const _dhcp = <String, Map<String, Object?>>{
  'pool': {'.type': 'dhcp', 'interface': 'lan'},
  'h1': {'.type': 'host', 'mac': 'aa:bb:cc:dd:ee:01', 'ip': '192.168.1.5'},
  'h2': {
    '.type': 'host',
    'mac': ['AA:BB:CC:DD:EE:01', 'aa:bb:cc:dd:ee:09'],
    'ip': '192.168.1.50',
  },
  'h3': {'.type': 'host', 'mac': 'aa:bb:cc:dd:ee:02', 'ip': '192.168.1.6'},
};

typedef W = ({DhcpWriter w, FakeUbus ubus});

W make({Handler? handler}) {
  final ubus = FakeUbus(
    handler ??
        (name, params) {
          if (name.startsWith('uci.') ||
              name.startsWith('rc.') ||
              name.startsWith('session.')) {
            return <String, Object?>{};
          }
          return null;
        },
  );
  return (
    w: DhcpWriter(
      null,
      WriteQueue(),
      false,
      ubus: ubus,
      safe: () => SafeApply(
        ubus: ubus,
        pin: () {},
        unpin: () {},
        signIn: () async {},
        sleep: (_) async {},
      ),
    ),
    ubus: ubus,
  );
}

void main() {
  test('save updates the first match and deletes the duplicates', () async {
    final a = make();
    final r = await a.w.saveLease(
      _dhcp,
      mac: 'aa-bb-cc-dd-ee-01',
      ip: '192.168.1.6',
      name: 'phone',
      leasetime: '12h',
    );
    expect(r, isNot(ApplyResult.rolledBack));
    final staged = [
      for (final c in a.ubus.log)
        if (c.name == 'uci.delete' ||
            c.name == 'uci.set' ||
            c.name == 'uci.add')
          '${c.name} ${c.params['section'] ?? c.params['type']}',
    ];
    expect(staged, ['uci.delete h2', 'uci.delete h3', 'uci.set h1']);
    final set = a.ubus.log.firstWhere((c) => c.name == 'uci.set');
    expect(set.params['values'], {
      'name': 'phone',
      'mac': 'AA:BB:CC:DD:EE:01',
      'ip': '192.168.1.6',
      'leasetime': '12h',
    });
    expect(a.ubus.names, contains('uci.apply'));
    expect(a.ubus.names.last, 'rc.init');
    expect(a.ubus.log.last.params, {'name': 'dnsmasq', 'action': 'reload'});
    expect(a.ubus.names, isNot(contains('file.exec')));
  });

  test('add when nothing matches', () async {
    final a = make();
    await a.w.saveLease(
      _dhcp,
      mac: 'aa:bb:cc:dd:ee:77',
      ip: '192.168.1.77',
      name: 'tv',
    );
    final add = a.ubus.log.firstWhere((c) => c.name == 'uci.add');
    expect(add.params['type'], 'host');
    expect(a.ubus.names, isNot(contains('uci.set')));
  });

  test('remove deletes every section with that MAC', () async {
    final a = make();
    await a.w.removeLease(_dhcp, 'AA:BB:CC:DD:EE:01');
    expect(
      [
        for (final c in a.ubus.log)
          if (c.name == 'uci.delete') c.params['section'],
      ],
      ['h1', 'h2'],
    );
  });

  test('a staged failure reverts and nothing is applied', () async {
    final a = make(
      handler: (name, _) =>
          name == 'uci.set' ? CoreError.denied() : <String, Object?>{},
    );
    await expectLater(
      a.w.saveLease(
        _dhcp,
        mac: 'aa:bb:cc:dd:ee:02',
        ip: '192.168.1.6',
        name: 'x',
      ),
      throwsA(isA<CoreError>()),
    );
    expect(a.ubus.names, contains('uci.revert'));
    expect(a.ubus.names, isNot(contains('uci.apply')));
  });

  test('bad input never reaches the router', () async {
    final a = make();
    expect(
      () => a.w.saveLease(_dhcp, mac: 'zz', ip: '192.168.1.6', name: 'x'),
      throwsArgumentError,
    );
    expect(
      () => a.w.saveLease(
        _dhcp,
        mac: 'aa:bb:cc:dd:ee:02',
        ip: '1.2.3',
        name: 'x',
      ),
      throwsArgumentError,
    );
    expect(
      () => a.w.saveLease(
        _dhcp,
        mac: 'aa:bb:cc:dd:ee:02',
        ip: '192.168.1.6',
        name: 'x',
        leasetime: '1h; reboot',
      ),
      throwsArgumentError,
    );
    expect(a.ubus.log, isEmpty);
  });

  test('old rpcd without confirm still saves, unprotected', () async {
    final a = make();
    final r = await a.w.saveLease(
      _dhcp,
      mac: 'aa:bb:cc:dd:ee:02',
      ip: '192.168.1.6',
      name: 'x',
    );
    expect(r, ApplyResult.unprotected);
    expect(
      a.ubus.log.firstWhere((c) => c.name == 'uci.apply').params['rollback'],
      isFalse,
    );
    expect(a.ubus.names.last, 'rc.init');
  });
}
