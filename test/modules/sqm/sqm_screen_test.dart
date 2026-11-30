// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/sqm/screens/sqm_screen.dart';

import 'harness.dart';

Object? answer(String name, Json params) {
  if (name == 'file.exec') {
    return '${params['command']}'.endsWith('/tc') ? execOk(tcCake()) : execOk();
  }
  return present(name, params);
}

Future<void> pumpScreen(WidgetTester t, Rig rig) async {
  t.view.physicalSize = const Size(420, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(milliseconds: 10));
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: rig.container,
      child: MaterialApp(
        navigatorObservers: [coreRouteObserver],
        theme: keystoneLight(),
        home: const SqmScreen(routerId: 'r1'),
      ),
    ),
  );
  await settle(t);
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

SqmSource modem({
  List<Map<String, Object?>>? queues,
  List<Map<String, Object?>>? interfaces,
}) => SqmSource(
  queues: queues ?? [queue('eth1', enabled: '1', device: 'wwan0')],
  interfaces: interfaces ?? [wan('wwan0')],
  running: ['wwan0'],
);

void main() {
  testWidgets('first load shows the spinner', (t) async {
    final rig = Rig(
      source: modem()..gate = Completer<void>().future,
      handler: answer,
    );
    await pumpScreen(t, rig);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Smooth connection'), findsOneWidget);
  });

  testWidgets('a failed first read offers to try again', (t) async {
    final source = SqmSource(moduleError: CoreError.timeout());
    final rig = Rig(source: source, handler: answer);
    await pumpScreen(t, rig);
    expect(
      find.text(
        "Keystone couldn't read the smoothing settings from the router.",
      ),
      findsOneWidget,
    );
    final reads = source.sqmReads;
    await t.tap(find.text('Try again'));
    await settle(t);
    expect(source.sqmReads, reads + 1);
  });

  group('not installed', () {
    SqmSource missing([String pkg = 'opkg']) => SqmSource(
      moduleError: CoreError.agent(AgentErrorCode.unsupported, 'none'),
      pkg: pkg,
    );

    testWidgets('explains and offers the install', (t) async {
      await pumpScreen(t, Rig(source: missing(), handler: answer));
      expect(
        find.text(
          'When someone downloads or streams, calls and games on the same '
          'connection start to lag. Smoothing keeps a little room free so '
          'they stay quick.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'It needs a small add-on on the router (sqm-scripts, under 1 MB).',
        ),
        findsOneWidget,
      );
      expect(find.text('Install it'), findsOneWidget);
    });

    testWidgets('installing disables the button, a failure says why', (
      t,
    ) async {
      final gate = Completer<Object?>();
      final rig = Rig(
        source: missing(),
        handler: (name, params) => name == 'file.exec'
            ? gate.future
            : name == 'file.stat'
            ? CoreError.notFound()
            : answer(name, params),
      );
      await pumpScreen(t, rig);
      await t.tap(find.text('Install it'));
      await t.pump();
      expect(find.text('Installing…'), findsOneWidget);
      final button = t.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);
      gate.complete({'code': 1, 'stdout': '', 'stderr': 'No space left'});
      await settle(t);
      expect(
        find.text("It didn't install. Check the router has space."),
        findsOneWidget,
      );
      expect(find.text('Install it'), findsOneWidget);
    });

    testWidgets('a router that cannot add software has no button', (t) async {
      await pumpScreen(t, Rig(source: missing('none'), handler: answer));
      expect(
        find.text(
          "This router can't add software, so smoothing can't be set up here.",
        ),
        findsOneWidget,
      );
      expect(find.text('Install it'), findsNothing);
    });
  });

  group('installed', () {
    testWidgets('shows the switch, speeds and the health line', (t) async {
      final rig = Rig(source: modem(), handler: answer);
      await pumpScreen(t, rig);
      rig.container.read(visibleProvider.notifier).show('sqm');
      await settle(t);
      expect(find.text('Smoothing'), findsOneWidget);
      expect(find.text('Nothing waiting'), findsOneWidget);
      expect(find.text('Your speeds'), findsOneWidget);
      expect(find.text('85'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('the custom type shows only when no preset matches', (t) async {
      final plain = Rig(source: modem(), handler: answer);
      await pumpScreen(t, plain);
      expect(find.text('Set up by hand on the router'), findsNothing);
      final custom = Rig(
        source: modem(
          queues: [queue('eth1', device: 'wwan0', script: 'mine.qos')],
        ),
        handler: answer,
      );
      await pumpScreen(t, custom);
      expect(find.text('Set up by hand on the router'), findsOneWidget);
    });

    testWidgets('the connection choice needs more than one interface', (
      t,
    ) async {
      await pumpScreen(t, Rig(source: modem(), handler: answer));
      expect(find.text('Smooth this connection'), findsNothing);
      final two = Rig(
        source: modem(interfaces: [wan('wwan0'), wan('br-lan', isWan: false)]),
        handler: answer,
      );
      await pumpScreen(t, two);
      expect(find.text('Smooth this connection'), findsOneWidget);
    });

    testWidgets('other queues are counted in plain words', (t) async {
      SqmSource with_(int n) => modem(
        queues: [
          queue('a', device: 'wwan0'),
          for (var i = 1; i <= n; i++) queue('q$i', index: i, device: 'x$i'),
        ],
      );
      await pumpScreen(t, Rig(source: with_(1), handler: answer));
      expect(
        find.text(
          'This router has 1 more queue set up. Keystone leaves it as they are.',
        ),
        findsOneWidget,
      );
      await pumpScreen(t, Rig(source: with_(2), handler: answer));
      expect(
        find.text(
          'This router has 2 more queues set up. Keystone leaves them as they are.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a speed change enables save and sends one write', (t) async {
      final rig = Rig(source: modem(), handler: answer);
      await pumpScreen(t, rig);
      await t.enterText(find.widgetWithText(TextField, '85'), '90');
      await t.pump();
      await t.tap(find.text('Save'));
      await settle(t);
      final set = rig.ubus.log.firstWhere((c) => c.name == 'uci.set').params;
      expect((set['values'] as Map)['download'], '90000');
      expect(rig.writes.jobs, 1);
    });

    testWidgets('a refused write says nothing was changed', (t) async {
      final rig = Rig(
        source: modem(),
        handler: (name, params) =>
            name == 'uci.set' ? CoreError.ubus(2) : answer(name, params),
      );
      await pumpScreen(t, rig);
      await t.enterText(find.widgetWithText(TextField, '85'), '90');
      await t.pump();
      await t.tap(find.text('Save'));
      await settle(t);
      expect(
        find.text("The router didn't take that. Nothing was changed."),
        findsOneWidget,
      );
    });

    testWidgets('fast path asks first and sends nothing on cancel', (t) async {
      final rig = Rig(
        source: modem()..defaults = {'flow_offloading': '1'},
        handler: answer,
      );
      await pumpScreen(t, rig);
      expect(
        find.text(
          'Fast path is on, so most traffic skips smoothing. Turning it off '
          'costs a little speed.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Turn it off'));
      await settle(t);
      expect(find.text('Turn off fast path?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await settle(t);
      expect(rig.ubus.names, isNot(contains('uci.set')));
      await t.tap(find.text('Turn it off'));
      await settle(t);
      await t.tap(find.text('Turn off'));
      await settle(t);
      final set = rig.ubus.log.firstWhere((c) => c.name == 'uci.set').params;
      expect(set['section'], 'cfg01');
    });

    testWidgets('the queue on the wan wins once the network read lands', (
      t,
    ) async {
      final net = Completer<void>();
      final source = SqmSource(
        queues: [
          queue('a', device: 'eth1', download: '11000', upload: '1000'),
          queue(
            'b',
            index: 1,
            device: 'wwan0',
            download: '22000',
            upload: '2000',
          ),
        ],
        interfaces: [wan('wwan0')],
        running: ['wwan0'],
      )..netGate = net.future;
      final rig = Rig(source: source, handler: answer);
      await pumpScreen(t, rig);
      expect(find.text('11'), findsOneWidget);
      net.complete();
      await settle(t);
      expect(find.text('22'), findsOneWidget);
      expect(find.text('11'), findsNothing);
    });

    testWidgets('a pending edit is not replaced when the wan queue lands', (
      t,
    ) async {
      final net = Completer<void>();
      final source = SqmSource(
        queues: [
          queue('a', device: 'eth1', download: '11000', upload: '1000'),
          queue(
            'b',
            index: 1,
            device: 'wwan0',
            download: '22000',
            upload: '2000',
          ),
        ],
        interfaces: [wan('wwan0')],
      )..netGate = net.future;
      final rig = Rig(source: source, handler: answer);
      await pumpScreen(t, rig);
      await t.enterText(find.widgetWithText(TextField, '11'), '15');
      await t.pump();
      net.complete();
      await settle(t);
      expect(find.text('15'), findsOneWidget);
    });
  });
}
