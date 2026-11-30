// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/package_install.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/sqm/sqm_models.dart';
import 'package:keystone/modules/sqm/sqm_provider.dart';

import 'harness.dart';

Object? router(String name, Json params) {
  if (name == 'file.exec') {
    return '${params['command']}'.endsWith('/tc') ? execOk(tcCake()) : execOk();
  }
  return present(name, params);
}

SqmSource modem({String enabled = '0', List<String>? running}) => SqmSource(
  queues: [queue('eth1', enabled: enabled, device: 'wwan0')],
  interfaces: [wan('wwan0')],
  running: running,
);

List<String> actions(Rig rig) => [
  for (final c in rig.ubus.log)
    if (c.name == 'rc.init') '${c.params['action']}',
];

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reads', () {
    test('an unsupported config means not installed', () async {
      final rig = Rig(
        source: SqmSource(
          moduleError: CoreError.agent(AgentErrorCode.unsupported, 'no sqm'),
        ),
        handler: router,
      );
      final s = await rig.open();
      expect(s.loading, isFalse);
      expect(s.failed, isFalse);
      expect(s.installed, isFalse);
    });

    test('a config without the init script is not installed', () async {
      final rig = Rig(
        source: modem(),
        handler: (name, params) =>
            name == 'file.stat' ? CoreError.notFound() : router(name, params),
      );
      expect((await rig.open()).installed, isFalse);
    });

    test('a leftover config never shows the form before Install it', () async {
      final stat = Completer<Object?>();
      final rig = Rig(
        source: modem(),
        handler: (name, params) =>
            name == 'file.stat' ? stat.future : router(name, params),
      );
      final seen = <(bool, bool)>[];
      rig.container.listen(
        sqmProvider('r1'),
        (_, s) => seen.add((s.loading, s.installed)),
        fireImmediately: true,
      );
      await rig.settle();
      expect(rig.state.loading, isTrue);
      stat.complete(CoreError.notFound());
      await rig.settle();
      expect(rig.state.loading, isFalse);
      expect(rig.state.installed, isFalse);
      expect(seen.where((e) => !e.$1 && e.$2), isEmpty);
    });

    test('a stat that is refused still counts as installed', () async {
      final rig = Rig(
        source: modem(),
        handler: (name, params) =>
            name == 'file.stat' ? CoreError.denied() : router(name, params),
      );
      expect((await rig.open()).installed, isTrue);
    });

    test('a failed read with nothing shown is a failure', () async {
      final rig = Rig(
        source: SqmSource(moduleError: CoreError.timeout()),
        handler: router,
      );
      final s = await rig.open();
      expect(s.failed, isTrue);
      expect(s.loading, isFalse);
    });

    test('nobody signed in is a failure, not a throw', () async {
      final rig = Rig(
        source: SqmSource(moduleError: CoreError.sessionLost()),
        session: false,
      );
      final s = await rig.open();
      expect(s.failed, isTrue);
    });

    test('installed state, queues and the shown queue on the wan', () async {
      final rig = Rig(
        source: SqmSource(
          queues: [
            queue('a', device: 'eth1'),
            queue('b', index: 1, device: 'eth0.2', enabled: '1'),
          ],
          interfaces: [
            wan('eth0.2'),
            wan('lo', isWan: false),
            wan('br-lan', isWan: false),
            wan('eth0.2'),
          ],
          running: ['eth0.2'],
        ),
        handler: router,
      );
      final s = await rig.open();
      expect(s.installed, isTrue);
      expect(s.queues.map((q) => q.name), ['a', 'b']);
      expect(s.primary, 'eth0.2');
      expect(s.shown!.name, 'b');
      expect(s.interfaces, ['br-lan', 'eth0.2']);
      expect(s.on, isTrue);
    });

    test('the first queue is shown when none is on the wan', () async {
      final rig = Rig(source: modem(), handler: router);
      final s = await rig.open();
      expect(s.shown!.name, 'eth1');
      expect(s.on, isFalse);
    });

    test('the primary skips tunnels and down links', () {
      String? primary(List<Json> list) =>
          sqmPrimary([for (final i in list) NetInterface.fromJson(i)]);
      final tunnel = wan('wg0', proto: 'wireguard');
      expect(primary([tunnel, wan('wwan0')]), 'wwan0');
      expect(primary([wan('wwan0'), tunnel]), 'wwan0');
      expect(primary([tunnel]), isNull);
      expect(primary([wan('eth0', up: false)]), isNull);
      expect(primary([wan('eth0', gateway: '')]), isNull);
      expect(primary([wan('eth0', isWan: false)]), isNull);
    });

    test('running comes from the status list when there is one', () async {
      final yes = Rig(
        source: modem(enabled: '1', running: ['wwan0']),
      );
      expect((await yes.open()).on, isTrue);
      final no = Rig(
        source: modem(enabled: '1', running: ['eth0']),
      );
      expect((await no.open()).on, isFalse);
      final off = Rig(
        source: modem(enabled: '0', running: ['wwan0']),
      );
      expect((await off.open()).on, isFalse);
    });

    test('without a status list a shaping root qdisc means running', () async {
      final rig = Rig(
        source: modem(enabled: '1'),
        handler: router,
      );
      await rig.open();
      expect(rig.state.on, isFalse);
      rig.container.read(visibleProvider.notifier).show('sqm');
      await rig.settle();
      expect(rig.state.on, isTrue);
      expect(rig.state.tc!.kind, 'cake');
    });

    test('offloading and the defaults section name', () async {
      final rig = Rig(
        source: modem()..defaults = {'flow_offloading_hw': '1'},
        handler: router,
      );
      final s = await rig.open();
      expect(s.offloading, isTrue);
      expect(s.defaultsName, 'cfg01');
      final quiet = Rig(source: modem(), handler: router);
      expect((await quiet.open()).offloading, isFalse);
    });

    test('the package manager comes from the router info', () async {
      final rig = Rig(source: modem()..pkg = 'apk', handler: router);
      expect((await rig.open()).pkg, PkgEngine.apk);
    });
  });

  group('tc poll', () {
    int tcCalls(Rig rig) => rig.ubus.execs.length;

    test(
      'reads once when shown, then on each tick, shown device only',
      () async {
        final rig = Rig(
          source: SqmSource(
            queues: [
              queue('a', device: 'wwan0', enabled: '1'),
              queue('b', index: 1, device: 'eth9', enabled: '1'),
            ],
            interfaces: [wan('wwan0')],
          ),
          handler: router,
        );
        await rig.open();
        expect(tcCalls(rig), 0);
        final visible = rig.container.read(visibleProvider.notifier);
        visible.show('sqm');
        await rig.settle();
        expect(tcCalls(rig), 1);
        expect(rig.ubus.execs.single.args.last, 'wwan0');
        rig.timers.fire();
        await rig.settle();
        expect(tcCalls(rig), 2);
      },
    );

    test('a tick while one read is running is skipped', () async {
      final gate = Completer<Object?>();
      final rig = Rig(
        source: modem(enabled: '1'),
        handler: (name, params) =>
            name == 'file.exec' ? gate.future : router(name, params),
      );
      await rig.open();
      rig.container.read(visibleProvider.notifier).show('sqm');
      await rig.settle();
      expect(tcCalls(rig), 1);
      rig.timers.fire();
      await rig.settle();
      expect(tcCalls(rig), 1);
      gate.complete(execOk(tcCake(dropped: 4)));
      await rig.settle();
      expect(rig.state.tc!.dropped, 4);
      rig.timers.fire();
      await rig.settle();
      expect(tcCalls(rig), 2);
    });

    test('it stops when hidden or in the background and resumes', () async {
      final rig = Rig(
        source: modem(enabled: '1'),
        handler: router,
      );
      await rig.open();
      final visible = rig.container.read(visibleProvider.notifier);
      visible.show('sqm');
      await rig.settle();
      expect(rig.timers.live, isNotNull);
      visible.hide('sqm');
      expect(rig.timers.live, isNull);
      visible.show('sqm');
      await rig.settle();
      expect(rig.timers.live, isNotNull);
      rig.container.read(foregroundProvider.notifier).set(false);
      expect(rig.timers.live, isNull);
      final before = tcCalls(rig);
      rig.container.read(foregroundProvider.notifier).set(true);
      await rig.settle();
      expect(tcCalls(rig), before + 1);
    });

    test('it never starts when nothing is installed or shown', () async {
      final rig = Rig(source: SqmSource(interfaces: [wan('eth0')]));
      await rig.open();
      rig.container.read(visibleProvider.notifier).show('sqm');
      await rig.settle();
      expect(rig.timers.live, isNull);
      expect(tcCalls(rig), 0);
    });

    test('it stops on dispose', () async {
      final rig = Rig(
        source: modem(enabled: '1'),
        handler: router,
      );
      await rig.open();
      rig.container.read(visibleProvider.notifier).show('sqm');
      await rig.settle();
      expect(rig.timers.live, isNotNull);
      rig.container.dispose();
      expect(rig.timers.live, isNull);
    });

    test('a failing tc leaves no reading and no error', () async {
      final rig = Rig(
        source: modem(enabled: '1'),
        handler: (name, params) =>
            name == 'file.exec' ? CoreError.notFound() : router(name, params),
      );
      await rig.open();
      rig.container.read(visibleProvider.notifier).show('sqm');
      await rig.settle();
      expect(rig.state.tc, isNull);
      expect(rig.state.failed, isFalse);
    });
  });

  group('writes', () {
    Future<(Rig, String?)> save({
      SqmSource? source,
      Handler? handler,
      bool? enabled = true,
      SqmPreset? preset,
      int download = 90000,
    }) async {
      final rig = Rig(source: source ?? modem(), handler: handler ?? router);
      await rig.open();
      final result = await rig.model.save(
        queue: rig.state.shown,
        device: 'wwan0',
        download: download,
        upload: 9000,
        preset: preset,
        enabled: enabled,
      );
      return (rig, result);
    }

    test('save stages, applies, then one service step in one job', () async {
      final (rig, result) = await save();
      expect(result, isNull);
      expect(rig.writes.jobs, 1);
      expect(rig.ubus.names.take(4), [
        'uci.set',
        'uci.apply',
        'rc.init',
        'rc.init',
      ]);
      expect(actions(rig), ['enable', 'restart']);
      final set = rig.ubus.log.first.params;
      expect(set['config'], 'sqm');
      expect(set['section'], 'eth1');
    });

    test('without a changed type only the plain fields are sent', () async {
      final (rig, _) = await save();
      final values = rig.ubus.log.first.params['values'] as Map;
      expect(values.keys, ['enabled', 'interface', 'download', 'upload']);
      expect(values['download'], '90000');
      expect(values['enabled'], '1');
    });

    test('a hand tuned queue keeps its link layer on a speed change', () async {
      final source = SqmSource(
        queues: [
          queue('eth1', device: 'wwan0', linklayer: 'ethernet', overhead: '18'),
        ],
        interfaces: [wan('wwan0')],
      );
      final (rig, _) = await save(source: source, enabled: null);
      final values = rig.ubus.log.first.params['values'] as Map;
      expect(values.containsKey('linklayer'), isFalse);
      expect(values.containsKey('overhead'), isFalse);
      expect(values['enabled'], '0');
    });

    test('a changed type sends the preset fields', () async {
      final (rig, _) = await save(preset: SqmPreset.byId('layer_cake'));
      final values = rig.ubus.log.first.params['values'] as Map;
      expect(values['script'], 'layer_cake.qos');
      expect(values['qdisc_advanced'], '1');
      expect(values['egress_ecn'], 'NOECN');
    });

    test('a new queue is added first under a free name', () async {
      final rig = Rig(
        source: SqmSource(interfaces: [wan('sqm1')], queues: []),
        handler: router,
      );
      await rig.open();
      final result = await rig.model.save(
        device: 'sqm1',
        download: 1000,
        upload: 500,
        preset: SqmPreset.byId('cake_fiber'),
      );
      expect(result, isNull);
      expect(rig.ubus.names.take(2), ['uci.add', 'uci.set']);
      expect(rig.ubus.log.first.params['name'], 'sqm2');
      expect(rig.ubus.log[1].params['section'], 'sqm2');
      expect(actions(rig), ['stop', 'disable']);
    });

    test('turning the only enabled queue off stops the service', () async {
      final (rig, _) = await save(
        source: modem(enabled: '1', running: ['wwan0']),
        enabled: false,
      );
      expect(actions(rig), ['stop', 'disable']);
    });

    test('another enabled queue keeps the service running', () async {
      final source = SqmSource(
        queues: [
          queue('a', device: 'wwan0', enabled: '1'),
          queue('b', index: 1, device: 'eth9', enabled: '1'),
        ],
        interfaces: [wan('wwan0')],
      );
      final (rig, _) = await save(source: source, enabled: false);
      expect(actions(rig), ['enable', 'restart']);
    });

    test('a staging error reverts the config and says so', () async {
      final (rig, result) = await save(
        handler: (name, params) =>
            name == 'uci.set' ? CoreError.ubus(2) : router(name, params),
      );
      expect(result, sqmFailed);
      expect(rig.ubus.names, contains('uci.revert'));
      expect(rig.ubus.names, isNot(contains('uci.apply')));
      expect(actions(rig), isEmpty);
    });

    test('without rc the init script is called directly', () async {
      final (rig, result) = await save(
        handler: (name, params) => name == 'rc.init'
            ? CoreError.methodMissing()
            : router(name, params),
      );
      expect(result, isNull);
      final init = [
        for (final c in rig.ubus.execs)
          if (c.command == '/etc/init.d/sqm') c.args.single,
      ];
      expect(init, ['enable', 'restart']);
    });

    test('a restart that fails after a good apply has its own text', () async {
      final (_, result) = await save(
        handler: (name, params) => switch (name) {
          'rc.init' => CoreError.notFound(),
          'file.exec' => execFail(),
          _ => router(name, params),
        },
      );
      expect(result, sqmNotRestarted);
    });

    test('a rollback restarts the service once with the old values', () async {
      final ubus = FakeUbus(router);
      final result =
          await SqmWriter(
            queue: WriteQueue(),
            ubus: ubus,
            safe: () => RolledBack(ubus),
          ).save(
            'eth1',
            create: false,
            values: const {'enabled': '1'},
            anyEnabled: true,
          );
      expect(result, ApplyResult.rolledBack);
      expect(
        [
          for (final c in ubus.log)
            if (c.name == 'rc.init') c.params['action'],
        ],
        ['restart'],
      );
    });

    test('a rolled back save says nothing was changed', () async {
      final (_, result) = await save(
        handler: (name, params) =>
            name == 'uci.apply' ? CoreError.ubus(1) : router(name, params),
      );
      expect(result, sqmFailed);
    });

    test('turning smoothing on without cake says so', () async {
      final (_, result) = await save(
        handler: (name, params) =>
            name == 'file.exec' && '${params['command']}'.endsWith('/tc')
            ? execOk('qdisc pfifo_fast 0: root refcnt 2 bands 3\n')
            : router(name, params),
      );
      expect(result, sqmNoCake);
    });

    test('a missing tc after a save is not an error', () async {
      final (_, result) = await save(
        handler: (name, params) =>
            name == 'file.exec' ? CoreError.notFound() : router(name, params),
      );
      expect(result, isNull);
    });

    test(
      'offloading goes through the firewall writer by section name',
      () async {
        final rig = Rig(
          source: modem()..defaults = {'flow_offloading': '1'},
          handler: router,
        );
        await rig.open();
        expect(await rig.model.offloadingOff(), isNull);
        final set = rig.ubus.log.firstWhere((c) => c.name == 'uci.set').params;
        expect(set['config'], 'firewall');
        expect(set['section'], 'cfg01');
        expect(set['values'], {
          'flow_offloading': '0',
          'flow_offloading_hw': '0',
        });
        expect(rig.ubus.names, contains('uci.apply'));
      },
    );

    test('offloading off without a section name does nothing', () async {
      final rig = Rig(source: modem(), handler: router);
      await rig.open();
      expect(await rig.model.offloadingOff(), sqmFailed);
      expect(rig.ubus.names, isNot(contains('uci.set')));
    });

    test('with no session a write fails with the plain text', () async {
      final rig = Rig(source: modem(), session: false);
      await rig.open();
      final result = await rig.model.save(
        device: 'wwan0',
        download: 1,
        upload: 1,
      );
      expect(result, sqmFailed);
    });
  });

  group('install', () {
    Object? noHelper(String name, Json params) =>
        name == 'file.stat' && params['path'] != '/etc/init.d/sqm'
        ? CoreError.notFound()
        : router(name, params);

    List<String> commands(Rig rig) => [
      for (final c in rig.ubus.execs) '${c.command} ${c.args.join(' ')}',
    ];

    test('the package helper installs both packages with argv only', () async {
      final rig = Rig(source: modem(), handler: router);
      await rig.open();
      expect(await rig.model.install(), isNull);
      expect(commands(rig), [
        '/usr/libexec/package-manager-call install sqm-scripts kmod-sched-cake',
      ]);
      expect(rig.ubus.execs.single.timeout, const Duration(seconds: 120));
      expect(rig.writes.jobs, 1);
    });

    test('opkg updates, installs, then tries the cake module', () async {
      final rig = Rig(
        source: modem(),
        handler: (name, params) => '${params['params']}'.contains('kmod')
            ? {'code': 1, 'stdout': '', 'stderr': 'Unknown package'}
            : noHelper(name, params),
      );
      await rig.open();
      expect(await rig.model.install(), isNull);
      expect(commands(rig).where((c) => c.startsWith('/bin/opkg')), [
        '/bin/opkg update',
        '/bin/opkg install sqm-scripts',
        '/bin/opkg install kmod-sched-cake',
      ]);
    });

    test('a missing cake module package is ignored', () async {
      for (final text in [
        "Unknown package 'kmod-sched-cake'.",
        'ERROR: unable to select packages: kmod-sched-cake (no such package)',
      ]) {
        final rig = Rig(
          source: modem(),
          handler: (name, params) => '${params['params']}'.contains('kmod')
              ? {'code': 1, 'stdout': '', 'stderr': text}
              : noHelper(name, params),
        );
        await rig.open();
        expect(await rig.model.install(), isNull);
      }
    });

    test('any other cake module failure fails the install', () async {
      final rig = Rig(
        source: modem(),
        handler: (name, params) => '${params['params']}'.contains('kmod')
            ? {'code': 1, 'stdout': '', 'stderr': 'No space left on device'}
            : noHelper(name, params),
      );
      await rig.open();
      expect(
        await rig.model.install(),
        "It didn't install. Check the router has space.",
      );
    });

    test('apk uses its own commands', () async {
      final rig = Rig(source: modem()..pkg = 'apk', handler: noHelper);
      await rig.open();
      expect(await rig.model.install(), isNull);
      expect(commands(rig).where((c) => c.startsWith('/usr/bin/apk')), [
        '/usr/bin/apk update',
        '/usr/bin/apk add sqm-scripts',
        '/usr/bin/apk add kmod-sched-cake',
      ]);
    });

    Handler failing(String stderr, {String? update}) =>
        (String name, Json params) {
          if (name != 'file.exec') return noHelper(name, params);
          final args = params['params'] as List;
          if (args.first == 'update') {
            return update == null
                ? execOk()
                : {'code': 1, 'stdout': '', 'stderr': update};
          }
          return {'code': 1, 'stdout': '', 'stderr': stderr};
        };

    Future<String?> failWith(String stderr, {String? update}) async {
      final rig = Rig(
        source: modem(),
        handler: failing(stderr, update: update),
      );
      await rig.open();
      final problem = await rig.model.install();
      expect(rig.state.installing, isFalse);
      return problem;
    }

    test('a full disk is reported as space', () async {
      expect(
        await failWith('No space left on device'),
        "It didn't install. Check the router has space.",
      );
    });

    test('no internet is reported as such', () async {
      expect(
        await failWith(
          'Unknown package',
          update: 'wget: bad address downloads.openwrt.org',
        ),
        "It didn't install. The router couldn't reach the internet.",
      );
    });

    test('anything else is the short text', () async {
      expect(await failWith('post-install failed'), "It didn't install.");
    });

    test('the wording helper reads the raw output', () {
      expect(installProblem('ENOSPC'), contains('space'));
      expect(installProblem('Could not resolve host'), contains('internet'));
      expect(installProblem(''), "It didn't install.");
    });
  });

  group('demo mode', () {
    test('reads the demo, keeps writes local and sends nothing', () async {
      final rig = Rig(reviewer: true);
      final s = await rig.open();
      expect(s.installed, isTrue);
      expect(s.queues.map((q) => q.name), ['eth0', 'eth1']);
      expect(s.shown!.download, 100000);
      expect(s.on, isTrue);
      rig.container.read(visibleProvider.notifier).show('sqm');
      await rig.settle();
      expect(rig.state.tc!.dropped, 14);
      final result = await rig.model.save(
        queue: rig.state.shown,
        device: 'eth0',
        download: 50000,
        upload: 5000,
        enabled: false,
      );
      expect(result, isNull);
      expect(rig.state.shown!.download, 50000);
      expect(rig.state.on, isFalse);
      expect(await rig.model.install(), isNull);
      expect(rig.ubus.log, isEmpty);
    });
  });

  group('per router', () {
    test('the cached reply shows at once and never crosses routers', () async {
      final cache = MemoryCache();
      final first = Rig(
        source: modem(enabled: '1'),
        cache: cache,
      );
      await first.open();
      await first.settle();
      expect(cache.held, isNotEmpty);
      final second = Rig(
        source: modem(enabled: '1')..gate = Completer<void>().future,
        cache: cache,
      );
      final s = await second.open();
      expect(s.loading, isFalse);
      expect(s.shown!.name, 'eth1');
      final other = second.container.read(sqmProvider('r2'));
      expect(other.loading, isTrue);
      expect(other.shown, isNull);
    });
  });

  group('refresh and disposal', () {
    test('a refresh while a read is running does not start another', () async {
      final gate = Completer<Object?>();
      final rig = Rig(
        source: modem(enabled: '1'),
        handler: (name, params) =>
            name == 'file.exec' ? gate.future : router(name, params),
      );
      await rig.open();
      rig.container.read(visibleProvider.notifier).show('sqm');
      await rig.settle();
      expect(rig.ubus.execs, hasLength(1));
      await rig.model.refresh();
      expect(rig.ubus.execs, hasLength(1));
      gate.complete(execOk(tcCake()));
      await rig.settle();
    });

    test('a refresh and a cached open never fall back to loading', () async {
      final cache = MemoryCache();
      final first = Rig(
        source: modem(enabled: '1'),
        cache: cache,
      );
      await first.open();
      await first.settle();
      final stat = Completer<Object?>();
      final second = Rig(
        source: modem(enabled: '1'),
        cache: cache,
        handler: (name, params) =>
            name == 'file.stat' ? stat.future : router(name, params),
      );
      final seen = <bool>[];
      second.container.listen(
        sqmProvider('r1'),
        (_, s) => seen.add(s.loading),
        fireImmediately: true,
      );
      await second.settle();
      expect(second.state.installed, isTrue);
      stat.complete(<String, Object?>{});
      await second.settle();
      await second.model.refresh();
      await second.settle();
      expect(seen.skipWhile((loading) => loading), everyElement(isFalse));
      expect(seen.last, isFalse);
      expect(second.state.shown, isNotNull);
    });

    test('a save that ends after dispose does not throw', () async {
      final gate = Completer<Object?>();
      final rig = Rig(
        source: modem(),
        handler: (name, params) =>
            name == 'uci.apply' ? gate.future : router(name, params),
      );
      await rig.open();
      final model = rig.model;
      final pending = model.save(
        queue: rig.state.shown,
        device: 'wwan0',
        download: 1000,
        upload: 500,
        enabled: true,
      );
      await rig.settle();
      rig.container.dispose();
      gate.complete(<String, Object?>{});
      expect(await pending, isNull);
    });

    test('closing the screen mid-install still re-reads the caps', () async {
      final gate = Completer<Object?>();
      final rig = Rig(
        source: modem(),
        handler: (name, params) =>
            name == 'file.exec' ? gate.future : router(name, params),
      );
      rig.container.listen(capsProvider, (_, _) {});
      await rig.open();
      final pending = rig.model.install();
      await rig.settle();
      final before = rig.source.infoReads;
      rig.shown!.close();
      await rig.settle();
      gate.complete(execOk());
      expect(await pending, isNull);
      await rig.settle();
      expect(rig.source.infoReads, greaterThan(before));
    });

    test('an install that ends after dispose still counts', () async {
      final gate = Completer<Object?>();
      final rig = Rig(
        source: modem(),
        handler: (name, params) =>
            name == 'file.exec' ? gate.future : router(name, params),
      );
      await rig.open();
      final model = rig.model;
      final pending = model.install();
      await rig.settle();
      rig.container.dispose();
      gate.complete(execOk());
      expect(await pending, isNull);
    });
  });
}
