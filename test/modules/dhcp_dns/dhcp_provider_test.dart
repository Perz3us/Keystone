// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_parse.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_provider.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_writer.dart';

import '../services_system/support.dart';

Map<String, Object?> _data({
  Map<String, Object?> extra = const {},
  bool dnsmasqRunning = true,
}) => {
  'configs': {
    'dhcp': {
      'd': sec('dnsmasq', {
        'server': ['127.0.0.1#5053'],
      }),
      'h': sec('host', {'mac': 'aa:bb:cc:dd:ee:05', 'ip': '192.168.1.5'}),
    },
    ...extra,
  },
  'status': {
    'services': [
      {'name': 'dnsmasq', 'enabled': true, 'running': dnsmasqRunning},
    ],
  },
};

const _proxy = {
  'p': {
    '.type': 'https-dns-proxy',
    'listen_port': '5053',
    'resolver_url': 'https://dns.quad9.net/dns-query',
  },
};

DhcpNotifier _n(Rig r) {
  final n = r.c.read(dhcpProvider('r1').notifier);
  n.busFor = () => r.ubus;
  n.writerFor = () =>
      DhcpWriter(null, WriteQueue(), r.app.reviewer, ubus: r.ubus);
  return n;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an agent reply with every config needs no extra reads', () async {
    final r = rig(
      source: ServicesSource(
        data: _data(
          extra: {
            for (final c in doConfigs) c: c == 'https-dns-proxy' ? _proxy : {},
          },
        ),
      ),
    );
    r.c.listen(dhcpProvider('r1'), (_, _) {});
    _n(r);
    await settle();
    expect(r.ubus.names, isEmpty);
    final st = r.c.read(dhcpProvider('r1'));
    expect(st.lookedUpBy, 'Quad9 (DoH) via 127.0.0.1#5053');
    expect(st.endpoint, 'https://dns.quad9.net/dns-query');
  });

  test(
    'a reply without them reads each missing config once over rpcd',
    () async {
      final r = rig(
        source: ServicesSource(data: _data()),
        handler: (name, params) => name == 'uci.get'
            ? (params['config'] == 'https-dns-proxy'
                  ? {'values': _proxy}
                  : CoreError.notFound())
            : null,
      );
      r.c.listen(dhcpProvider('r1'), (_, _) {});
      _n(r);
      await settle();
      expect(r.ubus.names, List.filled(doConfigs.length, 'uci.get'));
      expect(
        r.ubus.log.map((c) => c.params['config']).toSet(),
        doConfigs.toSet(),
      );
      expect(
        r.c.read(dhcpProvider('r1')).lookedUpBy,
        startsWith('Quad9 (DoH)'),
      );
    },
  );

  test('restart texts: stopped, failed and done', () async {
    final stopped = rig(
      source: ServicesSource(data: _data(dnsmasqRunning: false)),
    );
    stopped.c.listen(dhcpProvider('r1'), (_, _) {});
    final a = _n(stopped);
    await settle();
    expect(await a.restart(), notRunningText);
    expect(stopped.ubus.names, isNot(contains('rc.init')));

    final failing = rig(
      source: ServicesSource(data: _data()),
      handler: (name, _) => name == 'rc.init' ? CoreError.denied() : null,
    );
    failing.c.listen(dhcpProvider('r1'), (_, _) {});
    final b = _n(failing);
    await settle();
    expect(await b.restart(), startsWith("That didn't work: "));

    final ok = rig(
      source: ServicesSource(data: _data()),
      handler: (name, _) => name == 'rc.init' ? <String, Object?>{} : null,
    );
    ok.c.listen(dhcpProvider('r1'), (_, _) {});
    final c = _n(ok);
    await settle();
    expect(await c.restart(), 'Restarted.');
  });

  test('given out now uses the injected clock', () async {
    final r = rig(
      source: ServicesSource(
        data: _data(),
        devices_: [
          {
            'mac': 'aa:bb:cc:dd:ee:01',
            'ipv4': '192.168.1.20',
            'online': true,
            'lease': {'expires': 1000 + 7200},
          },
        ],
      ),
    );
    final n = r.c.read(dhcpProvider('r1').notifier);
    n.now = () => 1000;
    r.c.listen(dhcpProvider('r1'), (_, _) {});
    await settle();
    expect(r.c.read(dhcpProvider('r1')).given.single.secondsLeft, 7200);
  });

  test(
    'reviewer lease saves change the list in memory and send nothing',
    () async {
      final r = rig(source: ServicesSource(data: _data()), reviewer: true);
      r.c.listen(dhcpProvider('r1'), (_, _) {});
      final n = _n(r);
      await settle();
      expect(
        await n.saveLease(
          mac: 'aa:bb:cc:dd:ee:06',
          ip: '192.168.1.6',
          name: 'tv',
        ),
        isTrue,
      );
      await settle();
      expect(r.c.read(dhcpProvider('r1')).fixed.map((f) => f.ip), [
        '192.168.1.5',
        '192.168.1.6',
      ]);
      expect(await n.removeLease('aa:bb:cc:dd:ee:05'), isTrue);
      await settle();
      expect(r.c.read(dhcpProvider('r1')).fixed.map((f) => f.ip), [
        '192.168.1.6',
      ]);
      expect(r.ubus.log, isEmpty);
    },
  );

  test(
    'lease writes wait for the router data instead of acting on nothing',
    () async {
      final src = ServicesSource(data: _data())..gate = Completer<void>();
      final r = rig(source: src);
      final n = _n(r);
      expect(await n.removeLease('aa:bb:cc:dd:ee:05'), isFalse);
      expect(
        await n.saveLease(
          mac: 'aa:bb:cc:dd:ee:06',
          ip: '192.168.1.6',
          name: 'x',
        ),
        isFalse,
      );
      expect(r.ubus.log, isEmpty);
    },
  );
}
