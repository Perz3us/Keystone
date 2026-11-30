// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/rpcd/ubus.dart' show Json;
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/sqm/sqm_provider.dart';

import '../../core/t07_support.dart';
import '../system_backup_upgrade/harness.dart' show FakeSession;
import '../system_backup_upgrade/support.dart';
import '../../support/reviewer.dart';

export '../system_backup_upgrade/support.dart';
export 'package:keystone/core/source/rpcd/ubus.dart' show Json;

Map<String, Object?> queue(
  String name, {
  int index = 0,
  String enabled = '0',
  String? device,
  String download = '85000',
  String upload = '10000',
  String qdisc = 'cake',
  String script = 'piece_of_cake.qos',
  String linklayer = 'none',
  String overhead = '0',
}) => {
  '.type': 'queue',
  '.name': name,
  '.index': index,
  'enabled': enabled,
  'interface': device ?? name,
  'download': download,
  'upload': upload,
  'qdisc': qdisc,
  'script': script,
  'linklayer': linklayer,
  'overhead': overhead,
};

Map<String, Object?> wan(
  String device, {
  String proto = 'dhcp',
  bool up = true,
  String gateway = '10.0.0.1',
  bool isWan = true,
}) => {
  'name': device,
  'proto': proto,
  'up': up,
  'device': device,
  'gateway': gateway,
  'wan': isWan,
};

Reply<T> _reply<T>(T data) => Reply<T>(
  data: data,
  same: false,
  rev: null,
  up: null,
  errors: const {},
  origin: Origin.rpcd,
  at: DateTime(2026),
);

class SqmSource extends Fake implements RouterSource {
  SqmSource({
    this.queues = const [],
    this.running,
    this.interfaces,
    this.defaults,
    this.pkg = 'opkg',
    this.moduleError,
  });

  List<Map<String, Object?>> queues;
  List<String>? running;
  List<Map<String, Object?>>? interfaces;
  Map<String, Object?>? defaults;
  String pkg;
  Object? moduleError;
  Future<void>? gate;
  Future<void>? netGate;
  int sqmReads = 0;

  int infoReads = 0;

  @override
  Future<Reply<Info>> info() async {
    infoReads++;
    return _reply(Info.fromJson({'api': 1, 'pkg': pkg}));
  }

  @override
  Future<Reply<NetworkData>> network({String? rev}) async {
    await netGate;
    final list = interfaces;
    if (list == null) throw CoreError.timeout();
    return _reply(NetworkData.fromJson({'interfaces': list}));
  }

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    await gate;
    if (id == 'firewall') {
      return _reply(
        ModuleData.fromJson({
          'id': 'firewall',
          'configs': {
            'firewall': {
              if (defaults != null)
                'cfg01': {'.type': 'defaults', '.name': 'cfg01', ...defaults!},
            },
          },
        }),
      );
    }
    sqmReads++;
    final error = moduleError;
    if (error != null) throw error;
    return _reply(
      ModuleData.fromJson({
        'id': 'sqm',
        'configs': {
          'sqm': {for (final q in queues) q['.name']! as String: q},
        },
        'status': {'running': ?running},
      }),
    );
  }
}

class MemoryCache extends ReplyCache {
  MemoryCache() : super(root: () async => throw UnimplementedError());

  final Map<String, CachedReply> held = {};

  @override
  Future<CachedReply?> read(String routerId, String key) async =>
      held['$routerId/$key'];

  @override
  Future<void> put(
    String routerId,
    String key,
    CachedReply reply, {
    int? generation,
  }) async => held['$routerId/$key'] = reply;

  @override
  void touch(
    String routerId,
    String key,
    DateTime at, {
    String? rev,
    int? generation,
  }) {}
}

class CountingQueue extends WriteQueue {
  int jobs = 0;

  @override
  Future<T> run<T>(Future<T> Function() task) {
    jobs++;
    return super.run(task);
  }
}

String tcCake({int backlog = 0, int dropped = 0}) =>
    'qdisc cake 8001: root refcnt 2 bandwidth 85Mbit diffserv3\n'
    ' Sent 1000 bytes 10 pkt (dropped $dropped, overlimits 0 requeues 0)\n'
    ' backlog 0b ${backlog}p requeues 0\n'
    'qdisc ingress ffff: parent ffff:fff1 ----------------\n'
    ' Sent 5 bytes 1 pkt (dropped 99, overlimits 0 requeues 0)\n'
    ' backlog 0b 77p requeues 0\n';

class Rig {
  Rig({
    SqmSource? source,
    this.reviewer = false,
    Handler? handler,
    this.session = true,
    ReplyCache? cache,
  }) : source = source ?? SqmSource(),
       cache = cache ?? NoCache(),
       ubus = FakeUbus(handler);

  final SqmSource source;
  final bool reviewer;
  final bool session;
  final ReplyCache cache;
  final FakeUbus ubus;
  final Timers timers = Timers();
  final CountingQueue writes = CountingQueue();
  late final ProviderContainer container = ProviderContainer(
    overrides: [
      reviewerAs(reviewer),
      reviewerAs(reviewer),
      sourceProvider.overrideWithValue(
        reviewer ? DemoSource(load: (p) => File(p).readAsString()) : source,
      ),
      activeSessionProvider.overrideWithValue(
        session && !reviewer ? FakeSession(ubus) : null,
      ),
      activeRouterIdProvider.overrideWithValue('r1'),
      replyCacheProvider.overrideWithValue(cache),
      writeQueueProvider.overrideWithValue(writes),
      pollTimerProvider.overrideWithValue(timers.make),
    ],
  );

  ProviderListenable<SqmState> get watch => sqmProvider('r1');

  SqmNotifier get model => container.read(sqmProvider('r1').notifier);

  SqmState get state => container.read(sqmProvider('r1'));

  ProviderSubscription<SqmState>? shown;

  Future<SqmState> open() async {
    shown = container.listen(sqmProvider('r1'), (_, _) {});
    await pumpEventQueue();
    ubus.log.clear();
    return state;
  }

  Future<void> settle() => pumpEventQueue();
}

class NoCache extends ReplyCache {
  NoCache() : super(root: () async => throw UnimplementedError());

  @override
  Future<CachedReply?> read(String routerId, String key) async => null;

  @override
  Future<void> put(
    String routerId,
    String key,
    CachedReply reply, {
    int? generation,
  }) async {}

  @override
  void touch(
    String routerId,
    String key,
    DateTime at, {
    String? rev,
    int? generation,
  }) {}
}

Object? present(String name, Json params) => switch (name) {
  'file.stat' => <String, Object?>{'type': 'file'},
  'uci.apply' || 'uci.set' || 'uci.add' || 'uci.revert' => <String, Object?>{},
  'rc.init' => <String, Object?>{},
  _ => null,
};
