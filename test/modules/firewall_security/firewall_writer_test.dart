import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/firewall_security/firewall_writer.dart';
import 'package:keystone/utils/self_device_guard.dart';

import 'harness.dart';

class RolledBack extends SafeApply {
  RolledBack(FakeUbus ubus)
    : super(
        ubus: ubus,
        pin: () {},
        unpin: () {},
        signIn: () async {},
        sleep: (_) async {},
      );

  @override
  Future<ApplyResult> run(
    List<String> configs, {
    ApplyMode mode = ApplyMode.rollback,
    ConfirmStyle confirm = ConfirmStyle.auto,
    Duration timeout = const Duration(seconds: 60),
  }) async => ApplyResult.rolledBack;
}

SafeApply instant(FakeUbus ubus) => SafeApply(
  ubus: ubus,
  pin: () {},
  unpin: () {},
  signIn: () async {},
  sleep: (_) async {},
);

FirewallWriter make(
  FakeUbus ubus, {
  bool reviewer = false,
  WriteQueue? queue,
  String host = '192.168.1.1',
  SafeApply Function()? safe,
}) => FirewallWriter(
  null,
  queue ?? WriteQueue(),
  reviewer,
  'r1',
  host,
  ubus: ubus,
  safe: safe ?? () => instant(ubus),
);

void main() {
  late FakeUbus ubus;

  setUp(() => ubus = FakeUbus());

  group('staging', () {
    test('addForward adds a redirect and applies with rollback', () async {
      final result = await make(ubus).addForward({'name': 'A', 'src': 'wan'});
      expect(result, ApplyResult.done);
      final add = ubus.sent('uci.add').single;
      expect(add['config'], 'firewall');
      expect(add['type'], 'redirect');
      expect(add['values'], {'name': 'A', 'src': 'wan'});
      final apply = ubus.sent('uci.apply').single;
      expect(apply['rollback'], isTrue);
    });

    test('addRule adds a rule', () async {
      await make(ubus).addRule({'name': 'B'});
      expect(ubus.sent('uci.add').single['type'], 'rule');
    });

    test('save sets values and deletes cleared options', () async {
      await make(ubus).saveForward('x', {'name': 'N'}, ['src_ip', 'family']);
      expect(ubus.sent('uci.set').single['section'], 'x');
      expect(ubus.sent('uci.set').single['values'], {'name': 'N'});
      final del = ubus.sent('uci.delete').single;
      expect(del['section'], 'x');
      expect(del['options'], ['src_ip', 'family']);
    });

    test('save without cleared options deletes nothing', () async {
      await make(ubus).saveRule('r1', {'name': 'N'}, const []);
      expect(ubus.sent('uci.delete'), isEmpty);
    });

    test('a delete of an option that is gone is ignored', () async {
      ubus.failures['uci.delete'] = CoreError.notFound();
      final result = await make(ubus).saveRule('r1', {'a': '1'}, ['b']);
      expect(result, ApplyResult.done);
    });

    test('removeSection deletes the section', () async {
      await make(ubus).removeSection('x');
      final del = ubus.sent('uci.delete').single;
      expect(del['section'], 'x');
      expect(del.containsKey('options'), isFalse);
    });

    test('rule switch writes 1 or 0', () async {
      await make(ubus).setRuleOn('r1', true);
      await make(ubus).setRuleOn('r1', false);
      expect(
        [for (final s in ubus.sent('uci.set')) s['values']],
        [
          {'enabled': '1'},
          {'enabled': '0'},
        ],
      );
    });

    test('offload values', () async {
      final w = make(ubus);
      await w.setOffload('d', true, true);
      await w.setOffload('d', true, false);
      await w.setOffload('d', false, true);
      expect(
        [for (final s in ubus.sent('uci.set')) s['values']],
        [
          {'flow_offloading': '1', 'flow_offloading_hw': '1'},
          {'flow_offloading': '1', 'flow_offloading_hw': '0'},
          {'flow_offloading': '0', 'flow_offloading_hw': '0'},
        ],
      );
    });

    test('a staging error reverts and never applies', () async {
      ubus.failures['uci.set'] = CoreError.denied();
      await expectLater(
        make(ubus).setRuleOn('r1', true),
        throwsA(isA<CoreError>()),
      );
      expect(ubus.sent('uci.revert', 'firewall'), hasLength(1));
      expect(ubus.sent('uci.apply'), isEmpty);
      expect(ubus.sent('rc.init'), isEmpty);
    });
  });

  group('apply', () {
    test('the firewall reloads after done', () async {
      await make(ubus).setRuleOn('r1', true);
      final reload = ubus.sent('rc.init').single;
      expect(reload['name'], 'firewall');
      expect(reload['action'], 'reload');
      expect(
        ubus.names.indexOf('rc.init'),
        greaterThan(ubus.names.indexOf('uci.apply')),
      );
    });

    test('a failing reload is ignored', () async {
      ubus.failures['rc.init'] = CoreError.denied();
      expect(await make(ubus).setRuleOn('r1', true), ApplyResult.done);
    });

    test(
      'without confirm the change is unprotected and still reloads',
      () async {
        ubus.hasConfirm = false;
        final result = await make(ubus).setRuleOn('r1', true);
        expect(result, ApplyResult.unprotected);
        expect(ubus.sent('uci.apply').single['rollback'], isFalse);
        expect(ubus.sent('rc.init'), hasLength(1));
      },
    );

    test('no reload after a rollback', () async {
      final result = await make(
        ubus,
        safe: () => RolledBack(ubus),
      ).setRuleOn('r1', true);
      expect(result, ApplyResult.rolledBack);
      expect(ubus.sent('rc.init'), isEmpty);
    });

    test('writes run through the queue one at a time, in order', () async {
      final w = make(ubus);
      final first = w.addRule({'name': 'one'});
      final second = w.setRuleOn('r1', true);
      await Future.wait([first, second]);
      final names = ubus.names;
      expect(names.indexOf('uci.add'), lessThan(names.indexOf('uci.set')));
      expect(
        names.indexOf('rc.init'),
        lessThan(names.indexOf('uci.set')),
        reason: 'the first write finishes before the second starts',
      );
    });

    test('a closed queue refuses', () async {
      final queue = WriteQueue()..close();
      await expectLater(
        make(ubus, queue: queue).setRuleOn('r1', true),
        throwsA(isA<CoreError>()),
      );
    });

    test('reviewer mode sends nothing', () async {
      final w = make(ubus, reviewer: true);
      expect(await w.setRuleOn('r1', true), ApplyResult.done);
      expect(await w.addForward({}), ApplyResult.done);
      expect(await w.managementPorts(), {22, 80, 443});
      expect(ubus.log, isEmpty);
    });
  });

  group('moveRule', () {
    test('swaps two neighbours in the full order', () async {
      await make(ubus).moveRule('r2', 'r3', ['r1', 'r2', 'r3']);
      final order = ubus.sent('uci.order').single;
      expect(order['config'], 'firewall');
      expect(order['sections'], ['z', 'r1', 'x', 'r3', 'r2']);
      expect(ubus.sent('uci.apply'), hasLength(1));
    });

    test('a stale order aborts without writing', () async {
      await expectLater(
        make(ubus).moveRule('r2', 'r3', ['r1', 'r3', 'r2']),
        throwsA(isA<CoreError>()),
      );
      expect(ubus.sent('uci.order'), isEmpty);
      expect(ubus.sent('uci.apply'), isEmpty);
    });

    test('rules that are not neighbours abort', () async {
      await expectLater(
        make(ubus).moveRule('r1', 'r3', ['r1', 'r2', 'r3']),
        throwsA(isA<CoreError>()),
      );
      expect(ubus.sent('uci.order'), isEmpty);
    });

    test('follows .index and not the order of the reply', () async {
      final reversed = FakeUbus(
        configs: {
          'firewall': {
            'r3': {'.type': 'rule', '.name': 'r3', '.index': 2},
            'r1': {'.type': 'rule', '.name': 'r1', '.index': 0},
            'r2': {'.type': 'rule', '.name': 'r2', '.index': 1},
          },
        },
      );
      await make(reversed).moveRule('r1', 'r2', ['r1', 'r2', 'r3']);
      expect(reversed.sent('uci.order').single['sections'], ['r2', 'r1', 'r3']);
    });
  });

  group('management ports', () {
    FakeUbus withServices() => FakeUbus(
      configs: {
        'uhttpd': {
          'main': {
            '.type': 'uhttpd',
            '.name': 'main',
            'listen_http': ['0.0.0.0:8080', '[::]:8081'],
            'listen_https': '0.0.0.0:8443',
          },
          'other': {
            '.type': 'uhttpd',
            '.name': 'other',
            'listen_http': '9000',
            'listen_https': ['[::]'],
          },
        },
        'dropbear': {
          'cfg': {'.type': 'dropbear', '.name': 'cfg', 'Port': '2222'},
          'cfg2': {
            '.type': 'dropbear',
            '.name': 'cfg2',
            'port': ['2200'],
          },
        },
      },
    );

    test('are parsed from uhttpd and dropbear forms', () async {
      final u = withServices();
      final ports = await make(u, host: '10.0.0.1:7000').managementPorts();
      expect(ports, {22, 80, 443, 8080, 8081, 8443, 9000, 2222, 2200, 7000});
      expect(adminPorts('r1'), containsAll([8080, 2222, 7000]));
    });

    test('are read once per session', () async {
      final u = withServices();
      final w = make(u);
      await w.managementPorts();
      await w.managementPorts();
      expect(u.sent('uci.get'), hasLength(2));
    });

    test('a missing config or denied read is skipped', () async {
      final u = FakeUbus(configs: {});
      expect(await make(u).managementPorts(), {22, 80, 443});
      final d = withServices()..failures['uci.get'] = CoreError.denied();
      expect(await make(d).managementPorts(), {22, 80, 443});
    });

    test('router host loses its port and brackets', () {
      expect(make(ubus, host: '192.168.1.1:8080').routerHost, '192.168.1.1');
      expect(make(ubus, host: '192.168.1.1').routerHost, '192.168.1.1');
      expect(make(ubus, host: '[fd00::1]:80').routerHost, 'fd00::1');
    });
  });
}
