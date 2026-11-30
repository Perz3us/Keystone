// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/adguard_home/data/router_dns.dart';

const Set<String> _router = {
  '127.0.0.1',
  'localhost',
  '::1',
  '0.0.0.0',
  '192.168.1.1',
};

LoopCheck _loop(
  List<String> lines, {
  Set<String> extra = const {},
  int port = 53,
}) => checkLoop(lines, {..._router, ...extra}, port);

void main() {
  group('server entries', () {
    test('plain, port, brackets', () {
      expect(parseServer('1.1.1.1').host, '1.1.1.1');
      expect(parseServer('1.1.1.1').port, 53);
      expect(parseServer('127.0.0.1#5353').port, 5353);
      expect(parseServer('[::1]#5353').host, '::1');
    });

    test('conditional, local-only, default servers, malformed', () {
      final cond = parseServer('/lan/10.0.0.1#54');
      expect(cond.conditional, isTrue);
      expect(cond.host, '10.0.0.1');
      expect(cond.port, 54);
      expect(parseServer('/lan/').host, isNull);
      expect(parseServer('/lan/').malformed, isFalse);
      expect(parseServer('/lan/#').host, isNull);
      expect(parseServer('/lan').malformed, isTrue);
      expect(parseServer('').malformed, isTrue);
    });
  });

  group('targets AdGuard', () {
    test('loopback names are equivalent', () {
      expect(targetsAdGuard('localhost', '127.0.0.1'), isTrue);
      expect(targetsAdGuard('::1', '127.0.0.1'), isTrue);
      expect(targetsAdGuard('127.0.0.1', 'localhost'), isTrue);
      expect(targetsAdGuard('192.168.1.1', '127.0.0.1'), isFalse);
    });

    test('the port must match', () {
      expect(targetsAdGuard('127.0.0.1#5353', '127.0.0.1#5353'), isTrue);
      expect(targetsAdGuard('127.0.0.1', '127.0.0.1#5353'), isFalse);
      expect(targetsAdGuard('127.0.0.1#5354', '127.0.0.1#5353'), isFalse);
    });

    test('ipv6 forms normalise and case is ignored', () {
      expect(targetsAdGuard('[fd00:0:0:0:0:0:0:1]', 'fd00::1'), isTrue);
      expect(targetsAdGuard('FD00::1', 'fd00::1'), isTrue);
      expect(targetsAdGuard('fd00::2', 'fd00::1'), isFalse);
      expect(targetsAdGuard('PI.Lan', 'pi.lan'), isTrue);
    });

    test('conditional entries with a host count, local-only ones do not', () {
      expect(targetsAdGuard('/x.lan/127.0.0.1', '127.0.0.1'), isTrue);
      expect(targetsAdGuard('/x.lan/', '127.0.0.1'), isFalse);
      expect(targetsAdGuard('/x.lan/#', '127.0.0.1'), isFalse);
    });
  });

  group('loop detection', () {
    test('router address on the dnsmasq port is a loop', () {
      final r = _loop(['192.168.1.1']);
      expect(r.loop, contains('infinite resolution loop'));
      expect(_loop(['127.0.0.1:53']).loop, isNotNull);
      expect(_loop(['tls://127.0.0.1']).loop, isNotNull);
      expect(_loop(['[::1]:53']).loop, isNotNull);
      expect(_loop(['localhost#53']).loop, isNotNull);
    });

    test('mutual conditional loop', () {
      final r = _loop(['[/lan/]192.168.1.1']);
      expect(r.loop, contains('circular forwarding loop'));
      expect(r.loop, contains('"lan"'));
      expect(_loop(['/lan/192.168.1.1']).loop, isNotNull);
    });

    test('independent forwarders are fine', () {
      expect(
        _loop(['[/lan/]10.0.0.9', '[/in-addr.arpa/]10.0.0.9']).loop,
        isNull,
      );
      expect(_loop(['1.1.1.1', '8.8.8.8', 'tls://dns.google']).loop, isNull);
    });

    test('a custom port is only an advisory', () {
      final r = _loop(['127.0.0.1:5353']);
      expect(r.loop, isNull);
      expect(r.advisory, contains('targets a local service on port 5353'));
      expect(r.advisory, contains('port 53'));
    });

    test('dnsmasq on another port flips what counts as a loop', () {
      expect(_loop(['127.0.0.1:5353'], port: 5353).loop, isNotNull);
      expect(_loop(['127.0.0.1'], port: 5353).loop, isNull);
    });

    test('block-only entries and comments are skipped', () {
      expect(
        _loop(['[/ads.com/]#', '[/x/]', '# 127.0.0.1', '! x', '/y/#']).loop,
        isNull,
      );
      expect(_loop(["[/z/]''"]).advisory, isNull);
    });

    test('malformed conditionals give one advisory', () {
      expect(_loop(['[/lan/10.0.0.1']).advisory, contains('is malformed'));
      expect(_loop(['/lan']).advisory, contains('is malformed'));
    });

    test('router ipv6 lan addresses are detected', () {
      final lan = {'fd12:3456::1'};
      expect(_loop(['[fd12:3456::1]:53'], extra: lan).loop, isNotNull);
      expect(_loop(['fd12:3456:0:0:0:0:0:1'], extra: lan).loop, isNotNull);
      expect(_loop(['2001:4860:4860::8888'], extra: lan).loop, isNull);
      expect(_loop(['[2001:4860:4860::8888]:53'], extra: lan).sawV6, isTrue);
    });

    test('a hash port does not flag public hosts', () {
      expect(_loop(['9.9.9.9#53', 'dns.quad9.net#853']).loop, isNull);
      expect(_loop(['9.9.9.9#53']).advisory, isNull);
    });
  });

  group('dnat and dnsmasq', () {
    Section redirect(Object? port, {Object? target = 'DNAT'}) => {
      '.type': 'redirect',
      'src_dport': port,
      'target': ?target,
    };

    test('port formats', () {
      expect(hasDnat([redirect(53)]), isTrue);
      expect(hasDnat([redirect('53')]), isTrue);
      expect(
        hasDnat([
          redirect(['80', '53']),
        ]),
        isTrue,
      );
      expect(hasDnat([redirect('80, 53')]), isTrue);
      expect(hasDnat([redirect('53 5353')]), isTrue);
    });

    test('an omitted target is DNAT, other ports and targets are not', () {
      expect(hasDnat([redirect(53, target: null)]), isTrue);
      expect(hasDnat([redirect(5353)]), isFalse);
      expect(hasDnat([redirect(53, target: 'SNAT')]), isFalse);
      expect(
        hasDnat([
          {'.type': 'rule', 'src_dport': 53},
        ]),
        isFalse,
      );
    });

    test('dnsmasq port and servers', () {
      expect(dnsmasqPort({'port': 5353}), 5353);
      expect(dnsmasqPort({'port': '5353'}), 5353);
      expect(dnsmasqPort({}), 53);
      expect(dnsmasqPort(null), 53);
      expect(serversOf({'server': '1.1.1.1'}), ['1.1.1.1']);
      expect(
        serversOf({
          'server': ['1.1.1.1', ' ', '/x/2.2.2.2'],
        }),
        ['1.1.1.1', '/x/2.2.2.2'],
      );
      expect(
        dnsmasqSection([
          {'.type': 'dhcp'},
          {'.type': 'dnsmasq', '.name': 'cfg1'},
        ])!['.name'],
        'cfg1',
      );
    });
  });

  group('forwarded and conflict', () {
    Routing run({
      bool local = true,
      bool running = true,
      int dnsPort = 53,
      int dnsmasq = 53,
      List<String> servers = const [],
      bool dnat = false,
      int lookups = 10,
      bool clients = false,
    }) => routing(
      local: local,
      running: running,
      dnsPort: dnsPort,
      dnsmasqPort: dnsmasq,
      servers: servers,
      dnat: dnat,
      lookups: lookups,
      clientsSeen: clients,
    );

    test('forwarder with traffic', () {
      expect(run(dnsPort: 5353, servers: ['127.0.0.1#5353']).forwarded, isTrue);
    });

    test('forwarder without traffic is not forwarded', () {
      expect(
        run(dnsPort: 5353, servers: ['127.0.0.1#5353'], lookups: 0).forwarded,
        isFalse,
      );
      expect(
        run(
          dnsPort: 5353,
          servers: ['127.0.0.1#5353'],
          lookups: 0,
          clients: true,
        ).forwarded,
        isTrue,
      );
    });

    test('adguard primary on 53 with dnsmasq elsewhere', () {
      expect(run(dnsmasq: 5353).forwarded, isTrue);
      expect(run(dnsmasq: 5353, servers: ['127.0.0.1']).forwarded, isTrue);
    });

    test('dnat counts, conflict without it', () {
      expect(run(dnat: true).forwarded, isTrue);
      final clash = run();
      expect(clash.conflict, isTrue);
      expect(clash.forwarded, isFalse);
    });

    test('stopped and external never forward', () {
      expect(run(running: false, dnsmasq: 5353).forwarded, isFalse);
      expect(run(local: false, dnsmasq: 5353).forwarded, isFalse);
      expect(run(local: false).conflict, isFalse);
    });
  });

  group('configure preflight', () {
    ConfigurePreflight plan({
      String host = '127.0.0.1',
      int dnsPort = 53,
      int dnsmasq = 53,
      bool dnat = true,
      List<String>? upstreams = const ['1.1.1.1'],
      Object? error,
      bool v6 = true,
    }) => planConfigure(
      host: host,
      dnsPort: dnsPort,
      local: true,
      dnsmasqPort: dnsmasq,
      servers: const [],
      dnat: dnat,
      routerAddresses: _router,
      v6Known: v6,
      upstreams: upstreams,
      upstreamError: error,
    );

    test('forwarder comes from the dns port', () {
      expect(plan().forwarder, '127.0.0.1');
      expect(plan(dnsPort: 5353).forwarder, '127.0.0.1#5353');
    });

    test('hostname warns but proceeds', () {
      final p = plan(host: 'pi.lan');
      expect(p.hostname, contains('is a hostname'));
      expect(p.canProceed, isTrue);
      expect(plan(host: '10.0.0.5').hostname, isNull);
      expect(plan(host: 'fd00::1').hostname, isNull);
    });

    test('loop blocks, advisory does not', () {
      expect(plan(upstreams: ['192.168.1.1']).canProceed, isFalse);
      final advisory = plan(upstreams: ['127.0.0.1:5353']);
      expect(advisory.canProceed, isTrue);
      expect(advisory.notes, hasLength(1));
    });

    test('port conflict blocks', () {
      final p = plan(dnat: false);
      expect(p.conflict, contains('Port conflict'));
      expect(p.canProceed, isFalse);
      expect(plan(dnat: false, dnsmasq: 5353).canProceed, isTrue);
    });

    test('unknown router ipv6 with an ipv6 upstream warns', () {
      final p = plan(upstreams: ['[2001:db8::1]:53'], v6: false);
      expect(p.notes.single, contains('did not list its IPv6 addresses'));
      expect(plan(upstreams: ['1.1.1.1'], v6: false).notes, isEmpty);
    });

    test('a failed upstream read warns, an empty one adds nothing', () {
      final p = plan(upstreams: null, error: 'boom');
      expect(p.notes.single, contains('Couldn\'t check for a DNS loop (boom)'));
      expect(p.canProceed, isTrue);
      expect(plan(upstreams: null).notes, isEmpty);
    });

    test('new servers keep or drop the old ones', () {
      const old = ['/lan/10.0.0.1', '8.8.8.8', '127.0.0.1', '9.9.9.9'];
      expect(configuredServers('127.0.0.1', old, keepOld: true), [
        '127.0.0.1',
        '/lan/10.0.0.1',
        '8.8.8.8',
        '9.9.9.9',
      ]);
      expect(configuredServers('127.0.0.1', old, keepOld: false), [
        '127.0.0.1',
        '/lan/10.0.0.1',
      ]);
    });
  });

  group('revert preflight', () {
    test('missing', () {
      final r = planRevert('127.0.0.1', ['8.8.8.8']);
      expect(r.state, RevertState.missing);
      expect(r.reason, contains('dnsmasq has no active forwarder'));
    });

    test('ambiguous', () {
      final r = planRevert('127.0.0.1', ['127.0.0.1', 'localhost', '8.8.8.8']);
      expect(r.state, RevertState.ambiguous);
      expect(r.reason, contains('127.0.0.1, localhost'));
    });

    test('single keeps the others in order', () {
      final r = planRevert('127.0.0.1', ['9.9.9.9', '127.0.0.1', '/a/1.1.1.1']);
      expect(r.canProceed, isTrue);
      expect(r.remaining, ['9.9.9.9', '/a/1.1.1.1']);
    });
  });
}
