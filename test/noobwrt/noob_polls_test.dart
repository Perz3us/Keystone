// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/noobwrt/cellular/cellular_module.dart';
import 'package:keystone/modules/noobwrt/modem/modem_screen.dart';
import 'package:keystone/modules/noobwrt/noob_polls.dart';

import '../core/t07_support.dart';
import 'noob_fakes.dart';
import '../support/reviewer.dart';

const _file = 'metrics_a.json';
const _modemScreen = 'module:noobwrt_modem';

ProviderContainer _container(FakeSession session, Timers timers) {
  final dir = Directory.systemTemp.createTempSync('noobpolls');
  final c = ProviderContainer(
    overrides: [
      reviewerAs(false),
      activeSessionProvider.overrideWithValue(session),
      activeRouterIdProvider.overrideWithValue('r1'),
      sourceProvider.overrideWithValue(IdleSource()),
      replyCacheProvider.overrideWithValue(ReplyCache(root: () async => dir)),
      pollTimerProvider.overrideWithValue(timers.make),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Future<Json> _metricsHandler(
  String object,
  String method,
  Json params, {
  Object? readError,
}) async {
  if (method == 'exec') return {'stdout': '12', 'code': 0};
  if (readError != null) throw readError;
  return fileReply({'rsrp': '-90', 'mode': 'LTE | B3'});
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await settle();
}

void main() {
  group('a final error from the router', () {
    test('stops calls until retry', () async {
      final timers = Timers();
      Object? failure = CoreError.notFound();
      final session = FakeSession(
        (o, m, p) => _metricsHandler(o, m, p, readError: failure),
      );
      final c = _container(session, timers);
      c.read(visibleProvider.notifier).show(_modemScreen);
      const arg = ('r1', _file);
      c.listen(fiveGMetricsProvider(arg), (_, _) {});
      await _until(() => c.read(fiveGMetricsProvider(arg)).hasError);
      expect(session.count('file', 'read'), 1);
      expect(c.read(fiveGMetricsProvider(arg)).hasError, isTrue);

      timers.fire();
      await settle();
      timers.fire();
      await settle();
      expect(session.count('file', 'read'), 1);

      failure = null;
      await c.read(fiveGMetricsProvider(arg).notifier).retry();
      await settle();
      expect(session.count('file', 'read'), 2);
      final reply = c.read(fiveGMetricsProvider(arg)).requireValue;
      expect(reply.data?['rsrp'], '-90');
      expect(reply.data?.age, 12);
    });

    test('a timeout is not final', () async {
      final timers = Timers();
      Object? failure = CoreError.timeout();
      final session = FakeSession(
        (o, m, p) => _metricsHandler(o, m, p, readError: failure),
      );
      final c = _container(session, timers);
      c.read(visibleProvider.notifier).show(_modemScreen);
      const arg = ('r1', _file);
      c.listen(fiveGMetricsProvider(arg), (_, _) {});
      await _until(() => timers.live != null);
      failure = null;
      timers.fire();
      await settle();
      expect(session.count('file', 'read'), 2);
      expect(c.read(fiveGMetricsProvider(arg)).requireValue.data, isNotNull);
    });

    test('the phone status stops after fxs is missing', () async {
      final timers = Timers();
      final session = FakeSession((o, m, p) async {
        throw CoreError.notFound();
      });
      final c = _container(session, timers);
      c.read(visibleProvider.notifier).show('module:noobwrt_phone');
      c.listen(phoneStatusProvider(('r1', null)), (_, _) {});
      await _until(() => c.read(phoneStatusProvider(('r1', null))).hasError);
      timers.fire();
      await settle();
      timers.fire();
      await settle();
      expect(session.count('fxs', 'status'), 1);
      expect(c.read(phoneStatusProvider(('r1', null))).hasError, isTrue);
    });
  });

  group('polling', () {
    test(
      'stops when the screen is covered and goes on when it is back',
      () async {
        final timers = Timers();
        final session = FakeSession(_metricsHandler);
        final c = _container(session, timers);
        final visible = c.read(visibleProvider.notifier);
        visible.show(_modemScreen);
        c.listen(fiveGMetricsProvider(('r1', _file)), (_, _) {});
        await _until(
          () => session.count('file', 'read') == 1 && timers.live != null,
        );
        expect(session.count('file', 'read'), 1);
        expect(timers.live?.after, const Duration(seconds: 5));

        visible.hide(_modemScreen);
        await settle();
        expect(timers.live, isNull);

        visible.show(_modemScreen);
        await _until(
          () => session.count('file', 'read') == 2 && timers.live != null,
        );
        expect(session.count('file', 'read'), 2);
        expect(timers.live, isNotNull);
      },
    );

    test('stops in the background', () async {
      final timers = Timers();
      final session = FakeSession(_metricsHandler);
      final c = _container(session, timers);
      c.read(visibleProvider.notifier).show(_modemScreen);
      c.listen(fiveGMetricsProvider(('r1', _file)), (_, _) {});
      await _until(() => timers.live != null);
      c.read(foregroundProvider.notifier).set(false);
      await settle();
      expect(timers.live, isNull);
    });
  });

  group('QModem transport', () {
    test('falls back to the script once and stays on it', () async {
      final cell = jsonEncode({
        'modem_info': [
          {'key': 'RSRP', 'value': '-85', 'unit': 'dBm'},
        ],
      });
      final session = FakeSession((object, method, params) async {
        if (object == 'uci') {
          return {
            'values': {
              'm1': {'.name': 'm1', '.type': 'modem-device', '.index': 0},
            },
          };
        }
        if (object == 'qmodem') throw CoreError.notFound();
        return {'stdout': cell, 'code': 0};
      });
      final qmodem = QmodemSession(SessionUbus(session));
      final first = await qmodem.read();
      expect(first.info.single.key, 'RSRP');
      final viaUbus = session.count('qmodem', 'cell_info');
      expect(viaUbus, 1);
      await qmodem.read();
      expect(session.count('qmodem', 'cell_info'), viaUbus);
      expect(session.count('qmodem', 'get_current_band'), 0);
      expect(session.count('file', 'exec'), greaterThan(2));
    });
  });

  group('the modem screen', () {
    testWidgets('shows a stale cached reading, then the live one', (t) async {
      final cache = ReplyCache(
        root: () async => Directory.systemTemp.createTempSync('noobcache'),
      );
      await t.runAsync(
        () => cache.put(
          'r1',
          ReplyCache.key('noob.5gmodem', {'file': _file}),
          CachedReply(
            raw: {
              'raw': {
                'ipaddr': '10.0.0.2',
                'operator_name': 'Net',
                'rsrp': '-95',
              },
              'age': 5,
            },
            rev: null,
            at: DateTime.now().subtract(const Duration(minutes: 10)),
            origin: Origin.rpcd,
          ),
        ),
      );
      final live = Completer<void>();
      final session = FakeSession((object, method, params) async {
        if (object == 'file' && method == 'list') {
          return {
            'entries': [
              {'name': _file},
            ],
          };
        }
        if (object == 'file' && method == 'read') {
          await live.future;
          return fileReply({
            'ipaddr': '10.0.0.2',
            'operator_name': 'Net',
            'rsrp': '-95',
            'mode': 'LTE | B3',
          });
        }
        return {'stdout': '', 'code': 0};
      });
      await t.pumpWidget(
        noobScope(
          session: session,
          cache: cache,
          child: MaterialApp(theme: keystoneDark(), home: const ModemScreen()),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('No reading for 10 min'), findsOneWidget);
      expect(find.text("The modem isn't answering"), findsOneWidget);

      live.complete();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump();
      expect(find.textContaining('No reading for'), findsNothing);
      expect(find.text('Net · LTE'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });
}
