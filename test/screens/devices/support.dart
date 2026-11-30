import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reboot.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/devices/rate_cap.dart';
import 'package:keystone/screens/devices/device_access.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/utils/client_naming_helper.dart';

import '../../core/t07_support.dart';
import '../../support/reviewer.dart';

Map<String, Object?> dev(
  String mac, {
  String? name,
  String? ip,
  bool online = true,
  String conn = 'wifi',
  double? signal,
  double? down,
  double? up,
  int? rx,
  int? tx,
  bool paused = false,
  bool banned = false,
  bool fixed = false,
  String? fixedName,
  int? expires,
}) => {
  'mac': mac,
  'ipv4': ip ?? '192.168.1.${mac.hashCode.abs() % 200 + 10}',
  'name': name,
  'hostname': name,
  'online': online,
  'conn': conn,
  'signal': signal,
  'ssid': conn == 'wifi' ? 'Home' : null,
  'iface': conn == 'wifi' ? 'phy0-ap0' : null,
  'bytes': rx == null && tx == null ? null : {'rx': rx ?? 0, 'tx': tx ?? 0},
  'rates': down == null && up == null
      ? null
      : {'down': down ?? 0, 'up': up ?? 0},
  'lease': {'static': fixed, 'static_name': fixedName, 'expires': ?expires},
  'paused': paused,
  'banned': banned,
};

DevicesData devicesOf(List<Map<String, Object?>> list) =>
    DevicesData.fromJson({'devices': list});

class StubApp {
  bool rebooting = false;
  bool reviewer = false;
  Set<String> paused = {};
  Set<String> banned = {};
  List<RateCap> limits = const [];
  StubControls? controls;
  StubReboot? reboot;

  final List<String> pauseCalls = [];
  bool pauseResult = true;
  Completer<bool>? pauseGate;

  void changed() => reboot?.sync();
}

class StubReboot extends RebootNotifier {
  StubReboot(this.app) {
    app.reboot = this;
  }

  final StubApp app;

  @override
  bool build() => app.rebooting;

  void sync() => state = app.rebooting;
}

class StubControls extends DeviceControlsNotifier {
  StubControls(this.app) {
    app.controls = this;
  }

  final StubApp app;

  void putBanned(Set<String> macs) =>
      state = state.copyWith(banned: {for (final m in macs) canonicalMac(m)});

  @override
  DeviceControls build(String? routerId) => DeviceControls(
    paused: {for (final m in app.paused) canonicalMac(m)},
    banned: {for (final m in app.banned) canonicalMac(m)},
    limits: {for (final l in app.limits) canonicalMac(l.mac): l},
  );

  @override
  Future<bool> pause(String mac, {required bool pause}) =>
      ref.read(writeQueueProvider).run(() async {
        app.pauseCalls.add('$mac $pause');
        final gate = app.pauseGate;
        if (gate != null) return gate.future;
        return app.pauseResult;
      });

  @override
  Future<DeviceAccess> loadPolicy(String mac) async => state.policyFor(mac);
}

class DevicesSource implements RouterSource {
  DevicesData Function(bool offline) listed = (_) => devicesOf(const []);
  DeviceDetail Function(String mac)? detail;
  TrafficData? usage;
  Object? trafficFails;
  Info? infoData;
  Object? failDevices;
  Object? failDevice;
  bool sameDevice = false;
  Completer<void>? gate;
  final List<bool> deviceListCalls = [];
  final List<String> deviceCalls = [];
  final List<String> trafficCalls = [];
  int infoCalls = 0;
  int _rev = 0;
  DateTime at = DateTime.now();

  int get listCalls => deviceListCalls.where((o) => !o).length;
  int get offlineCalls => deviceListCalls.where((o) => o).length;

  Reply<T> _reply<T>(T? data, {bool same = false}) => Reply<T>(
    data: data,
    same: same,
    rev: 'r${++_rev}',
    up: _rev * 5.0,
    errors: const {},
    origin: Origin.agent,
    at: at,
  );

  @override
  Future<Reply<DevicesData>> devices({
    bool offline = false,
    String? rev,
  }) async {
    deviceListCalls.add(offline);
    await gate?.future;
    final failure = failDevices;
    if (failure != null) throw failure;
    return _reply(listed(offline));
  }

  @override
  Future<Reply<DeviceDetail>> device(String mac, {String? rev}) async {
    deviceCalls.add(mac);
    await gate?.future;
    final failure = failDevice;
    if (failure != null) throw failure;
    if (sameDevice) return _reply<DeviceDetail>(null, same: true);
    final build = detail;
    if (build == null) throw CoreError.sessionLost();
    return _reply(build(mac));
  }

  @override
  Future<Reply<TrafficData>> traffic(String period, {String? rev}) async {
    trafficCalls.add(period);
    final failure = trafficFails;
    if (failure != null) throw failure;
    final data = usage;
    if (data == null) throw CoreError.sessionLost();
    return _reply(data);
  }

  @override
  Future<Reply<Info>> info() async {
    infoCalls++;
    return _reply(infoData ?? infoWith(const []));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class RecordingQueue extends WriteQueue {
  int runs = 0;

  @override
  Future<T> run<T>(Future<T> Function() task) {
    runs++;
    return super.run(task);
  }
}

Future<void> settleReal(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
}

class Host {
  Host(this.dir, this.cache);

  final Directory dir;
  final ReplyCache cache;
  final source = DevicesSource();
  final timers = Timers();
  final app = StubApp();
  final router = StateProvider<String?>((_) => 'r1');
  late final queue = RecordingQueue();
}

Host newHost() {
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('devs');
  return Host(dir, ReplyCache(root: () async => dir));
}

Future<ProviderContainer> showHost(
  WidgetTester t,
  Host h,
  Widget home, {
  GlobalKey<NavigatorState>? navigator,
  List<Override> extra = const [],
  Size size = const Size(390, 844),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        reviewerAs(h.app.reviewer),
        sourceProvider.overrideWithValue(h.source),
        activeRouterIdProvider.overrideWith((ref) => ref.watch(h.router)),
        replyCacheProvider.overrideWithValue(h.cache),
        pollTimerProvider.overrideWithValue(h.timers.make),
        rebootProvider.overrideWith(() => StubReboot(h.app)),
        deviceControlsProvider.overrideWith(() => StubControls(h.app)),
        writeQueueProvider.overrideWithValue(h.queue),
        ...extra,
      ],
      child: MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [coreRouteObserver],
        theme: keystoneLight(),
        home: Scaffold(body: home),
      ),
    ),
  );
  await settleReal(t);
  return ProviderScope.containerOf(t.element(find.byType(Scaffold).first));
}

void fireAll(Timers timers) {
  for (final timer in timers.all.where((t) => t.active).toList()) {
    timer.active = false;
    timer.run();
  }
}

Info infoWith(List<String> ubus) => Info.fromJson({
  'api': [1],
  'methods': ['devices', 'device', 'traffic'],
  'ubus': ubus,
});

TrafficData trafficOf(String start, Map<String, double> byMac) =>
    TrafficData.fromJson({
      'sources': ['nlbwmon'],
      'devices': [
        for (final e in byMac.entries) {'mac': e.key, 'down': e.value, 'up': 0},
      ],
      'period_start': start,
    });
