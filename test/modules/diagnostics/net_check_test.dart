// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/modules/diagnostics/net_check.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';

import '../system_backup_upgrade/support.dart' show FakeUbus, execOk;
import 'fakes.dart';

Json mtuReply(
  String name,
  Json params, {
  int works = 1472,
  bool busybox = false,
}) {
  final args = (params['params'] as List).cast<String>();
  if (busybox && args.contains('-M')) {
    return {
      'code': 1,
      'stdout': '',
      'stderr': 'ping: invalid option -- M\nBusyBox v1.36 usage: ping',
    };
  }
  final size = int.parse(args[args.indexOf('-s') + 1]);
  if (size <= works) return execOk(pingOk('1.1.1.1', sent: 1, got: 1));
  return {'code': 1, 'stdout': '', 'stderr': 'ping: message too long'};
}

class Run {
  Run(this.source, {FakeUbus? ubus, this.stopAt})
    : ubus = ubus ?? FakeUbus((n, p) => mtuReply(n, p));

  final FakeSource source;
  final FakeUbus ubus;
  final String? stopAt;
  final steps = <(double, String)>[];
  var stop = false;

  Future<CheckReport> go() => NetCheck(
    Tools(source, ubus: ubus),
    infoTimeout: const Duration(seconds: 1),
    stopped: () => stop,
    onStep: (p, t) {
      steps.add((p, t));
      if (t == stopAt) stop = true;
    },
  ).run();
}

CheckResult check(CheckReport r, String id) =>
    r.checks.firstWhere((c) => c.id == id);

Future<CheckResult> one(FakeSource source, String id, {FakeUbus? ubus}) async =>
    check(await Run(source, ubus: ubus).go(), id);

Object? only(
  Map<String, Object?> answers,
  String tool,
  String host,
  int? count,
) {
  final key = '$tool $host';
  if (answers.containsKey(key)) return answers[key];
  return healthyDiag(tool, host, count);
}

void main() {
  test('a healthy router: every step in order with its progress', () async {
    final run = Run(FakeSource());
    final r = await run.go();
    expect(run.steps, [
      (0.15, 'Talking to the router'),
      (0.30, 'Checking the internet connection'),
      (0.45, 'Checking the way out'),
      (0.55, "Checking your provider's equipment"),
      (0.70, 'Checking website names'),
      (0.85, 'Reaching the internet'),
      (0.90, 'Reaching the internet over IPv6'),
      (0.95, 'Checking the firewall'),
      (1.0, 'Checking packet size'),
    ]);
    expect(r.checks.map((c) => c.explanation), [
      'Signed in and answering.',
      '"wan" is connected (dhcp).',
      'There is a default route.',
      '192.168.10.1 answers in 12.3 ms.',
      'Names resolve.',
      'Everything answered (fastest 12.3 ms).',
      "This network doesn't use IPv6.",
      'The firewall lets your devices out.',
      'Full-size packets get through.',
    ]);
    expect(r.verdict, CheckStatus.healthy);
    expect(r.headline, 'The internet works.');
    expect(r.findings, isEmpty);
  });

  test('diag arguments', () async {
    final source = FakeSource(
      interfaces: [
        wanIface(ipv6: ['2001:db8::2']),
      ],
    );
    await Run(source).go();
    expect(source.diags, [
      ('ping', '192.168.10.1', 2),
      ('nslookup', 'openwrt.org', null),
      ('nslookup', 'google.com', null),
      ('ping', '1.1.1.1', 2),
      ('ping', '8.8.8.8', 2),
      ('ping', '9.9.9.9', 2),
      ('ping6', '2606:4700:4700::1111', 2),
      ('ping6', '2001:4860:4860::8888', 2),
    ]);
  });

  test('router unreachable fills the skipped checks and one finding', () async {
    final source = FakeSource(infoError: CoreError.unreachable());
    final r = await Run(source).go();
    expect(r.checks.first.status, CheckStatus.failureConfirmed);
    expect(r.checks.first.explanation, "Couldn't talk to the router.");
    expect(r.checks.skip(1).map((c) => c.title), [
      'Checking the internet connection',
      'Checking the way out',
      "Checking your provider's equipment",
      'Checking website names',
      'Reaching the internet',
      'Reaching the internet over IPv6',
      'Checking the firewall',
      'Checking packet size',
    ]);
    for (final c in r.checks.skip(1)) {
      expect(c.status, CheckStatus.notTested);
      expect(c.explanation, "Skipped: The router couldn't be reached.");
    }
    expect(r.findings.single.title, "Can't Reach the Router");
    expect(
      r.findings.single.steps[1],
      "Check the router's address and password in Manage Routers.",
    );
    expect(r.headline, "Can't talk to the router.");
    expect(source.diags, isEmpty);
  });

  group('uplink', () {
    Future<CheckResult> of(List<Json> ifaces) =>
        one(FakeSource(interfaces: ifaces), 'wan_interface_state');

    test('none set up', () async {
      final c = await of([lanIface]);
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.suspected,
          'No internet connection is set up on the router.',
        ),
      );
    });

    test('DHCP without an address', () async {
      final c = await of([wanIface(ipv4: [])]);
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.failureConfirmed,
          "Connected, but the provider didn't give the router an address.",
        ),
      );
    });

    test('PPPoE not connected', () async {
      final c = await of([wanIface(proto: 'pppoe', ipv4: [], gateway: null)]);
      expect(c.explanation, "PPPoE hasn't connected.");
    });

    test('down', () async {
      final c = await of([wanIface(up: false)]);
      expect(
        (c.status, c.explanation),
        (CheckStatus.failureConfirmed, '"wan" is turned off or not connected.'),
      );
    });
  });

  test('no default route', () async {
    final r = await Run(
      FakeSource(
        interfaces: [wanIface(gateway: null), lanIface],
        diagnostics: diagnosticsStatus(routes: []),
      ),
    ).go();
    final c = check(r, 'default_route_verification');
    expect(
      (c.status, c.explanation),
      (
        CheckStatus.failureConfirmed,
        "The router doesn't know where to send internet traffic.",
      ),
    );
    expect(r.findings.first.title, 'No Way Out to the Internet');
  });

  group('gateway', () {
    test('no answer is only a suspicion', () async {
      final c = await one(
        FakeSource(
          diag: (t, h, n) =>
              only({'ping 192.168.10.1': (pingLost(h), 1)}, t, h, n),
        ),
        'gateway_reachability',
      );
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.suspected,
          "192.168.10.1 didn't answer a ping. Many providers block that.",
        ),
      );
    });

    test('answers without a time', () async {
      final c = await one(
        FakeSource(
          diag: (t, h, n) => only(
            {'ping 192.168.10.1': ('2 packets transmitted, 2 received', 0)},
            t,
            h,
            n,
          ),
        ),
        'gateway_reachability',
      );
      expect(c.explanation, '192.168.10.1 answers.');
    });

    test('a thrown call is inconclusive', () async {
      final c = await one(
        FakeSource(
          diag: (t, h, n) =>
              only({'ping 192.168.10.1': CoreError.timeout()}, t, h, n),
        ),
        'gateway_reachability',
      );
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.inconclusive,
          "Couldn't test 192.168.10.1: The router took too long to answer.",
        ),
      );
    });

    test('PPPoE without a gateway, and no gateway at all', () async {
      final ppp = await one(
        FakeSource(
          interfaces: [wanIface(proto: 'pppoe', gateway: null)],
          diagnostics: diagnosticsStatus(routes: []),
        ),
        'gateway_reachability',
      );
      expect(
        (ppp.status, ppp.explanation),
        (CheckStatus.healthy, 'PPPoE connection, no gateway needed.'),
      );
      final none = await one(
        FakeSource(
          interfaces: [wanIface(gateway: null)],
          diagnostics: diagnosticsStatus(routes: []),
        ),
        'gateway_reachability',
      );
      expect(
        (none.status, none.explanation),
        (
          CheckStatus.inconclusive,
          "Couldn't find your provider's equipment address.",
        ),
      );
    });
  });

  group('names and the internet', () {
    test('one name resolves: degraded, and the DNS finding', () async {
      final r = await Run(
        FakeSource(
          diag: (t, h, n) => only({'nslookup google.com': ('', 1)}, t, h, n),
        ),
      ).go();
      final c = check(r, 'dns_resolution');
      expect(
        (c.status, c.explanation),
        (CheckStatus.degraded, "Some names resolve and some don't."),
      );
      expect(r.findings.single.title, "Website Names Don't Work");
      expect(r.verdict, CheckStatus.failureConfirmed);
      expect(r.headline, "Website Names Don't Work");
    });

    test('partial IPv4', () async {
      final c = await one(
        FakeSource(
          diag: (t, h, n) => only({'ping 8.8.8.8': (pingLost(h), 1)}, t, h, n),
        ),
        'ipv4_external_reachability',
      );
      expect(
        (c.status, c.explanation),
        (CheckStatus.degraded, 'Only 2 of 3 test addresses answered.'),
      );
    });

    test('pings blocked but names work', () async {
      final r = await Run(
        FakeSource(
          diag: (t, h, n) => t == 'ping' && h != '192.168.10.1'
              ? (pingLost(h), 1)
              : healthyDiag(t, h, n),
        ),
      ).go();
      final c = check(r, 'ipv4_external_reachability');
      expect(
        (c.status, c.explanation),
        (CheckStatus.healthy, 'The internet works, but pings are blocked.'),
      );
    });

    test('nothing out there: provider seems down', () async {
      final r = await Run(
        FakeSource(
          diag: (t, h, n) => switch (t) {
            'nslookup' => ('', 1),
            _ when h == '192.168.10.1' => healthyDiag(t, h, n),
            _ => (pingLost(h), 1),
          },
        ),
      ).go();
      expect(check(r, 'dns_resolution').explanation, 'No names resolve.');
      final c = check(r, 'ipv4_external_reachability');
      expect(c.explanation, "The router can't reach the internet over IPv4.");
      expect(
        check(r, 'path_mtu_check').explanation,
        "Skipped because the router can't reach the internet.",
      );
      expect(check(r, 'path_mtu_check').status, CheckStatus.unsupported);
      expect(r.findings.map((f) => f.title), ['Your Provider Seems Down']);
    });
  });

  group('IPv6', () {
    FakeSource v6(DiagAnswer answer) => FakeSource(
      interfaces: [
        wanIface(ipv6: ['2001:db8::2']),
      ],
      diag: answer,
    );

    test('works', () async {
      final c = await one(v6(healthyDiag), 'ipv6_external_reachability');
      expect((c.status, c.explanation), (CheckStatus.healthy, 'IPv6 works.'));
    });

    test('ping6 missing is unsupported', () async {
      final c = await one(
        v6(
          (t, h, n) =>
              t == 'ping6' ? CoreError.methodMissing() : healthyDiag(t, h, n),
        ),
        'ipv6_external_reachability',
      );
      expect(
        (c.status, c.explanation),
        (CheckStatus.unsupported, "This router can't test IPv6."),
      );
      final agent = await one(
        v6(
          (t, h, n) => t == 'ping6'
              ? CoreError.agent(AgentErrorCode.unsupported, 'no')
              : healthyDiag(t, h, n),
        ),
        'ipv6_external_reachability',
      );
      expect(agent.status, CheckStatus.unsupported);
    });

    test('ping6 not found or still a usage reply is unsupported', () async {
      final missing = await one(
        v6(
          (t, h, n) =>
              t == 'ping6' ? CoreError.notFound() : healthyDiag(t, h, n),
        ),
        'ipv6_external_reachability',
      );
      expect(
        (missing.status, missing.explanation),
        (CheckStatus.unsupported, "This router can't test IPv6."),
      );
      const usage = 'ping6: invalid option -- c\nBusyBox usage: ping6';
      final retried = await one(
        v6((t, h, n) => t == 'ping6' ? (usage, 1) : healthyDiag(t, h, n)),
        'ipv6_external_reachability',
        ubus: FakeUbus(
          (n, p) => (p['command'] as String).endsWith('ping6')
              ? {'code': 1, 'stdout': '', 'stderr': usage}
              : mtuReply(n, p),
        ),
      );
      expect(retried.status, CheckStatus.unsupported);
    });

    test('partial and broken, with the finding', () async {
      final partial = await Run(
        v6(
          (t, h, n) => h == '2001:4860:4860::8888'
              ? (pingLost(h), 1)
              : healthyDiag(t, h, n),
        ),
      ).go();
      final c = check(partial, 'ipv6_external_reachability');
      expect(
        (c.status, c.explanation),
        (CheckStatus.degraded, 'Only 1 of 2 IPv6 test addresses answered.'),
      );
      expect(
        partial.findings.single.title,
        "IPv6 Isn't Working (IPv4 Is Fine)",
      );
      expect(partial.verdict, CheckStatus.degraded);
      final broken = await one(
        v6((t, h, n) => t == 'ping6' ? (pingLost(h), 1) : healthyDiag(t, h, n)),
        'ipv6_external_reachability',
      );
      expect(
        broken.explanation,
        "IPv6 is set up but can't reach the internet.",
      );
    });

    test('link-local and loopback do not count as configured', () async {
      final c = await one(
        FakeSource(
          interfaces: [
            wanIface(ipv6: ['fe80::1', '::1']),
          ],
        ),
        'ipv6_external_reachability',
      );
      expect(c.status, CheckStatus.notApplicable);
    });
  });

  group('firewall', () {
    test('forwarding disabled', () async {
      final r = await Run(
        FakeSource(firewall: firewallConfig(forwardingEnabled: '0')),
      ).go();
      final c = check(r, 'client_forwarding_policy');
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.failureConfirmed,
          'The firewall blocks your devices from the internet.',
        ),
      );
      expect(r.findings.single.title, 'Your Devices Are Blocked');
      expect(
        r.findings.single.steps.last,
        'Turn on address sharing (NAT) for the WAN zone.',
      );
    });

    test('masquerading off', () async {
      final c = await one(
        FakeSource(firewall: firewallConfig(masq: '0')),
        'client_forwarding_policy',
      );
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.degraded,
          "Address sharing (NAT) is off, so your devices can't get online.",
        ),
      );
    });

    test('no firewall reply counts as allowed', () async {
      final source = FakeSource()..firewall = null;
      final c = await one(source, 'client_forwarding_policy');
      expect(c.status, CheckStatus.healthy);
    });
  });

  group('packet size', () {
    Future<(CheckResult, FakeUbus, CheckReport)> mtu(
      FakeUbus ubus, {
      FakeSource? source,
    }) async {
      final r = await Run(source ?? FakeSource(), ubus: ubus).go();
      return (check(r, 'path_mtu_check'), ubus, r);
    }

    test('iputils passes at 1472', () async {
      final (c, ubus, _) = await mtu(FakeUbus((n, p) => mtuReply(n, p)));
      expect(c.explanation, 'Full-size packets get through.');
      expect(ubus.execs.single.args, [
        '-c',
        '1',
        '-W',
        '2',
        '-M',
        'do',
        '-s',
        '1472',
        '1.1.1.1',
      ]);
    });

    test('fails down to 1452 without clamping', () async {
      final (c, ubus, r) = await mtu(
        FakeUbus((n, p) => mtuReply(n, p, works: 1452)),
      );
      expect(
        (c.status, c.explanation),
        (CheckStatus.degraded, 'Packets over 1480 bytes get lost on the way.'),
      );
      expect([for (final e in ubus.execs) e.args[7]], ['1472', '1464', '1452']);
      expect(r.findings.single.title, "Large Packets Don't Get Through");
      expect(r.findings.single.steps, [
        'Turn on "MSS clamping" for the wan zone in Firewall.',
        'If you use PPPoE, set the MTU to 1492.',
      ]);
    });

    test('with clamping the router adjusts', () async {
      final (c, _, _) = await mtu(
        FakeUbus((n, p) => mtuReply(n, p, works: 1452)),
        source: FakeSource(firewall: firewallConfig(mtuFix: '1')),
      );
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.healthy,
          'The path takes packets up to 1480 bytes and the router adjusts for it.',
        ),
      );
    });

    test('BusyBox usage reply falls back', () async {
      final (c, ubus, _) = await mtu(
        FakeUbus((n, p) => mtuReply(n, p, busybox: true)),
      );
      expect(c.explanation, 'Full-size packets get through.');
      expect(ubus.execs.last.args, [
        '-c',
        '1',
        '-W',
        '2',
        '-s',
        '1472',
        '1.1.1.1',
      ]);
    });

    test('old BusyBox without -W retries the fallback without it', () async {
      final (c, ubus, _) = await mtu(
        FakeUbus((n, p) {
          final args = (p['params'] as List).cast<String>();
          if (args.contains('-M') || args.contains('-W')) {
            return {'code': 1, 'stdout': '', 'stderr': 'ping: usage: ping'};
          }
          return execOk(pingOk('1.1.1.1', sent: 1, got: 1));
        }),
      );
      expect(c.explanation, 'Full-size packets get through.');
      expect(ubus.execs.length, 3);
      expect(ubus.execs.last.args, ['-c', '1', '-s', '1472', '1.1.1.1']);
    });

    test('PPPoE without clamping on BusyBox is degraded', () async {
      final (c, _, _) = await mtu(
        FakeUbus((n, p) => mtuReply(n, p, busybox: true)),
        source: FakeSource(interfaces: [wanIface(proto: 'pppoe')]),
      );
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.degraded,
          'PPPoE without packet size adjustment. Large packets may get lost.',
        ),
      );
    });

    test('nothing answers', () async {
      final (c, ubus, _) = await mtu(
        FakeUbus((n, p) => mtuReply(n, p, works: 0)),
      );
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.inconclusive,
          "The packet size test didn't give a clear answer.",
        ),
      );
      expect(ubus.execs.length, 6);
    });

    test('a thrown call is unsupported', () async {
      final (c, _, _) = await mtu(FakeUbus((n, p) => CoreError.denied()));
      expect(
        (c.status, c.explanation),
        (
          CheckStatus.unsupported,
          "This router can't run the packet size test.",
        ),
      );
    });
  });

  test('old BusyBox ping retries without -W', () async {
    final ubus = FakeUbus((n, p) => execOk(pingOk('1.1.1.1', sent: 2, got: 2)));
    final source = FakeSource(
      diag: (t, h, n) => ('ping: invalid option -- W\nUsage: ping', 1),
    );
    final result = await Tools(source, ubus: ubus).ping('1.1.1.1');
    expect(result.received, 2);
    expect(ubus.execs.single.command, '/bin/ping');
    expect(ubus.execs.single.args, ['-c', '2', '1.1.1.1']);
  });

  group('collect', () {
    NetInterface i(Json json) => NetInterface.fromJson(json);

    test('uplink: up and with a gateway first, then the given order', () {
      final c = Collected(
        interfaces: [
          i(lanIface),
          i(wanIface(name: 'wan', up: false)),
          i(wanIface(name: 'wwan', gateway: null, wan: false)),
          i(wanIface(name: 'lte0', gateway: '10.0.0.1', wan: false)),
        ],
        routes: const [],
        firewall: null,
      );
      expect(c.uplink?.name, 'lte0');
    });

    test('uplink falls back to the default route interface', () {
      final c = Collected(
        interfaces: [
          i(lanIface),
          i({'name': 'vpn', 'device': 'tun0', 'up': true}),
        ],
        routes: const [RouteRow('default', iface: 'tun0')],
        firewall: null,
      );
      expect(c.uplink?.name, 'vpn');
      expect(c.hasDefaultRoute, isTrue);
    });

    test('named interfaces need an address', () {
      final c = Collected(
        interfaces: [
          i({'name': 'modem1', 'up': true}),
        ],
        routes: const [],
        firewall: null,
      );
      expect(c.uplink, isNull);
    });

    test('gateways: interfaces then default routes, IPv4 only, no repeats', () {
      final c = Collected(
        interfaces: [
          i(wanIface(gateway: '192.168.10.1')),
          i(wanIface(name: 'wan6', gateway: 'fe80::1')),
        ],
        routes: const [
          RouteRow('default', gateway: '192.168.10.1'),
          RouteRow('default', gateway: '10.1.1.1'),
          RouteRow('10.0.0.0/8', gateway: '10.2.2.2'),
        ],
        firewall: null,
      );
      expect(c.gateways, ['192.168.10.1', '10.1.1.1']);
    });

    test('firewall forwarding needs every lan-wan section disabled', () {
      Map<String, UciSection> fw(List<Json> sections) => {
        for (final (n, s) in sections.indexed) 's$n': UciSection.fromJson(s),
      };
      const off = {
        '.type': 'forwarding',
        'src': 'lan',
        'dest': 'wan',
        'enabled': '0',
      };
      const on = {'.type': 'forwarding', 'src': 'lan', 'dest': 'wan6'};
      expect(
        Collected(
          interfaces: const [],
          routes: const [],
          firewall: fw([off]),
        ).forwardingAllowed,
        isFalse,
      );
      expect(
        Collected(
          interfaces: const [],
          routes: const [],
          firewall: fw([off, on]),
        ).forwardingAllowed,
        isTrue,
      );
      final masq = Collected(
        interfaces: const [],
        routes: const [],
        firewall: fw([
          {'.type': 'zone', 'name': 'wan6', 'masq': '0', 'mtu_fix': '1'},
        ]),
      );
      expect((masq.masqueradeOff, masq.mssClamping), (true, true));
    });
  });

  test('probes for steps 5 to 7 go out together, results in order', () async {
    final gate = Completer<void>();
    final source = FakeSource(gate: gate);
    final run = Run(source);
    final done = run.go();
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(source.diags.length, 6);
    expect(run.steps.map((s) => s.$1), [0.15, 0.30, 0.45]);
    gate.complete();
    await done;
    expect(run.steps.map((s) => s.$1), [
      0.15,
      0.30,
      0.45,
      0.55,
      0.70,
      0.85,
      0.90,
      0.95,
      1.0,
    ]);
  });

  test('network, diagnostics and firewall are read together', () async {
    final gate = Completer<void>();
    final source = _HeldNetwork(gate);
    final done = Run(source).go();
    while (!source.calls.contains('network')) {
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);
    expect(
      source.calls,
      containsAll(['module diagnostics', 'module firewall']),
    );
    gate.complete();
    await done;
  });

  group('stop', () {
    for (final (title, count) in [
      ('Talking to the router', 1),
      ('Checking the way out', 4),
      ("Checking your provider's equipment", 4),
      ('Checking website names', 5),
      ('Reaching the internet', 6),
      ('Reaching the internet over IPv6', 7),
    ]) {
      test('after "$title"', () async {
        final run = Run(FakeSource(), stopAt: title);
        final r = await run.go();
        expect(r.checks.length, count);
        expect(r.findings, isEmpty);
        expect(r.verdict, CheckStatus.inconclusive);
        expect(r.headline, 'Stopped before all the checks finished.');
      });
    }

    test('during the packet size step', () async {
      late Run run;
      run = Run(
        FakeSource(),
        ubus: FakeUbus((n, p) {
          run.stop = true;
          return mtuReply(n, p, works: 1300);
        }),
      );
      final r = await run.go();
      expect(r.headline, 'Stopped before all the checks finished.');
      expect(r.checks.last.id, 'client_forwarding_policy');
      expect(run.ubus.execs.length, 1);
      expect(run.steps.any((s) => s.$2 == 'Checking packet size'), isFalse);
    });

    test('inside the IPv4 pings', () async {
      final source = FakeSource();
      final hold = source.holds['9.9.9.9'] = Completer<void>();
      final run = Run(source);
      final done = run.go();
      while (!run.steps.any((s) => s.$2 == 'Checking website names')) {
        await Future<void>.delayed(Duration.zero);
      }
      run.stop = true;
      hold.complete();
      final r = await done;
      expect(r.headline, 'Stopped before all the checks finished.');
      expect(r.checks.last.id, 'dns_resolution');
    });
  });

  group('findings and the overall line', () {
    CheckResult c(String id, CheckStatus s) => CheckResult(id, id, s, '');
    const h = CheckStatus.healthy;
    const f = CheckStatus.failureConfirmed;
    const d = CheckStatus.degraded;

    test('uplink findings by protocol', () {
      final checks = [c('wan_interface_state', f)];
      expect(
        findingsFor(checks, wanProto: 'pppoe').single.title,
        "PPPoE Isn't Connected",
      );
      expect(
        findingsFor(checks, wanProto: 'pppoe').single.description,
        contains('(pppoe-wan)'),
      );
      final dhcp = findingsFor(
        checks,
        wanProto: 'dhcp',
        wanName: 'wan2',
      ).single;
      expect(dhcp.title, 'No Address From Your Provider');
      expect(dhcp.description, contains('(wan2)'));
      expect(
        dhcp.steps.first,
        "Check the cable from the router's internet port to the modem.",
      );
      final other = findingsFor(checks, wanProto: 'qmi').single;
      expect(other.title, 'Internet Connection Is Down');
      expect(
        other.description,
        "The internet connection (wan) is down and there's no other one.",
      );
    });

    test('order of the rules', () {
      final all = findingsFor(
        [
          c('wan_interface_state', f),
          c('default_route_verification', f),
          c('dns_resolution', f),
          c('ipv4_external_reachability', h),
          c('ipv6_external_reachability', d),
          c('client_forwarding_policy', f),
          c('path_mtu_check', d),
        ],
        wanProto: 'dhcp',
        ipv6Configured: true,
      );
      expect(all.map((x) => x.title), [
        'No Address From Your Provider',
        'No Way Out to the Internet',
        "Website Names Don't Work",
        "IPv6 Isn't Working (IPv4 Is Fine)",
        'Your Devices Are Blocked',
        "Large Packets Don't Get Through",
      ]);
    });

    test('every overall branch', () {
      expect(overallLine(const [], const []), (
        CheckStatus.notTested,
        'Nothing checked yet. Tap "Check everything" to start.',
      ));
      expect(overallLine([c('router_management_api', f)], const []), (
        CheckStatus.failureConfirmed,
        "Can't talk to the router.",
      ));
      const suspect = Finding('Odd', '', CheckStatus.suspected, []);
      expect(overallLine([c('x', h)], const [suspect]), (
        CheckStatus.suspected,
        'Odd',
      ));
      expect(
        overallLine([
          c('ipv4_external_reachability', h),
          c('dns_resolution', h),
          c('x', f),
        ], const []),
        (CheckStatus.healthy, 'The internet works.'),
      );
      expect(overallLine([c('x', f)], const []), (
        CheckStatus.failureConfirmed,
        'At least one check failed.',
      ));
      expect(overallLine([c('x', d)], const []), (
        CheckStatus.degraded,
        'The internet partly works.',
      ));
      expect(overallLine([c('x', CheckStatus.inconclusive)], const []), (
        CheckStatus.inconclusive,
        "The checks didn't give a clear answer. See each one below.",
      ));
    });
  });
}

class _HeldNetwork extends FakeSource {
  _HeldNetwork(this.held);

  final Completer<void> held;

  @override
  Future<Reply<NetworkData>> network({String? rev}) async {
    calls.add('network');
    await held.future;
    return reply(NetworkData.fromJson({'interfaces': interfaces}));
  }
}
