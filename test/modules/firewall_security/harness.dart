import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/utils/self_device_guard.dart';

import '../../core/t07_support.dart';
import 'support.dart';
import '../../support/reviewer.dart';

class FakeUbus implements Ubus {
  FakeUbus({Map<String, Map<String, Map<String, Object?>>>? configs})
    : configs = configs ?? defaultConfigs();

  final Map<String, Map<String, Map<String, Object?>>> configs;
  final List<(String, Json)> log = [];
  final Map<String, Object> failures = {};
  bool hasConfirm = true;

  static Map<String, Map<String, Map<String, Object?>>> defaultConfigs() => {
    'firewall': {
      'z': {'.type': 'zone', '.name': 'z', '.index': 0, 'name': 'lan'},
      'r1': {'.type': 'rule', '.name': 'r1', '.index': 1},
      'x': {'.type': 'redirect', '.name': 'x', '.index': 2},
      'r2': {'.type': 'rule', '.name': 'r2', '.index': 3},
      'r3': {'.type': 'rule', '.name': 'r3', '.index': 4},
    },
  };

  List<Json> sent(String name, [String? config]) => [
    for (final (n, p) in log)
      if (n == name && (config == null || p['config'] == config)) p,
  ];

  List<String> get names => [for (final (n, _) in log) n];

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    final name = '$object.$method';
    log.add((name, params));
    final failure = failures[name];
    if (failure != null) throw failure;
    if (name == 'uci.get') {
      final config = configs[params['config']];
      if (config == null) throw CoreError.notFound();
      return {'values': config};
    }
    if (name == 'uci.add') return {'section': 'new'};
    return <String, Object?>{};
  }

  @override
  Future<Json> list(String object) async => {
    'uci': {'apply': {}, if (hasConfirm) 'confirm': {}},
  };
}

final TlsGuard _guard = TlsGuard(PinStore(MemoryKeyValueStore()));

class FakeSession extends Session {
  FakeSession(this.ubus)
    : super(
        target: const RouterTarget(
          id: 'r1',
          host: '127.0.0.1',
          username: 'root',
          password: 'x',
          https: false,
        ),
        login: Login(guard: _guard),
        guard: _guard,
      );

  final FakeUbus ubus;

  @override
  Future<Map<String, Object?>> call(
    String object,
    String method,
    Map<String, Object?> params, {
    Duration? timeout,
  }) => ubus.call(object, method, params, timeout: timeout);

  @override
  Future<Map<String, Object?>> list(String object) => ubus.list(object);

  @override
  Future<void> signIn() async {}

  @override
  void pinSession() {}

  @override
  void unpinSession() {}
}

class AppStub {
  Access access = Access.unknown;
}

class FwSource extends FakeSource {
  FwSource(this.sections);

  Map<String, Map<String, Object?>> sections;
  Object? moduleFailure;
  int moduleCalls = 0;
  String backend = 'fw4';
  List<Map<String, Object?>> devicesList = [
    {'mac': 'aa:bb:cc:00:00:01', 'name': 'Laptop', 'ipv4': '192.168.1.20'},
    {'mac': 'aa:bb:cc:00:00:02', 'hostname': 'tv', 'ipv4': '192.168.1.21'},
    {
      'mac': 'aa:bb:cc:00:00:03',
      'ipv6': ['fd00::3'],
    },
  ];

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    moduleCalls++;
    final failure = moduleFailure;
    if (failure != null) throw failure;
    return Reply<ModuleData>(
      data: moduleOf(sections, backend: backend),
      same: false,
      rev: 'm$moduleCalls',
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: DateTime.now(),
    );
  }

  @override
  Future<Reply<DevicesData>> devices({
    bool offline = false,
    String? rev,
  }) async => Reply<DevicesData>(
    data: DevicesData.fromJson({'devices': devicesList}),
    same: false,
    rev: 'd',
    up: 1,
    errors: const {},
    origin: Origin.agent,
    at: DateTime.now(),
  );
}

Future<void> settleReal(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(i < 6 ? const Duration(milliseconds: 700) : Duration.zero);
  }
}

class Harness {
  final app = AppStub();
  final ubus = FakeUbus();
  final timers = Timers();
  late FwSource source;
  late Directory dir;
  late ProviderContainer container;

  void setUp([Map<String, Map<String, Object?>>? sections]) {
    source = FwSource(sections ?? sample());
    dir = Directory.systemTemp.createTempSync('fwtest');
    fakePhoneAddresses({});
  }

  void tearDown() {
    fakePhoneAddresses(null);
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  Future<void> pump(WidgetTester t, Widget home) async {
    t.view.physicalSize = const Size(390, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          reviewerAs(false),
          sourceProvider.overrideWithValue(source),
          activeRouterIdProvider.overrideWithValue('r1'),
          replyCacheProvider.overrideWithValue(
            ReplyCache(root: () async => dir),
          ),
          pollTimerProvider.overrideWithValue(timers.make),
          accessProvider.overrideWith((ref) => app.access),
          activeSessionProvider.overrideWithValue(FakeSession(ubus)),
        ],
        child: MaterialApp(
          navigatorObservers: [coreRouteObserver],
          theme: keystoneLight(),
          home: home,
        ),
      ),
    );
    container = ProviderScope.containerOf(
      t.element(find.byType(Scaffold).first),
    );
    await settleReal(t);
  }
}
