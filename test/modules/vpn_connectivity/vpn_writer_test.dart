// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/vpn_connectivity/vpn_writer.dart';

import '../system_backup_upgrade/support.dart';

VpnWriter _w(FakeUbus u, {bool reviewer = false}) =>
    VpnWriter(null, WriteQueue(), reviewer, ubus: u);

Object? _ok(String name, Json params) =>
    name.startsWith('uci.') || name == 'rc.init' ? <String, Object?>{} : null;

List<String> _steps(FakeUbus u) => [
  for (final c in u.log)
    switch (c.name) {
      'uci.set' =>
        'set ${c.params['config']}.${c.params['section']} ${c.params['values']}',
      'uci.commit' || 'uci.revert' => '${c.name} ${c.params['config']}',
      'rc.init' => 'rc ${c.params['name']} ${c.params['action']}',
      'file.exec' => 'exec ${c.command} ${c.args.join(' ')}',
      _ => c.name,
    },
];

void main() {
  test('turning one OpenVPN client off restarts the others', () async {
    final u = FakeUbus(_ok);
    await _w(u).openvpn('office', false, othersOn: true);
    expect(_steps(u), [
      'set openvpn.office {enabled: 0}',
      'uci.commit openvpn',
      'rc openvpn restart',
    ]);
  });

  test('the last OpenVPN client off stops the service', () async {
    final u = FakeUbus(_ok);
    await _w(u).openvpn('office', false, othersOn: false);
    expect(_steps(u).last, 'rc openvpn stop');
  });

  test('a failed save is reverted and nothing is restarted', () async {
    final u = FakeUbus(
      (name, p) => name == 'uci.set' ? CoreError.denied() : _ok(name, p),
    );
    await expectLater(
      _w(u).openvpn('office', true, othersOn: false),
      throwsA(isA<CoreError>()),
    );
    expect(_steps(u), [
      'set openvpn.office {enabled: 1}',
      'uci.revert openvpn',
    ]);
  });

  test('a strange section name is refused before any call', () async {
    final u = FakeUbus(_ok);
    expect(
      () => _w(u).openvpn('x; reboot', true, othersOn: false),
      throwsArgumentError,
    );
    expect(() => _w(u).nextdns(true, section: null), throwsArgumentError);
    expect(u.log, isEmpty);
  });

  test(
    'NextDNS off stops it and restarts dnsmasq, leaving dhcp alone',
    () async {
      final u = FakeUbus(_ok);
      await _w(u).nextdns(false, section: 'main');
      expect(_steps(u), [
        'rc nextdns stop',
        'rc nextdns disable',
        'set nextdns.main {enabled: 0}',
        'uci.commit nextdns',
        'rc dnsmasq restart',
      ]);
    },
  );

  test('NextDNS on sets it up and starts at boot', () async {
    final u = FakeUbus(_ok);
    await _w(u).nextdns(true, section: 'main');
    expect(_steps(u), [
      'set nextdns.main {enabled: 1, setup_router: 1, listen: 127.0.0.1:5342}',
      'uci.commit nextdns',
      'rc nextdns enable',
      'rc nextdns start',
    ]);
  });

  test('Tailscale on starts the service, then brings the link up', () async {
    final u = FakeUbus(
      (name, p) => name == 'file.stat' && p['path'] == '/usr/bin/tailscale'
          ? <String, Object?>{'type': 'file'}
          : name == 'file.exec'
          ? execOk()
          : _ok(name, p),
    );
    await _w(u).tailscale(true, section: 'settings');
    expect(_steps(u), [
      'set tailscale.settings {enabled: 1}',
      'uci.commit tailscale',
      'rc tailscale enable',
      'rc tailscale start',
      'file.stat',
      'file.stat',
      'exec /usr/bin/tailscale up',
    ]);
  });

  test('Tailscale off without the cli still stops the service', () async {
    final u = FakeUbus(_ok);
    await _w(u).tailscale(false);
    expect(_steps(u), [
      'file.stat',
      'file.stat',
      'rc tailscale stop',
      'rc tailscale disable',
    ]);
  });

  test('Cloudflared follows the switch at boot too', () async {
    final u = FakeUbus(_ok);
    await _w(u).cloudflared(false, section: 'main');
    expect(_steps(u), [
      'set cloudflared.main {enabled: 0}',
      'uci.commit cloudflared',
      'rc cloudflared stop',
      'rc cloudflared disable',
    ]);
  });

  test('reviewer mode makes no calls', () async {
    final u = FakeUbus(_ok);
    await _w(u, reviewer: true).cloudflared(true, section: 'main');
    expect(u.log, isEmpty);
  });
}
