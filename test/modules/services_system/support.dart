// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';

import '../diagnostics/fakes.dart' show FakeSource, reply, AppStub;
import '../system_backup_upgrade/support.dart' show FakeUbus, Handler;
import '../../support/reviewer.dart';

class ServicesSource extends FakeSource {
  ServicesSource({
    this.data,
    this.devices_ = const [],
    this.error,
    super.interfaces,
    super.diag,
  });

  Map<String, Object?>? data;
  List<Map<String, Object?>> devices_;
  Object? error;

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    calls.add('module $id');
    if (id != 'services') throw CoreError.notFound();
    await gate?.future;
    final e = error;
    if (e != null) throw e;
    return reply(ModuleData.fromJson({'id': 'services', ...?data}));
  }

  @override
  Future<Reply<DevicesData>> devices({
    bool offline = false,
    String? rev,
  }) async {
    calls.add('devices');
    return reply(DevicesData.fromJson({'devices': devices_}));
  }
}

typedef Rig = ({
  ProviderContainer c,
  FakeUbus ubus,
  AppStub app,
  ServicesSource source,
  ReplyCache cache,
});

Rig rig({
  ServicesSource? source,
  bool reviewer = false,
  Handler? handler,
  String routerId = 'r1',
}) {
  final ubus = FakeUbus(
    handler ??
        (name, params) => name.startsWith('uci.') || name.startsWith('rc.')
            ? <String, Object?>{}
            : null,
  );
  final dir = Directory.systemTemp.createTempSync('services');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final app = AppStub(reviewer: reviewer);
  final src = source ?? ServicesSource();
  final cache = ReplyCache(root: () async => dir);
  final c = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
      reviewerAs(reviewer),
      replyCacheProvider.overrideWithValue(cache),
      sourceProvider.overrideWithValue(src),
      activeSessionProvider.overrideWithValue(null),
      activeRouterIdProvider.overrideWithValue(routerId),
      writeQueueProvider.overrideWithValue(WriteQueue()),
    ],
  );
  addTearDown(c.dispose);
  return (c: c, ubus: ubus, app: app, source: src, cache: cache);
}

Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await pumpEventQueue();
  }
}

Map<String, Object?> sec(String type, [Map<String, Object?> o = const {}]) => {
  '.type': type,
  ...o,
};
