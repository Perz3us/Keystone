// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/vpn_connectivity/vpn_models.dart';
import 'package:keystone/modules/vpn_connectivity/vpn_provider.dart';
import 'package:keystone/modules/vpn_connectivity/vpn_writer.dart';

import '../services_system/support.dart';
import '../system_backup_upgrade/support.dart' show Handler;
import 'support.dart';

Map<String, Object?> _data() => {
  'configs': {
    'openvpn': {
      'office': sec('openvpn', {'enabled': '0'}),
    },
    'cloudflared': {
      'main': sec('cloudflared', {'enabled': '1'}),
    },
  },
  'status': {
    'openvpn': {'running': false, 'instances': <String>[]},
    'services': {'cloudflared': true},
  },
};

const _office = VpnItem(
  kind: VpnKind.openvpn,
  id: 'office',
  title: 'OpenVPN · office',
  line: 'Off',
  on: false,
);

Rig _rig(ModSource src, {bool reviewer = false, Handler? handler}) {
  final r = rig(source: src, reviewer: reviewer, handler: handler);
  return r;
}

VpnNotifier _n(Rig r) {
  final n = r.c.read(vpnProvider('r1').notifier);
  n.writerFor = () =>
      VpnWriter(null, WriteQueue(), r.app.reviewer, ubus: r.ubus);
  n.busFor = () => r.ubus;
  return n;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a switch does nothing until the router has answered', () async {
    final gate = Completer<void>();
    final r = _rig(ModSource('vpn', data: _data())..gate = gate);
    r.c.listen(vpnProvider('r1'), (_, _) {});
    final n = _n(r);
    expect(r.c.read(vpnProvider('r1')).loading, isTrue);
    expect(await n.toggle(_office, true), isFalse);
    expect(r.ubus.log, isEmpty);
    gate.complete();
    await settle();
    expect(r.c.read(vpnProvider('r1')).ready, isTrue);
  });

  test('turning a client on writes, then reads the module again', () async {
    final r = _rig(ModSource('vpn', data: _data()));
    r.c.listen(vpnProvider('r1'), (_, _) {});
    await settle();
    final n = _n(r);
    expect(r.c.read(vpnProvider('r1')).items.map((i) => i.title), [
      'OpenVPN · office',
      'Cloudflare Tunnel',
    ]);
    expect(await n.toggle(_office, true), isTrue);
    expect(r.ubus.names, ['uci.set', 'uci.commit', 'rc.init']);
    expect(r.source.calls.where((c) => c == 'module vpn'), hasLength(2));
    expect(r.c.read(vpnProvider('r1')).pending, isEmpty);
  });

  test('WireGuard and unknown clients are refused', () async {
    final r = _rig(ModSource('vpn', data: _data()));
    r.c.listen(vpnProvider('r1'), (_, _) {});
    await settle();
    final n = _n(r);
    const wg = VpnItem(
      kind: VpnKind.wireguard,
      id: 'wg0',
      title: 'WireGuard · wg0',
      line: 'On',
    );
    const ghost = VpnItem(
      kind: VpnKind.openvpn,
      id: 'ghost',
      title: 'OpenVPN · ghost',
      line: 'Off',
      on: false,
    );
    expect(await n.toggle(wg, true), isFalse);
    expect(await n.toggle(ghost, true), isFalse);
    expect(r.ubus.log, isEmpty);
  });

  test('leaving the screen mid-write still finishes the write', () async {
    final hold = Completer<void>();
    final r = _rig(
      ModSource('vpn', data: _data()),
      handler: (name, p) async {
        if (name == 'rc.init') await hold.future;
        return name.startsWith('uci.') || name == 'rc.init'
            ? <String, Object?>{}
            : null;
      },
    );
    final sub = r.c.listen(vpnProvider('r1'), (_, _) {});
    await settle();
    final n = _n(r);
    final done = n.toggle(_office, true);
    await settle();
    sub.close();
    await settle();
    hold.complete();
    expect(await done, isTrue);
    expect(r.ubus.names, ['uci.set', 'uci.commit', 'rc.init']);
  });

  test('an agent reply without NextDNS reads that config itself', () async {
    final r = _rig(
      ModSource('vpn', data: _data(), origin: Origin.agent),
      handler: (name, p) => name == 'uci.get' && p['config'] == 'nextdns'
          ? <String, Object?>{
              'values': {
                'main': {'.type': 'nextdns', 'enabled': '1'},
              },
            }
          : null,
    );
    r.c.listen(vpnProvider('r1'), (_, _) {});
    _n(r);
    await settle();
    expect(r.ubus.names, ['uci.get']);
    expect(
      r.c.read(vpnProvider('r1')).items.map((i) => i.title),
      contains('NextDNS'),
    );
  });

  test('reviewer mode flips the switch with no router calls', () async {
    final r = _rig(ModSource('vpn', data: _data()), reviewer: true);
    r.c.listen(vpnProvider('r1'), (_, _) {});
    await settle();
    final n = _n(r);
    expect(await n.toggle(_office, true), isTrue);
    await settle();
    expect(r.ubus.log, isEmpty);
    final office = r.c.read(vpnProvider('r1')).items.first;
    expect(office.on, isTrue);
    expect(office.line, 'Connected');
  });
}
