// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/package_manager/package_provider.dart';
import 'package:keystone/modules/package_manager/package_writer.dart';

import '../services_system/support.dart';
import '../system_backup_upgrade/support.dart' show execOk;
import '../vpn_connectivity/support.dart';

Map<String, Object?> _data() => {
  'status': {
    'engine': 'opkg',
    'free_bytes': 4096,
    'installed': [
      {'name': 'htop', 'version': '3.2'},
    ],
  },
};

Object? _lists(String name, Json p, {Completer<void>? hold}) {
  if (name == 'file.stat') return CoreError.notFound();
  if (name != 'file.exec') return null;
  final args = (p['params'] as List).cast<String>();
  if (args.first == 'list') {
    return execOk('htop - 3.3 - Viewer\njq - 1.7 - JSON tool\n');
  }
  if (hold != null) return hold.future.then((_) => execOk());
  return execOk();
}

PackagesNotifier _n(Rig r) {
  final n = r.c.read(packagesProvider('r1').notifier);
  n.writerFor = () =>
      PackageWriter(null, WriteQueue(), r.app.reviewer, ubus: r.ubus);
  n.busFor = () => r.ubus;
  return n;
}

Rig _rig({ModSource? source, bool reviewer = false, Completer<void>? hold}) =>
    rig(
      source: source ?? ModSource('packages', data: _data()),
      reviewer: reviewer,
      handler: (name, p) => _lists(name, p, hold: hold),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nothing is changed until the router has answered', () async {
    final gate = Completer<void>();
    final r = _rig(source: ModSource('packages', data: _data())..gate = gate);
    r.c.listen(packagesProvider('r1'), (_, _) {});
    final n = _n(r);
    expect(r.c.read(packagesProvider('r1')).loading, isTrue);
    final res = await n.act(PkgAction.remove, 'htop');
    expect(res.skipped, isTrue);
    expect(r.ubus.execs, isEmpty);
    gate.complete();
    await settle();
  });

  test('a bad name is refused with plain words', () async {
    final r = _rig();
    r.c.listen(packagesProvider('r1'), (_, _) {});
    final n = _n(r);
    await settle();
    final res = await n.act(PkgAction.remove, 'a;reboot');
    expect(res.output, notPackage);
    expect(r.ubus.execs.where((c) => c.args.first != 'list'), isEmpty);
  });

  test('the full list loads after the module and is cached', () async {
    final r = _rig();
    r.c.listen(packagesProvider('r1'), (_, _) {});
    _n(r);
    for (var i = 0; i < 200; i++) {
      final st = r.c.read(packagesProvider('r1'));
      if (st.ready && st.lists.available.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final st = r.c.read(packagesProvider('r1'));
    expect(st.ready, isTrue);
    expect(st.lists.free, 4096);
    expect(st.lists.updates.single.newVersion, '3.3');
    expect(st.lists.available.map((p) => (p.name, p.installed)), [
      ('htop', true),
      ('jq', false),
    ]);
    final cached = await r.cache.read('r1', listsKey);
    expect(cached?.raw?['available'], hasLength(2));
  });

  test('a cached list shows before the router answers', () async {
    final hold = Completer<void>();
    final r = rig(
      source: ModSource('packages', data: _data()),
      handler: (name, p) {
        if (name == 'file.stat') return CoreError.notFound();
        if (name == 'file.exec') return hold.future.then((_) => execOk());
        return null;
      },
    );
    final raw = {
      'installed': null,
      'available': [
        {'name': 'curl', 'version': '8'},
      ],
    };
    await r.cache.put(
      'r1',
      listsKey,
      CachedReply(
        text: jsonEncode(raw),
        raw: raw,
        rev: null,
        at: DateTime.now(),
        origin: Origin.rpcd,
      ),
    );
    r.c.listen(packagesProvider('r1'), (_, _) {});
    _n(r);
    await settle();
    final st = r.c.read(packagesProvider('r1'));
    expect(st.reading, isTrue);
    expect(st.lists.available.single.name, 'curl');
    hold.complete();
    await settle();
  });

  test('leaving the screen mid-remove still finishes and reports', () async {
    final hold = Completer<void>();
    final r = _rig(hold: hold);
    final sub = r.c.listen(packagesProvider('r1'), (_, _) {});
    final n = _n(r);
    await settle();
    final done = n.act(PkgAction.remove, 'htop');
    await settle();
    expect(r.c.read(packagesProvider('r1')).busy, {'htop'});
    sub.close();
    await settle();
    hold.complete();
    expect((await done).good, isTrue);
    expect([
      for (final c in r.ubus.execs) c.args.join(' '),
    ], containsAllInOrder(['list', 'remove htop', 'list']));
  });

  test('a busy package cannot be acted on twice', () async {
    final hold = Completer<void>();
    final r = _rig(hold: hold);
    r.c.listen(packagesProvider('r1'), (_, _) {});
    final n = _n(r);
    await settle();
    final first = n.act(PkgAction.remove, 'htop');
    await settle();
    expect((await n.act(PkgAction.remove, 'htop')).skipped, isTrue);
    hold.complete();
    expect((await first).good, isTrue);
  });

  test('reviewer mode shows the change with no router calls', () async {
    final r = _rig(reviewer: true);
    r.c.listen(packagesProvider('r1'), (_, _) {});
    final n = _n(r);
    await settle();
    expect((await n.act(PkgAction.install, 'curl')).good, isTrue);
    await settle();
    expect(r.ubus.log, isEmpty);
    expect(
      r.c.read(packagesProvider('r1')).lists.installed.map((p) => p.name),
      contains('curl'),
    );
  });
}
