import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/routers/secure_kv.dart';
import 'package:keystone/core/source/agent_source.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/picker.dart';
import 'package:keystone/core/source/rpcd/rpcd_source.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';

final keyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => SecureKeyValueStore(),
);

final routerStoreProvider = Provider<RouterStore>((ref) {
  final store = ref.watch(keyValueStoreProvider);
  return RouterStore(store, PinStore(store));
});

final replyCacheProvider = Provider<ReplyCache>((ref) {
  final cache = ReplyCache(
    root: () async => Directory(
      '${(await getApplicationSupportDirectory()).path}/reply_cache',
    ),
  );
  unawaited(cache.prune());
  return cache;
});

class RoutersState {
  const RoutersState(this.routers, this.selectedId);

  final List<RouterTarget> routers;
  final String? selectedId;

  RouterTarget? get selected {
    for (final router in routers) {
      if (router.id == selectedId) return router;
    }
    return null;
  }
}

class RoutersNotifier extends AsyncNotifier<RoutersState> {
  RouterStore get _store => ref.read(routerStoreProvider);

  @override
  Future<RoutersState> build() => _load();

  Future<RoutersState> _load() async {
    final store = ref.watch(routerStoreProvider);
    final routers = await store.list();
    final selected = await store.selected();
    return RoutersState(routers, selected?.id);
  }

  Future<void> _reload() async {
    state = AsyncData<RoutersState>(await _load());
  }

  Future<void> add(RouterTarget router) async {
    await _store.add(router);
    await _reload();
  }

  Future<void> save(RouterTarget router) async {
    await _store.update(router);
    await _reload();
  }

  Future<void> remove(String id) async {
    await _store.remove(id);
    await ref.read(replyCacheProvider).clear(id);
    await _reload();
  }

  Future<void> select(String id) async {
    await _store.select(id);
    await _reload();
  }
}

final routersProvider = AsyncNotifierProvider<RoutersNotifier, RoutersState>(
  RoutersNotifier.new,
);

sealed class SessionState {
  const SessionState();

  String? get routerId => null;
}

final class SessionSignedOut extends SessionState {
  const SessionSignedOut();
}

final class SessionSigningIn extends SessionState {
  const SessionSigningIn(this.router);

  final RouterTarget router;

  @override
  String get routerId => router.id;
}

final class SessionSignedIn extends SessionState {
  const SessionSignedIn(this.router, this.session);

  final RouterTarget router;
  final Session session;

  @override
  String get routerId => router.id;
}

final class SessionFailed extends SessionState {
  const SessionFailed(this.error, {this.router});

  final CoreError error;
  final RouterTarget? router;

  @override
  String? get routerId => router?.id;
}

class SessionNotifier extends AsyncNotifier<SessionState> {
  Session? _session;
  int _attempt = 0;

  @override
  FutureOr<SessionState> build() {
    ref.onDispose(_drop);
    ref.listen<bool>(reviewerProvider, (_, on) {
      if (on) scheduleMicrotask(close);
    });
    return const SessionSignedOut();
  }

  void _drop() {
    _attempt++;
    _session?.close();
    _session = null;
  }

  Future<void> signIn({String? routerId}) async {
    final store = ref.read(routerStoreProvider);
    RouterTarget? router;
    if (routerId == null) {
      router = await store.selected();
    } else {
      for (final entry in await store.list()) {
        if (entry.id == routerId) router = entry;
      }
    }
    if (router == null) {
      state = const AsyncData<SessionState>(SessionSignedOut());
      throw CoreError.sessionLost();
    }
    _drop();
    final attempt = _attempt;
    state = AsyncData<SessionState>(SessionSigningIn(router));
    final guard = TlsGuard(store.pins);
    final target = router;
    var https = target.https;
    final session = Session(
      target: target,
      login: Login(guard: guard),
      guard: guard,
      onSchemeChanged: (value) async {
        https = value;
        await _saveScheme(target.id, value);
      },
    );
    try {
      await session.signIn();
    } on CoreError catch (error) {
      if (attempt != _attempt) return;
      state = AsyncData<SessionState>(SessionFailed(error, router: router));
      rethrow;
    }
    if (attempt != _attempt) {
      session.close();
      return;
    }
    if (https && target.https && !target.httpsWorked) {
      await _saveScheme(target.id, true);
    }
    _session = session;
    state = AsyncData<SessionState>(SessionSignedIn(router, session));
  }

  Future<void> _saveScheme(String id, bool https) async {
    final store = ref.read(routerStoreProvider);
    for (final entry in await store.list()) {
      if (entry.id != id) continue;
      await store.update(
        RouterTarget.fromJson(<String, Object?>{
          ...entry.toJson(),
          'useHttps': https,
          if (https) 'httpsWorked': true,
        }),
      );
      ref.invalidate(routersProvider);
      return;
    }
  }

  Future<void> acceptCert(CertInfo info) async {
    await ref.read(routerStoreProvider).pins.accept(info);
    final current = state.valueOrNull;
    await signIn(routerId: current?.routerId);
  }

  Future<void> signOut() async {
    final current = state.valueOrNull;
    final session = _session;
    _session = null;
    _attempt++;
    if (session != null) await session.signOut();
    final id = current?.routerId;
    if (id != null) await ref.read(replyCacheProvider).clear(id);
    state = const AsyncData<SessionState>(SessionSignedOut());
  }

  void close() {
    _drop();
    state = const AsyncData<SessionState>(SessionSignedOut());
  }

  void reportFailure(CoreError error) {
    final current = state.valueOrNull;
    RouterTarget? router;
    if (current is SessionSignedIn) router = current.router;
    if (current is SessionSigningIn) router = current.router;
    _drop();
    state = AsyncData<SessionState>(SessionFailed(error, router: router));
  }
}

final sessionProvider = AsyncNotifierProvider<SessionNotifier, SessionState>(
  SessionNotifier.new,
);

final activeRouterIdProvider = Provider<String?>(
  (ref) => ref.watch(sessionProvider).valueOrNull?.routerId,
);

final activeSessionProvider = Provider<Session?>((ref) {
  final current = ref.watch(sessionProvider).valueOrNull;
  return current is SessionSignedIn ? current.session : null;
});

final sourceProvider = Provider<RouterSource>((ref) {
  if (ref.watch(reviewerProvider)) {
    return DemoSource();
  }
  final current = ref.watch(sessionProvider).valueOrNull;
  if (current is! SessionSignedIn) throw CoreError.sessionLost();
  final session = current.session;
  final picker = SourcePicker(
    AgentSource(session),
    () => RpcdSource(SessionUbus(session)),
  );
  ref.onDispose(picker.reset);
  return picker;
});

class Caps {
  const Caps(this.info, this.agentHint);

  final Reply<Info> info;
  final String? agentHint;
}

final capsProvider = FutureProvider<Caps>((ref) async {
  final source = ref.watch(sourceProvider);
  final reply = await source.info();
  return Caps(reply, source is SourcePicker ? source.agentHint : null);
});

final writeQueueProvider = Provider<WriteQueue>((ref) {
  ref.watch(sessionProvider.select((s) => s.valueOrNull));
  final queue = WriteQueue();
  ref.onDispose(queue.close);
  return queue;
});

class HomeNotifier extends PollNotifier<Home> {
  @override
  PollSpec<Home> get spec => PollSpec<Home>(
    method: 'home',
    screen: 'home',
    every: const Duration(seconds: 3),
    fetch: (source, rev) => source.home(rev: rev),
    parse: Home.fromJson,
    raw: (data) => data.raw,
  );
}

final homeProvider = AsyncNotifierProvider.autoDispose
    .family<HomeNotifier, Reply<Home>, String?>(HomeNotifier.new);

class DevicesNotifier extends PollNotifier<DevicesData> {
  @override
  PollSpec<DevicesData> get spec => PollSpec<DevicesData>(
    method: 'devices',
    screen: 'devices',
    every: const Duration(seconds: 5),
    fetch: (source, rev) => source.devices(rev: rev),
    parse: DevicesData.fromJson,
    raw: (data) => data.raw,
  );
}

final devicesProvider = AsyncNotifierProvider.autoDispose
    .family<DevicesNotifier, Reply<DevicesData>, String?>(DevicesNotifier.new);

class AllDevicesNotifier extends PollNotifier<DevicesData> {
  @override
  PollSpec<DevicesData> get spec => PollSpec<DevicesData>(
    method: 'devices',
    params: const <String, Object?>{'offline': true},
    screen: 'devices',
    every: const Duration(seconds: 5),
    polls: false,
    fetch: (source, rev) => source.devices(offline: true, rev: rev),
    parse: DevicesData.fromJson,
    raw: (data) => data.raw,
  );
}

final allDevicesProvider = AsyncNotifierProvider.autoDispose
    .family<AllDevicesNotifier, Reply<DevicesData>, String?>(
      AllDevicesNotifier.new,
    );

class DeviceNotifier extends PollFamilyNotifier<DeviceDetail, String> {
  @override
  PollSpec<DeviceDetail> specFor(String mac) => PollSpec<DeviceDetail>(
    method: 'device',
    params: <String, Object?>{'mac': mac.toLowerCase()},
    screen: 'device',
    every: const Duration(seconds: 5),
    fetch: (source, rev) => source.device(mac, rev: rev),
    parse: DeviceDetail.fromJson,
    raw: (data) => data.raw,
  );
}

final deviceProvider = AsyncNotifierProvider.autoDispose
    .family<DeviceNotifier, Reply<DeviceDetail>, PollArg<String>>(
      DeviceNotifier.new,
    );

class WifiNotifier extends PollNotifier<WifiData> {
  @override
  PollSpec<WifiData> get spec => PollSpec<WifiData>(
    method: 'wifi',
    screen: 'wifi',
    every: const Duration(seconds: 10),
    fetch: (source, rev) => source.wifi(rev: rev),
    parse: WifiData.fromJson,
    raw: (data) => data.raw,
  );
}

final wifiProvider = AsyncNotifierProvider.autoDispose
    .family<WifiNotifier, Reply<WifiData>, String?>(WifiNotifier.new);

class RouterStatusNotifier extends PollNotifier<RouterStatus> {
  @override
  PollSpec<RouterStatus> get spec => PollSpec<RouterStatus>(
    method: 'router',
    screen: 'router',
    every: const Duration(seconds: 5),
    fetch: (source, rev) => source.router(rev: rev),
    parse: RouterStatus.fromJson,
    raw: (data) => data.raw,
  );
}

final routerStatusProvider = AsyncNotifierProvider.autoDispose
    .family<RouterStatusNotifier, Reply<RouterStatus>, String?>(
      RouterStatusNotifier.new,
    );

class NetworkNotifier extends PollNotifier<NetworkData> {
  @override
  PollSpec<NetworkData> get spec => PollSpec<NetworkData>(
    method: 'network',
    screen: 'network',
    every: const Duration(seconds: 10),
    fetch: (source, rev) => source.network(rev: rev),
    parse: NetworkData.fromJson,
    raw: (data) => data.raw,
  );
}

final networkProvider = AsyncNotifierProvider.autoDispose
    .family<NetworkNotifier, Reply<NetworkData>, String?>(NetworkNotifier.new);

class BillingUsageNotifier extends PollNotifier<TrafficData> {
  @override
  PollSpec<TrafficData> get spec => PollSpec<TrafficData>(
    method: 'traffic',
    params: const <String, Object?>{'period': 'billing'},
    screen: 'traffic',
    every: const Duration(seconds: 60),
    polls: false,
    fetch: (source, rev) => source.traffic('billing', rev: rev),
    parse: TrafficData.fromJson,
    raw: (data) => data.raw,
  );
}

final billingUsageProvider = AsyncNotifierProvider.autoDispose
    .family<BillingUsageNotifier, Reply<TrafficData>, String?>(
      BillingUsageNotifier.new,
    );

class ModuleQuery {
  const ModuleQuery(
    this.id, {
    this.params = const <String, Object?>{},
    this.every = const Duration(seconds: 10),
    this.polls = true,
  });

  final String id;
  final Map<String, Object?> params;
  final Duration every;
  final bool polls;

  String get _key => ReplyCache.key(id, params);

  @override
  bool operator ==(Object other) =>
      other is ModuleQuery &&
      other._key == _key &&
      other.every == every &&
      other.polls == polls;

  @override
  int get hashCode => Object.hash(_key, every, polls);
}

class ModuleNotifier extends PollFamilyNotifier<ModuleData, ModuleQuery> {
  @override
  PollSpec<ModuleData> specFor(ModuleQuery query) => PollSpec<ModuleData>(
    method: 'module',
    params: <String, Object?>{...query.params, 'id': query.id},
    screen: 'module:${query.id}',
    every: query.every,
    polls: query.polls,
    fetch: (source, rev) =>
        source.module(query.id, params: query.params, rev: rev),
    parse: ModuleData.fromJson,
    raw: (data) => data.raw,
  );
}

final moduleProvider = AsyncNotifierProvider.autoDispose
    .family<ModuleNotifier, Reply<ModuleData>, PollArg<ModuleQuery>>(
      ModuleNotifier.new,
    );
