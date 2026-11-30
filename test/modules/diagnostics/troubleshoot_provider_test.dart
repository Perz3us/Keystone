// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/diagnostics/net_check.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_provider.dart';

import '../system_backup_upgrade/harness.dart' show FakeSession;
import '../system_backup_upgrade/support.dart' show FakeUbus, execOk;
import 'fakes.dart';
import '../../support/reviewer.dart';

class CountingQueue extends WriteQueue {
  int jobs = 0;

  @override
  Future<T> run<T>(Future<T> Function() task) {
    jobs++;
    return super.run(task);
  }
}

DemoSource demo() => DemoSource(load: (p) => File(p).readAsString());

ProviderContainer container({
  required RouterSource source,
  FakeUbus? ubus,
  bool reviewer = false,
  WriteQueue? queue,
}) {
  final c = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
      reviewerAs(reviewer),
      sourceProvider.overrideWithValue(source),
      activeSessionProvider.overrideWithValue(
        ubus == null ? null : FakeSession(ubus),
      ),
      activeRouterIdProvider.overrideWithValue('r1'),
      writeQueueProvider.overrideWithValue(queue ?? WriteQueue()),
    ],
  );
  return c;
}

void main() {
  group('clear the name cache', () {
    Future<(({bool ok, String message})?, FakeUbus, CountingQueue)> clear(
      Object? Function(String name, Json params) handler,
    ) async {
      final ubus = FakeUbus(handler);
      final queue = CountingQueue();
      final r = await TroubleshootRunner(
        queue: queue,
        source: FakeSource(),
        ubus: ubus,
      ).clearCache();
      return (r, ubus, queue);
    }

    test('reloads what rc list shows, inside one queue job', () async {
      final (r, ubus, queue) = await clear(
        (name, params) => switch (name) {
          'rc.list' => {
            'dnsmasq': {'enabled': true, 'running': false},
            'unbound': {'running': true},
            'smartdns': {'running': false},
            'adguardhome': {'running': true},
          },
          'rc.init' => <String, Object?>{},
          _ => null,
        },
      );
      expect(r?.ok, isTrue);
      expect(queue.jobs, 1);
      expect(
        [
          for (final c in ubus.log)
            '${c.name} ${c.params['name'] ?? ''} ${c.params['action'] ?? ''}'
                .trim(),
        ],
        [
          'rc.list',
          'rc.init dnsmasq reload',
          'rc.init unbound reload',
          'rc.init adguardhome restart',
        ],
      );
    });

    test('old firmware without rc list reloads dnsmasq directly', () async {
      final (r, ubus, _) = await clear(
        (name, params) => name == 'rc.init' ? <String, Object?>{} : null,
      );
      expect(r?.ok, isTrue);
      expect(ubus.names, ['rc.list', 'rc.init']);
      expect(ubus.log.last.params, {'name': 'dnsmasq', 'action': 'reload'});
    });

    test('falls back to killall, and fails when nothing answers', () async {
      final (r, ubus, _) = await clear(
        (name, params) => name == 'file.exec' ? execOk() : CoreError.denied(),
      );
      expect(r?.ok, isTrue);
      expect(ubus.names, ['rc.list', 'rc.init', 'file.exec']);
      expect(ubus.execs.single.command, '/bin/killall');
      expect(ubus.execs.single.args, ['-HUP', 'dnsmasq']);
      final (none, _, _) = await clear((name, params) => CoreError.denied());
      expect(none?.ok, isFalse);
      expect(
        none?.message,
        "Couldn't clear the name cache: ${errorText(CoreError.denied())}",
      );
    });

    test('a job that throws reports the failure', () async {
      final queue = WriteQueue()..close();
      final r = await TroubleshootRunner(
        queue: queue,
        source: FakeSource(),
        ubus: FakeUbus(),
      ).clearCache();
      expect(r?.ok, isFalse);
      expect(
        r?.message,
        "Couldn't clear the name cache: Signed out of the router. Sign in again.",
      );
    });

    test('not connected gives no result', () async {
      final r = await TroubleshootRunner(
        queue: WriteQueue(),
        source: FakeSource(),
      ).clearCache();
      expect(r, isNull);
    });
  });

  test('reviewer mode sends nothing and reads the demo replies', () async {
    final ubus = FakeUbus();
    final waits = <Duration>[];
    final runner = TroubleshootRunner(
      queue: WriteQueue(),
      source: demo(),
      ubus: ubus,
      reviewer: true,
      host: '192.168.1.1',
      wait: (d) async => waits.add(d),
    );
    final cleared = await runner.clearCache();
    expect(cleared?.ok, isTrue);
    expect(waits, [const Duration(milliseconds: 300)]);
    final report = await NetCheck(runner.tools!).run();
    expect(report.verdict, CheckStatus.healthy);
    for (final c in report.checks) {
      expect(c.status.isProblem, isFalse, reason: c.id);
    }
    final tables = await runner.tables();
    expect(tables!.routes.first.isDefault, isTrue);
    expect(tables.neighbours.length, 3);
    expect(tables.conntrack?.count, 812);
    final text = await runner.report();
    expect(text, contains('# Router report'));
    expect(ubus.log, isEmpty);
  });

  test(
    'tables: ip output first, /proc/net/arp for neighbours, module last',
    () async {
      final ubus = FakeUbus(
        (name, params) => switch (name) {
          'file.exec' when (params['params'] as List).contains('route') =>
            execOk('default via 192.168.0.1 dev wan table 100\n'),
          'file.exec' => {'code': 1, 'stdout': ''},
          'file.read' => {
            'data':
                'IP address HW type Flags HW address Mask Device\n'
                '192.168.0.1 0x1 0x2 02:00:00:00:00:01 * wan\n',
          },
          _ => null,
        },
      );
      final runner = TroubleshootRunner(
        queue: WriteQueue(),
        source: FakeSource(
          diagnostics: diagnosticsStatus(conntrack: {'count': 40}),
        ),
        ubus: ubus,
      );
      final t = await runner.tables();
      expect(t!.routes.single.table, '100');
      expect(t.neighbours.single.iface, 'wan');
      expect((t.conntrack?.count, t.conntrack?.max), (40, null));
      expect(ubus.names, contains('file.read'));
    },
  );

  test('a report reads the diagnostics module and network once', () async {
    final source = FakeSource(status: {});
    final ubus = FakeUbus(
      (name, params) => name == 'file.exec' ? execOk('') : null,
    );
    final text = await TroubleshootRunner(
      queue: WriteQueue(),
      source: source,
      ubus: ubus,
    ).report();
    expect(text, contains('# Router report'));
    expect(source.calls.where((c) => c == 'module diagnostics').length, 1);
    expect(source.calls.where((c) => c == 'network').length, 1);
    final commands = [
      for (final e in ubus.execs) '${e.command} ${e.args.join(' ')}',
    ];
    expect(commands.toSet().length, commands.length);
  });

  test('results are kept per router id', () async {
    final c = container(source: demo(), reviewer: true);
    addTearDown(c.dispose);
    await c.read(troubleshootProvider('r1').notifier).ping('1.1.1.1');
    expect(c.read(troubleshootProvider('r1')).ping?.received, 5);
    expect(c.read(troubleshootProvider('r2')).ping, isNull);
  });

  test('a sheet run does nothing when not connected', () async {
    final c = container(source: FakeSource());
    addTearDown(c.dispose);
    await c.read(troubleshootProvider('r1').notifier).ping('1.1.1.1');
    expect(c.read(troubleshootProvider('r1')).ping, isNull);
    await c.read(troubleshootProvider('r1').notifier).runCheck();
    expect(
      c.read(troubleshootProvider('r1')).error,
      'Router connection is unavailable or not authenticated.',
    );
  });

  test('a refused host shows the plain message', () async {
    final source = FakeSource(
      diag: (t, h, n) => CoreError.agent(
        AgentErrorCode.badParam,
        'host has characters that are not allowed',
      ),
    );
    final c = container(source: source, ubus: FakeUbus());
    addTearDown(c.dispose);
    final n = c.read(troubleshootProvider('r1').notifier);
    await n.ping('bad host');
    await n.trace('bad host');
    expect(
      c.read(troubleshootProvider('r1')).ping?.error,
      "That isn't a valid name or address.",
    );
    source.answer = (t, h, n) => CoreError.timeout();
    await n.lookup('x');
    expect(
      c.read(troubleshootProvider('r1')).lookup?.error,
      "The router didn't run it: nslookup",
    );
  });

  test('disposal stops a running check', () async {
    final gate = Completer<void>();
    final source = FakeSource(gate: gate);
    final ubus = FakeUbus();
    final c = container(source: source, ubus: ubus);
    final run = c.read(troubleshootProvider('r1').notifier).runCheck();
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(source.diags.length, 6);
    c.dispose();
    gate.complete();
    await run;
    expect(source.diags.length, 6);
    expect(ubus.execs, isEmpty);
  });

  test('stop gives the stopped report', () async {
    final gate = Completer<void>();
    final c = container(
      source: FakeSource(gate: gate),
      ubus: FakeUbus(),
    );
    addTearDown(c.dispose);
    final n = c.read(troubleshootProvider('r1').notifier);
    final run = n.runCheck();
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    n.cancel();
    expect(c.read(troubleshootProvider('r1')).running, isFalse);
    gate.complete();
    await run;
    final s = c.read(troubleshootProvider('r1'));
    expect(s.report?.headline, 'Stopped before all the checks finished.');
    expect(s.running, isFalse);
  });
}
