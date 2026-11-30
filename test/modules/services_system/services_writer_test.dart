// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/package_install.dart';
import 'package:keystone/modules/services_system/services_models.dart';
import 'package:keystone/modules/services_system/services_writer.dart';

import '../diagnostics/fakes.dart' show FakeSource;
import '../system_backup_upgrade/support.dart';

class CountingQueue extends WriteQueue {
  int jobs = 0;

  @override
  Future<T> run<T>(Future<T> Function() task) {
    jobs++;
    return super.run(task);
  }
}

typedef W = ({ServicesWriter w, FakeUbus ubus, CountingQueue q});

W make({Handler? handler, bool reviewer = false}) {
  final ubus = FakeUbus(
    handler ??
        (name, params) => name.startsWith('uci.') || name.startsWith('rc.')
            ? <String, Object?>{}
            : (name == 'file.write' ? <String, Object?>{} : null),
  );
  final q = CountingQueue();
  return (w: ServicesWriter(null, q, reviewer, ubus: ubus), ubus: ubus, q: q);
}

void noShell(FakeUbus ubus) {
  for (final c in ubus.log) {
    if (c.name != 'file.exec') continue;
    final cmd = '${c.params['command']}';
    expect(cmd, isNot(contains(' ')));
    expect(cmd, isNot(endsWith('/sh')));
    expect(c.params['params'], isA<List>());
  }
}

void main() {
  const known = ['dnsmasq', 'network', 'sqm'];

  test('rc init, then /etc/init.d only when rc is missing', () async {
    final a = make();
    await a.w.service('sqm', 'restart', known);
    expect(a.ubus.names, ['rc.init']);
    expect(a.ubus.log.single.params, {'name': 'sqm', 'action': 'restart'});
    expect(a.q.jobs, 1);

    final b = make(
      handler: (name, _) =>
          name == 'rc.init' ? CoreError.methodMissing() : execOk(),
    );
    await b.w.service('sqm', 'stop', known);
    expect(b.ubus.names, ['rc.init', 'file.exec']);
    expect(b.ubus.log.last.params, {
      'command': '/etc/init.d/sqm',
      'params': ['stop'],
    });
    noShell(b.ubus);

    final c = make(handler: (name, _) => CoreError.denied());
    await expectLater(
      c.w.service('sqm', 'stop', known),
      throwsA(isA<CoreError>()),
    );
    expect(c.ubus.names, ['rc.init']);
  });

  test('names and actions are checked before any call', () async {
    final a = make();
    expect(
      () => a.w.service('evil; rm', 'stop', [...known, 'evil; rm']),
      throwsArgumentError,
    );
    expect(() => a.w.service('unknown', 'stop', known), throwsArgumentError);
    expect(() => a.w.service('sqm', 'explode', known), throwsArgumentError);
    expect(a.ubus.log, isEmpty);
  });

  test(
    'a dropped link counts as done for services that cut the phone off',
    () async {
      final a = make(handler: (_, _) => CoreError.unreachable());
      await a.w.service('network', 'restart', known);
      await expectLater(
        a.w.service('dnsmasq', 'restart', known),
        throwsA(isA<CoreError>()),
      );
      await expectLater(
        a.w.service('network', 'enable', known),
        throwsA(isA<CoreError>()),
      );
    },
  );

  test('cron writes the whole file then restarts cron', () async {
    final a = make();
    await a.w.saveCron([
      CronLine.parse('0 4 * * * a'),
      CronLine.parse('# */5 * * * * b'),
    ]);
    expect(a.ubus.names, ['file.read', 'file.write', 'rc.init']);
    expect(a.ubus.log[1].params, {
      'path': '/etc/crontabs/root',
      'data': '0 4 * * * a\n# */5 * * * * b\n',
    });
    expect(a.ubus.log.last.params, {'name': 'cron', 'action': 'restart'});
    final empty = make();
    await empty.w.saveCron(const []);
    expect(empty.ubus.log[1].params['data'], '');
    expect(
      () => a.w.saveCron([
        const CronLine(
          expression: '0 4 * * *',
          command: 'a\nb',
          off: false,
          raw: '',
        ),
      ]),
      throwsArgumentError,
    );
  });

  test(
    'cron refuses to write when the router file changed or cannot be read',
    () async {
      const crlf = '\r\n', lf = '\n';
      Handler reads(Object reply) =>
          (name, _) => switch (name) {
            'file.read' => reply,
            'file.write' || 'rc.init' => <String, Object?>{},
            _ => null,
          };
      final same = make(
        handler: reads({'data': '# guard${crlf}0 4 * * * a$lf'}),
      );
      await same.w.saveCron([
        CronLine.parse('# guard'),
        CronLine.parse('0 5 * * * b'),
      ], base: '# guard\n0 4 * * * a\n');
      expect(same.ubus.names, ['file.read', 'file.write', 'rc.init']);

      final changed = make(handler: reads({'data': '* * * * * guard\n'}));
      await expectLater(
        changed.w.saveCron([CronLine.parse('0 5 * * * b')], base: ''),
        throwsStateError,
      );
      expect(changed.ubus.names, ['file.read']);

      final unreadable = make(handler: reads(CoreError.denied()));
      await expectLater(
        unreadable.w.saveCron([CronLine.parse('0 5 * * * b')]),
        throwsA(isA<CoreError>()),
      );
      expect(unreadable.ubus.names, isNot(contains('file.write')));

      final missing = make();
      await missing.w.saveCron([CronLine.parse('0 5 * * * b')]);
      expect(missing.ubus.names, ['file.read', 'file.write', 'rc.init']);
    },
  );

  test('ddns save: set when it exists, add when new, password rules', () async {
    final a = make();
    const n = DdnsName(name: 'myddns_ipv4_2', password: 'secret');
    await a.w.saveName(n, exists: false, keepPassword: false);
    expect(a.ubus.names, ['uci.add', 'uci.commit', 'rc.init']);
    expect(a.ubus.log.first.params['name'], 'myddns_ipv4_2');
    expect(a.ubus.log.first.params['type'], 'service');
    expect((a.ubus.log.first.params['values'] as Map)['password'], 'secret');

    final b = make();
    await b.w.saveName(n, exists: true, keepPassword: true);
    expect(b.ubus.names.first, 'uci.set');
    expect(
      (b.ubus.log.first.params['values'] as Map).containsKey('password'),
      isFalse,
    );

    final c = make();
    await c.w.saveName(
      const DdnsName(name: 'x', password: '__set__'),
      exists: true,
      keepPassword: false,
    );
    expect(
      (c.ubus.log.first.params['values'] as Map).containsKey('password'),
      isFalse,
    );
    expect(
      () => a.w.saveName(
        const DdnsName(name: 'bad name'),
        exists: true,
        keepPassword: true,
      ),
      throwsArgumentError,
    );
  });

  test('ddns save failure reverts', () async {
    final a = make(
      handler: (name, _) =>
          name == 'uci.set' ? CoreError.denied() : <String, Object?>{},
    );
    await expectLater(
      a.w.saveName(const DdnsName(name: 'x'), exists: true, keepPassword: true),
      throwsA(isA<CoreError>()),
    );
    expect(a.ubus.names, ['uci.set', 'uci.revert']);
  });

  test(
    'ddns switch order, missing global and a failure after the commit',
    () async {
      final on = make();
      await on.w.switchDdns(true, hasGlobal: true);
      expect(on.ubus.names, ['uci.set', 'uci.commit', 'rc.init', 'rc.init']);
      expect(on.ubus.log[2].params['action'], 'enable');
      expect(on.ubus.log[3].params['action'], 'start');
      expect(on.q.jobs, 1);

      final off = make();
      await off.w.switchDdns(false, hasGlobal: false);
      expect(off.ubus.names.first, 'uci.add');
      expect(off.ubus.log.first.params['name'], 'global');
      expect(off.ubus.log.first.params['values'], {'is_enabled': '0'});
      expect(off.ubus.log[2].params['action'], 'stop');
      expect(off.ubus.log[3].params['action'], 'disable');

      final old = make(
        handler: (name, _) => name == 'rc.init'
            ? CoreError.notFound()
            : (name == 'file.exec' ? execOk() : <String, Object?>{}),
      );
      await old.w.switchDdns(true, hasGlobal: true);
      expect(old.ubus.execs.map((c) => c.params['command']), [
        '/etc/init.d/ddns',
        '/etc/init.d/ddns',
      ]);

      final fail = make(
        handler: (name, _) =>
            name == 'rc.init' ? CoreError.denied() : <String, Object?>{},
      );
      await expectLater(
        fail.w.switchDdns(true, hasGlobal: true),
        throwsA(isA<CoreError>()),
      );
    },
  );

  test('ddns remove deletes the section and reloads', () async {
    final a = make();
    await a.w.removeName('myddns_ipv4');
    expect(a.ubus.names, ['uci.delete', 'uci.commit', 'rc.init']);
  });

  test('install argv per package manager, one queue job', () async {
    List<String> argv(FakeUbus u) => [
      for (final c in u.execs)
        '${c.params['command']} ${(c.params['params'] as List).join(' ')}',
    ];
    final helper = make(
      handler: (name, _) =>
          name == 'file.stat' ? <String, Object?>{} : execOk(),
    );
    await helper.w.install(PkgEngine.opkg);
    expect(argv(helper.ubus), ['$packageHelper install ddns-scripts']);
    final opkg = make(
      handler: (name, _) =>
          name == 'file.stat' ? CoreError.notFound() : execOk(),
    );
    await opkg.w.install(PkgEngine.opkg);
    expect(argv(opkg.ubus), [
      '/bin/opkg update',
      '/bin/opkg install ddns-scripts',
    ]);
    final a = make(
      handler: (name, _) =>
          name == 'file.stat' ? CoreError.notFound() : execOk(),
    );
    await a.w.install(PkgEngine.apk);
    expect(a.q.jobs, 1);
    expect(
      a.ubus.execs.map(
        (c) =>
            '${c.params['command']} ${(c.params['params'] as List).join(' ')}',
      ),
      ['/usr/bin/apk update', '/usr/bin/apk add ddns-scripts'],
    );
    expect(a.ubus.execs.every((c) => c.timeout == installTimeout), isTrue);
    noShell(a.ubus);
    final full = make(
      handler: (name, _) => name == 'file.stat'
          ? <String, Object?>{}
          : {'code': 1, 'stdout': '', 'stderr': 'No space left on device'},
    );
    await expectLater(
      full.w.install(PkgEngine.opkg),
      throwsA(
        isA<InstallFailed>().having(
          (e) => e.words,
          'words',
          "It didn't install. Check the router has space.",
        ),
      ),
    );
  });

  test('reviewer mode records nothing', () async {
    final a = make(reviewer: true);
    await a.w.service('sqm', 'stop', known);
    await a.w.saveCron(const []);
    await a.w.switchDdns(true, hasGlobal: true);
    await a.w.install(PkgEngine.opkg);
    expect(a.ubus.log, isEmpty);
    expect(a.q.jobs, 0);
  });

  test('lookup output mapping and the test texts', () async {
    expect(readLookup('Name: a\nAddress: 1.2.3.4'), TestOutcome.good);
    expect(
      readLookup("** server can't find x: NXDOMAIN"),
      TestOutcome.notFound,
    );
    expect(readLookup('ServFail'), TestOutcome.notFound);
    expect(readLookup(';; connection timed out'), TestOutcome.noAnswer);
    expect(readLookup(''), TestOutcome.noAnswer);
    expect(readLookup('something else'), TestOutcome.good);

    Future<DdnsTest> run(Object answer, {String host = 'a.example.com'}) =>
        testName(
          FakeSource(diag: (_, _, _) => answer),
          DdnsName(name: 'x', lookupHost: host),
        );
    final good = await run(('Name: a.example.com\nAddress: 1.2.3.4', 0));
    expect(good.good, isTrue);
    expect(
      good.words,
      'The name is found. The service will update it when your address changes.',
    );
    expect(good.output, contains('Address: 1.2.3.4'));
    expect(
      (await run(("can't find a.example.com", 1))).words,
      "The name isn't found (a.example.com). Check it's registered at the service.",
    );
    expect(
      (await run(('', 1))).words,
      'The router got no answer for a.example.com.',
    );
    expect(
      (await run(CoreError.timeout())).words,
      startsWith("Couldn't run the test: "),
    );
    expect(
      (await run(('', 0), host: '')).words,
      'Enter the web address first.',
    );
  });
}
