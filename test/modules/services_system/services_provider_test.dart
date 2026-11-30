// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/services_system/services_models.dart';
import 'package:keystone/modules/services_system/services_provider.dart';
import 'package:keystone/modules/services_system/services_writer.dart';

import 'support.dart';

Map<String, Object?> _data({String cron = '0 4 * * * a\n'}) => {
  'configs': {
    'ddns': {
      'global': sec('ddns', {'is_enabled': '1'}),
      'myddns_ipv4': sec('service', {'domain': 'home.example.com'}),
    },
  },
  'status': {
    'services': [
      {'name': 'sqm', 'enabled': false, 'running': false},
      {'name': 'ddns', 'enabled': true, 'running': true},
    ],
    'cron': cron,
  },
};

ServicesNotifier _n(Rig r, {String id = 'r1'}) {
  final n = r.c.read(servicesProvider(id).notifier);
  n.writerFor = () =>
      ServicesWriter(null, WriteQueue(), r.app.reviewer, ubus: r.ubus);
  n.settle = Duration.zero;
  return n;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('spinner before the first reply, then the live data', () async {
    final gate = Completer<void>();
    final src = ServicesSource(data: _data())..gate = gate;
    final r = rig(source: src);
    final sub = r.c.listen(servicesProvider('r1'), (_, _) {});
    expect(sub.read().loading, isTrue);
    gate.complete();
    await settle();
    final st = r.c.read(servicesProvider('r1'));
    expect(st.loading, isFalse);
    expect(st.services, hasLength(2));
    expect(st.tasks.single.command, 'a');
    expect(st.ddns.on, isTrue);
  });

  test('a failed read with nothing cached gives the note text', () async {
    final r = rig(source: ServicesSource(error: CoreError.timeout()));
    r.c.listen(servicesProvider('r1'), (_, _) {});
    await settle();
    final st = r.c.read(servicesProvider('r1'));
    expect(st.loading, isFalse);
    expect(st.error, isNotNull);
  });

  test('a cached reply shows before the router answers', () async {
    final gate = Completer<void>();
    final r = rig(source: ServicesSource(data: _data())..gate = gate);
    await r.cache.put(
      'r1',
      ReplyCache.key('module', {'id': 'services'}),
      CachedReply(
        text: '{"id":"services","status":{"cron":"0 5 * * * cached\\n"}}',
        rev: 'x',
        at: DateTime.now(),
        origin: Origin.agent,
      ),
    );
    r.c.listen(servicesProvider('r1'), (_, _) {});
    await settle();
    final cached = r.c.read(servicesProvider('r1'));
    expect(cached.loading, isFalse);
    expect(cached.error, isNull);
    expect(cached.tasks.single.command, 'cached');
    gate.complete();
    await settle();
    expect(r.c.read(servicesProvider('r1')).tasks.single.command, 'a');
  });

  test('an action refreshes after it and clears its pending mark', () async {
    final src = ServicesSource(data: _data());
    final r = rig(source: src);
    r.c.listen(servicesProvider('r1'), (_, _) {});
    await settle();
    final n = _n(r);
    final svc = r.c.read(servicesProvider('r1')).services.first;
    final reads = src.calls.where((c) => c == 'module services').length;
    final going = n.act(svc, 'start');
    expect(r.c.read(servicesProvider('r1')).pending, {'sqm'});
    expect(await going, isTrue);
    await settle();
    expect(r.c.read(servicesProvider('r1')).pending, isEmpty);
    expect(src.calls.where((c) => c == 'module services').length, reads + 1);
    expect(r.ubus.names, ['rc.init']);
  });

  test('ddns failures say the router did not take it', () async {
    final r = rig(
      source: ServicesSource(data: _data()),
      handler: (_, _) => CoreError.denied(),
    );
    r.c.listen(servicesProvider('r1'), (_, _) {});
    await settle();
    final n = _n(r);
    expect(await n.switchDdns(false), notTaken);
    expect(r.c.read(servicesProvider('r1')).ddnsBusy, isFalse);
  });

  test(
    'reviewer mode changes the screen in memory and sends nothing',
    () async {
      final r = rig(source: ServicesSource(data: _data()), reviewer: true);
      r.c.listen(servicesProvider('r1'), (_, _) {});
      await settle();
      final n = _n(r);
      final svc = r.c.read(servicesProvider('r1')).services.first;
      expect(await n.act(svc, 'start'), isTrue);
      expect(await n.saveCron([CronLine.parse('*/5 * * * * z')]), isTrue);
      expect(await n.switchDdns(false), isNull);
      expect(
        await n.saveName(
          const DdnsName(name: 'myddns_ipv4_2', domain: 'b.example.com'),
          keepPassword: false,
        ),
        isTrue,
      );
      final st = r.c.read(servicesProvider('r1'));
      expect(st.services.first.running, isTrue);
      expect(st.tasks.single.command, 'z');
      expect(st.ddns.on, isFalse);
      expect(st.ddns.names, hasLength(2));
      final t = await n.test(const DdnsName(name: 'x', lookupHost: 'a.b'));
      expect(t.good, isTrue);
      expect(r.ubus.log, isEmpty);
    },
  );

  test('each router id keeps its own state', () async {
    final r = rig(source: ServicesSource(data: _data()), reviewer: true);
    r.c.listen(servicesProvider('r1'), (_, _) {});
    r.c.listen(servicesProvider('r2'), (_, _) {});
    await settle();
    await _n(r).saveCron(const []);
    expect(r.c.read(servicesProvider('r1')).tasks, isEmpty);
    expect(r.c.read(servicesProvider('r2')).tasks, hasLength(1));
  });

  test(
    'names that are on read their sync files; off ones are not read',
    () async {
      final r = rig(
        source: ServicesSource(
          data: {
            'configs': {
              'ddns': {
                'a': sec('service', {'enabled': '1'}),
                'b': sec('service', {'enabled': '0'}),
              },
            },
          },
        ),
        handler: (name, params) => switch (params['path']) {
          '/var/run/ddns/a.ip' => {'data': '192.0.2.9\n'},
          '/var/run/ddns/a.update' => {'data': '1000'},
          _ => CoreError.notFound(),
        },
      );
      r.c.read(servicesProvider('r1').notifier).busFor = () => r.ubus;
      r.c.listen(servicesProvider('r1'), (_, _) {});
      await settle();
      final st = r.c.read(servicesProvider('r1'));
      expect(st.synced['a'], (ip: '192.0.2.9', at: 1000));
      expect(r.ubus.log.map((c) => c.params['path']), [
        '/var/run/ddns/a.ip',
        '/var/run/ddns/a.update',
      ]);
      final a = st.ddns.names.first;
      expect(
        nameLine(a, st.synced['a'], 1000 + 600),
        'cloudflare.com-v4 · Synced (192.0.2.9) · updated 10 min ago',
      );
      expect(nameLine(a, null, 0), 'cloudflare.com-v4 · On');
      expect(nameLine(st.ddns.names.last, null, 0), 'cloudflare.com-v4 · Off');
      expect(agoWords(30), 'just now');
      expect(agoWords(7200), '2 h ago');
      expect(agoWords(172800), '2 d ago');
    },
  );
}
