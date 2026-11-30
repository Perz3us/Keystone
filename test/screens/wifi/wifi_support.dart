import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/utils/self_device_guard.dart';

import '../../core/t07_support.dart';
import '../../support/reviewer.dart';
import 'package:keystone/core/access.dart';

class AppStub {
  bool reviewer = false;
  bool admin = true;
  final List<(String, bool)> paused = [];

  Access get access => admin
      ? Access.unknown
      : const Access(
          ubus: {
            'uci': ['get'],
          },
          read: true,
        );
}

const testRouter = RouterTarget(
  id: 'r1',
  host: '192.168.1.1',
  username: 'tester',
  password: '',
  https: false,
);

class PauseStub extends DeviceControlsNotifier {
  PauseStub(this.app);

  final AppStub app;

  @override
  DeviceControls build(String? routerId) => const DeviceControls();

  @override
  Future<bool> pause(String mac, {required bool pause}) async {
    app.paused.add((mac, pause));
    return true;
  }
}

class WifiSource implements RouterSource {
  Map<String, Object?> wifiData = fixtureData('wifi');
  Map<String, Object?> devicesData = fixtureData('devices');
  Object? failWith;
  Completer<void>? gate;
  int wifiCalls = 0;
  int devicesCalls = 0;
  final List<String> keyAsks = [];
  String? key = 'testkey12345678';
  DateTime at = DateTime.now();

  @override
  Future<Reply<WifiData>> wifi({String? rev}) async {
    wifiCalls++;
    final wait = gate;
    if (wait != null) await wait.future;
    final failure = failWith;
    if (failure != null) throw failure;
    return Reply<WifiData>(
      data: WifiData.fromJson(wifiData),
      same: false,
      rev: 'w$wifiCalls',
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: at,
    );
  }

  @override
  Future<Reply<DevicesData>> devices({
    bool offline = false,
    String? rev,
  }) async {
    devicesCalls++;
    return Reply<DevicesData>(
      data: DevicesData.fromJson(devicesData),
      same: false,
      rev: 'd$devicesCalls',
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: DateTime.now(),
    );
  }

  @override
  Future<Reply<WifiKey>> wifiKey(String id) async {
    keyAsks.add(id);
    final k = key;
    if (k == null) throw CoreError.notFound();
    return Reply<WifiKey>(
      data: WifiKey.fromJson({'ssid': 'x', 'encryption': 'psk2', 'key': k}),
      same: false,
      rev: null,
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: DateTime.now(),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class WifiUbus implements Ubus {
  WifiUbus({Map<String, Map<String, Map<String, Object?>>>? configs})
    : configs = configs ?? defaultConfigs();

  final Map<String, Map<String, Map<String, Object?>>> configs;
  final List<(String, Json)> log = [];
  final Map<String, Object> failures = {};
  final Map<String, Json> iwinfo = {};
  bool hasConfirm = true;
  int added = 0;

  static Map<String, Map<String, Map<String, Object?>>> defaultConfigs() => {
    'wireless': {
      'radio0': {
        '.type': 'wifi-device',
        '.name': 'radio0',
        '.index': 0,
        'channel': '36',
        'htmode': 'HE80',
        'country': 'US',
      },
      'default': {
        '.type': 'wifi-iface',
        '.name': 'default',
        '.index': 3,
        'device': 'radio0',
        'mode': 'ap',
        'ssid': 'TestHome',
        'encryption': 'psk2',
        'key': 'testkey12345678',
        'network': ['lan'],
      },
      'cfg01': {
        '.type': 'wifi-iface',
        '.name': 'cfg01',
        '.index': 1,
        '.anonymous': true,
        'device': 'radio0',
        'mode': 'ap',
        'ssid': 'TestHome',
        'encryption': 'psk2',
        'key': 'testkey12345678',
        'network': ['lan'],
      },
      'cfg02': {
        '.type': 'wifi-iface',
        '.name': 'cfg02',
        '.index': 2,
        '.anonymous': true,
        'device': 'radio0',
        'mode': 'ap',
        'ssid': 'Other',
        'encryption': 'none',
        'network': ['guest'],
      },
    },
    'network': {
      'loopback': {'.type': 'interface', '.name': 'loopback', '.index': 0},
      'lan': {
        '.type': 'interface',
        '.name': 'lan',
        '.index': 1,
        'ipaddr': '192.168.1.1',
        'netmask': '255.255.255.0',
      },
      'wan': {'.type': 'interface', '.name': 'wan', '.index': 2},
    },
    'dhcp': {
      'lan': {
        '.type': 'dhcp',
        '.name': 'lan',
        '.index': 0,
        'interface': 'lan',
        'start': '100',
        'limit': '150',
        'leasetime': '12h',
      },
    },
    'firewall': {
      'z0': {
        '.type': 'zone',
        '.name': 'z0',
        '.index': 0,
        'name': 'lan',
        'network': ['lan'],
      },
      'z1': {
        '.type': 'zone',
        '.name': 'z1',
        '.index': 1,
        'name': 'wan',
        'network': ['wan'],
      },
    },
  };

  List<Json> sent(String method, [String? config]) => [
    for (final (name, params) in log)
      if (name == method && (config == null || params['config'] == config))
        params,
  ];

  bool called(String method) => log.any((e) => e.$1 == method);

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
    if (name == 'uci.add') return {'section': 'new${added++}'};
    if (object == 'iwinfo') {
      final reply = iwinfo[method];
      if (reply == null) throw CoreError.methodMissing();
      return reply;
    }
    return <String, Object?>{};
  }

  @override
  Future<Json> list(String object) async => {
    'uci': {'apply': {}, if (hasConfirm) 'confirm': {}},
  };
}

Future<void> settleReal(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(i < 6 ? const Duration(milliseconds: 700) : Duration.zero);
  }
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

  final WifiUbus ubus;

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

  int pins = 0;
  int unpins = 0;

  @override
  void pinSession() => pins++;

  @override
  void unpinSession() => unpins++;
}

class Harness {
  Harness() {
    app = AppStub();
    source = WifiSource();
    ubus = WifiUbus();
    timers = Timers();
  }

  late AppStub app;
  late WifiSource source;
  late WifiUbus ubus;
  late Timers timers;
  late Directory dir;
  late ReplyCache cache;
  late ProviderContainer container;

  void setUp() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('wifitest');
    cache = ReplyCache(root: () async => dir);
    fakePhoneAddresses({});
  }

  void tearDown() {
    fakePhoneAddresses(null);
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  Future<void> pump(
    WidgetTester t,
    Widget home, {
    int tab = 3,
    List<Override> extra = const [],
  }) async {
    t.view.physicalSize = const Size(390, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          reviewerAs(app.reviewer),
          sourceProvider.overrideWithValue(source),
          activeRouterIdProvider.overrideWithValue('r1'),
          replyCacheProvider.overrideWithValue(cache),
          pollTimerProvider.overrideWithValue(timers.make),
          accessProvider.overrideWith((ref) => app.access),
          shownRouterProvider.overrideWithValue(testRouter),
          deviceControlsProvider.overrideWith(() => PauseStub(app)),
          activeSessionProvider.overrideWithValue(FakeSession(ubus)),
          ...extra,
        ],
        child: MaterialApp(
          navigatorObservers: [coreRouteObserver],
          theme: keystoneLight(),
          home: Scaffold(body: home),
        ),
      ),
    );
    container = ProviderScope.containerOf(
      t.element(find.byType(Scaffold).first),
    );
    container.read(activeTabProvider.notifier).set(tab);
    await settleReal(t);
  }
}
