import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import '../support/reviewer.dart';

Map<String, Object?> fixtureData(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  return (jsonDecode(text) as Map<String, Object?>)['data']
      as Map<String, Object?>;
}

class FakeTimer implements Timer {
  FakeTimer(this.after, this.run);

  final Duration after;
  final void Function() run;
  bool active = true;

  @override
  void cancel() => active = false;

  @override
  bool get isActive => active;

  @override
  int get tick => 0;
}

class Timers {
  final List<FakeTimer> all = <FakeTimer>[];

  Timer make(Duration after, void Function() run) {
    final timer = FakeTimer(after, run);
    all.add(timer);
    return timer;
  }

  FakeTimer? get live {
    final active = all.where((t) => t.active).toList();
    return active.isEmpty ? null : active.last;
  }

  void fire() {
    final timer = live!;
    timer.active = false;
    timer.run();
  }
}

class FakeSource implements RouterSource {
  int homeCalls = 0;
  final List<String?> revs = <String?>[];
  Completer<void>? gate;
  Object? failWith;
  bool same = false;
  DateTime now = DateTime(2026, 11, 28, 12);

  @override
  Future<Reply<Home>> home({String? rev}) async {
    homeCalls++;
    revs.add(rev);
    final wait = gate;
    if (wait != null) await wait.future;
    final failure = failWith;
    if (failure != null) throw failure;
    return Reply<Home>(
      data: same ? null : Home.fromJson(fixtureData('home')),
      same: same,
      rev: 'rev$homeCalls',
      up: 1,
      errors: const {},
      origin: Origin.agent,
      at: now,
    );
  }

  @override
  Future<Reply<Info>> info() => throw UnimplementedError();
  @override
  Future<Reply<DevicesData>> devices({bool offline = false, String? rev}) =>
      throw UnimplementedError();
  @override
  Future<Reply<DeviceDetail>> device(String mac, {String? rev}) =>
      throw UnimplementedError();
  @override
  Future<Reply<WifiData>> wifi({String? rev}) => throw UnimplementedError();
  @override
  Future<Reply<WifiKey>> wifiKey(String id) => throw UnimplementedError();
  @override
  Future<Reply<Modem>> modem({String? id, bool full = false, String? rev}) =>
      throw UnimplementedError();
  @override
  Future<Reply<RouterStatus>> router({String? rev}) =>
      throw UnimplementedError();
  @override
  Future<Reply<NetworkData>> network({String? rev}) =>
      throw UnimplementedError();
  @override
  Future<Reply<TrafficData>> traffic(String period, {String? rev}) =>
      throw UnimplementedError();
  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) => throw UnimplementedError();
  @override
  Future<Reply<DiagResult>> diag(String tool, String host, {int? count}) =>
      throw UnimplementedError();
}

ProviderContainer pollContainer({
  required FakeSource source,
  required ReplyCache cache,
  required Timers timers,
}) {
  return ProviderContainer(
    overrides: [
      reviewerAs(false),
      sourceProvider.overrideWithValue(source),
      activeRouterIdProvider.overrideWithValue('r1'),
      replyCacheProvider.overrideWithValue(cache),
      pollTimerProvider.overrideWithValue(timers.make),
    ],
  );
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
