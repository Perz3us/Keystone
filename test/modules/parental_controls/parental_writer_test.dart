// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/parental_controls/parental_models.dart';
import 'package:keystone/modules/parental_controls/parental_plan.dart';
import 'package:keystone/modules/parental_controls/parental_writer.dart';

import '../diagnostics/fakes.dart' show FakeSource, diagnosticsStatus;
import '../system_backup_upgrade/support.dart' show FakeUbus, execOk;
import 'parental_plan_test.dart' show person;

class CountingQueue extends WriteQueue {
  int jobs = 0;

  @override
  Future<T> run<T>(Future<T> Function() task) {
    jobs++;
    return super.run(task);
  }
}

typedef Rig = ({ParentalWriter w, FakeUbus ubus, CountingQueue queue});

Rig rig({
  bool conntrack = true,
  bool guard = true,
  bool reviewer = false,
  Object? Function(String name, Json params)? extra,
  List<Json> neighbours = const [
    {'ip': '192.168.1.20', 'mac': 'AA:BB:CC:DD:EE:01', 'dev': 'br-lan'},
    {'ip': '192.168.1.21', 'mac': 'aa:bb:cc:dd:ee:77', 'dev': 'br-lan'},
  ],
}) {
  final ubus = FakeUbus((name, params) {
    final e = extra?.call(name, params);
    if (e != null) return e;
    if (name.startsWith('uci.') || name.startsWith('rc.')) {
      return <String, Object?>{};
    }
    if (name == 'file.stat') {
      final path = params['path'];
      if (path == '/etc/config/parental') return {'type': 'file'};
      if (path == conntrackPath && conntrack) return {'type': 'file'};
      return CoreError.notFound();
    }
    if (name == 'file.read') {
      if (params['path'] == '/etc/crontabs/root' && guard) {
        return {'data': '$guardCron\n'};
      }
      if (params['path'] == guardPath && guard) {
        return {'data': guardScript};
      }
      return CoreError.notFound();
    }
    if (name == 'file.write') return <String, Object?>{};
    if (name == 'file.exec') return execOk();
    return null;
  });
  final queue = CountingQueue();
  final w = ParentalWriter(
    null,
    queue,
    reviewer,
    FakeSource(diagnostics: diagnosticsStatus(neighbours: neighbours)),
    ubus: ubus,
    safe: () => SafeApply(
      ubus: ubus,
      pin: () {},
      unpin: () {},
      signIn: () async {},
      sleep: (_) async {},
    ),
  );
  return (w: w, ubus: ubus, queue: queue);
}

void main() {
  test(
    'a pause is one queue job: stage, apply, reload, cut the device',
    () async {
      final r = rig();
      final result = await r.w.save(
        person(paused: true),
        const RouterConfigs(),
      );
      expect(result, ApplyResult.unprotected);
      expect(r.queue.jobs, 1);
      expect(
        r.ubus.names,
        containsAllInOrder(['uci.add', 'uci.order', 'uci.apply']),
      );
      final rc = [
        for (final c in r.ubus.log)
          if (c.name == 'rc.init') '${c.params['name']} ${c.params['action']}',
      ];
      expect(rc, ['firewall reload']);
      expect(
        r.ubus.execs.map((c) => [c.params['command'], c.params['params']]),
        [
          [
            conntrackPath,
            ['-D', '-s', '192.168.1.20'],
          ],
          [
            conntrackPath,
            ['-D', '-d', '192.168.1.20'],
          ],
        ],
      );
    },
  );

  test(
    'dnsmasq restarts only when dhcp changed; filter cuts DNS only',
    () async {
      final r = rig();
      await r.w.save(
        person(filter: ContentFilterDns.cloudflareFamilySafe),
        const RouterConfigs(),
        filterChanged: true,
      );
      final rc = [
        for (final c in r.ubus.log)
          if (c.name == 'rc.init') '${c.params['name']} ${c.params['action']}',
      ];
      expect(rc, ['firewall reload', 'dnsmasq restart']);
      final argv = [for (final c in r.ubus.execs) c.params['params'] as List];
      expect(argv, hasLength(4));
      expect(argv.every((a) => a.contains('53')), isTrue);
    },
  );

  test('no conntrack binary means no exec', () async {
    final r = rig(conntrack: false);
    await r.w.save(person(paused: true), const RouterConfigs());
    expect(r.ubus.execs, isEmpty);
  });

  test('a plain edit with nothing blocked sends no conntrack', () async {
    final r = rig();
    await r.w.save(person(limit: 60), const RouterConfigs());
    expect(r.ubus.execs, isEmpty);
  });

  test('no shell anywhere and no command with spaces', () async {
    final r = rig(guard: false);
    await r.w.save(
      person(paused: true, filter: ContentFilterDns.openDnsFamilyShield),
      const RouterConfigs(),
      filterChanged: true,
    );
    for (final c in r.ubus.execs) {
      expect(c.params['command'], isNot(contains(' ')));
      expect(c.params['command'], isNot(endsWith('sh')));
    }
  });

  test(
    'missing guard is written, crontab gets one line and old one-shots go',
    () async {
      final r = rig(
        guard: false,
        extra: (name, params) =>
            name == 'file.read' && params['path'] == '/etc/crontabs/root'
            ? {
                'data':
                    '0 3 * * * /sbin/reboot\n'
                    '5 21 1 1 * uci delete firewall.parental_pause_x\n',
              }
            : null,
      );
      await r.w.save(person(paused: true), const RouterConfigs());
      final writes = [
        for (final c in r.ubus.log)
          if (c.name == 'file.write') c.params,
      ];
      expect(writes.first['path'], guardPath);
      expect(writes.first['mode'], 493);
      expect(writes.first['data'], contains(guardVersion));
      expect(writes.last['path'], '/etc/crontabs/root');
      expect(writes.last['data'], '0 3 * * * /sbin/reboot\n$guardCron\n');
      final rc = [
        for (final c in r.ubus.log)
          if (c.name == 'rc.init') '${c.params['name']} ${c.params['action']}',
      ];
      expect(rc, containsAll(['cron enable', 'cron restart']));
    },
  );

  test('creates a missing parental config before adding a profile', () async {
    final r = rig(
      extra: (name, params) =>
          name == 'file.stat' && params['path'] == '/etc/config/parental'
          ? CoreError.notFound()
          : null,
    );
    await r.w.save(person(limit: 60), const RouterConfigs());
    expect(r.ubus.names, containsAllInOrder(['file.write', 'uci.add']));
    final write = r.ubus.log.singleWhere((c) => c.name == 'file.write');
    expect(write.params['append'], true);
    expect(write.params['path'], '/etc/config/parental');
  });

  test('a current guard is left alone', () async {
    final r = rig();
    await r.w.save(person(paused: true), const RouterConfigs());
    expect(r.ubus.names, isNot(contains('file.write')));
  });

  test('repairs a missing cron entry even with a current guard', () async {
    final r = rig(
      extra: (name, params) =>
          name == 'file.read' && params['path'] == '/etc/crontabs/root'
          ? {'data': '0 3 * * * /sbin/reboot\n'}
          : null,
    );
    await r.w.installGuard();
    final write = r.ubus.log.singleWhere((c) => c.name == 'file.write');
    expect(write.params['data'], '0 3 * * * /sbin/reboot\n$guardCron\n');
  });

  test('guard script fixes the old bugs', () {
    expect(guardScript, contains('exp=\$(( exp / 1000 ))'));
    expect(guardScript, contains('has_day "\$YDAY"'));
    expect(guardScript, contains('REACHABLE|DELAY'));
    expect(
      guardScript,
      contains('uci -q delete firewall.parental_pause_\$sec'),
    );
  });

  test('staging failure reverts every touched config and rethrows', () async {
    final r = rig(
      extra: (name, params) => name == 'uci.order' ? CoreError.denied() : null,
    );
    await expectLater(
      r.w.save(person(paused: true), const RouterConfigs()),
      throwsA(isA<CoreError>()),
    );
    final reverted = [
      for (final c in r.ubus.log)
        if (c.name == 'uci.revert') c.params['config'],
    ];
    expect(reverted, containsAll(['parental', 'firewall']));
    expect(r.ubus.names, isNot(contains('uci.apply')));
  });

  test('remove deletes and applies in one job', () async {
    final r = rig();
    await r.w.remove(
      'abc123',
      RouterConfigs(
        parental: const {
          'abc123': {'.type': 'profile'},
        },
        firewall: {
          for (final n in ruleNames('abc123')) n: {'.type': 'rule'},
        },
      ),
    );
    expect(r.queue.jobs, 1);
    expect(r.ubus.names.where((n) => n == 'uci.delete').length, 9);
  });

  test('reviewer mode sends nothing', () async {
    final r = rig(reviewer: true);
    expect(
      await r.w.save(person(paused: true), const RouterConfigs()),
      ApplyResult.done,
    );
    expect(await r.w.remove('abc123', const RouterConfigs()), ApplyResult.done);
    expect(r.ubus.log, isEmpty);
  });

  test(
    'wan zone comes from the firewall zone holding the wan interface',
    () async {
      final r = rig();
      expect(
        await r.w.wanZone({
          'z1': {
            '.type': 'zone',
            'name': 'lan',
            'network': ['lan'],
          },
          'z2': {
            '.type': 'zone',
            'name': 'internet',
            'network': ['wan', 'wan6'],
          },
        }),
        'internet',
      );
      expect(await r.w.wanZone({}), 'wan');
    },
  );

  test('crontab helper keeps other lines and adds the guard once', () {
    expect(crontabWithGuard(''), '$guardCron\n');
    expect(crontabWithGuard('$guardCron\n'), '$guardCron\n');
  });
}
