// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/modules/adguard_home/data/adguard_profile.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_demo.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';
import 'package:keystone/modules/adguard_home/data/agh_store.dart';
import 'package:keystone/modules/adguard_home/data/router_dns.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';

const String aghScreen = 'module:adguard';

const ModuleQuery _probe = ModuleQuery('adguard', polls: false);
const ModuleQuery _stoppedWatch = ModuleQuery(
  'adguard',
  every: Duration(seconds: 30),
);

const Duration _filteringEvery = Duration(seconds: 60);

bool aghDemo(Ref<Object?> ref) {
  try {
    return ref.watch(sourceProvider) is DemoSource;
  } on CoreError {
    return false;
  }
}

final aghStoreProvider = Provider<AghStore>(
  (ref) => AghStore(ref.watch(keyValueStoreProvider)),
);

class AghDetect {
  const AghDetect({
    this.installed,
    this.running,
    this.webPort,
    this.dhcp = const [],
  });

  factory AghDetect.of(ModuleData data) {
    final configs = data.configs['dhcp'];
    return AghDetect(
      installed: data.status['installed'] as bool?,
      running: data.status['running'] as bool?,
      webPort: _port(data.status['web_port']),
      dhcp: configs == null
          ? const []
          : uciSections({
              for (final entry in configs.entries) entry.key: entry.value.raw,
            }),
    );
  }

  static int? _port(Object? value) => value is int && value > 0 ? value : null;

  final bool? installed;
  final bool? running;
  final int? webPort;
  final List<Section> dhcp;

  bool get missing => installed == false;

  bool get stopped => installed == true && running == false;

  bool get idle => missing || stopped;
}

Future<AghDetect> _detect(
  Ref<Object?> ref,
  String? id,
  ModuleQuery query,
) async {
  try {
    final reply = await ref.watch(moduleProvider((id, query)).future);
    final data = reply.data;
    return data == null ? const AghDetect() : AghDetect.of(data);
  } on CoreError catch (e) {
    final unsupported =
        e.kind == CoreErrorKind.agent &&
        e.agentCode == AgentErrorCode.unsupported;
    return AghDetect(installed: unsupported ? false : null);
  }
}

final aghDetectProvider = FutureProvider.autoDispose.family<AghDetect, String?>(
  (ref, id) async {
    if (aghDemo(ref)) return const AghDetect(installed: true, running: true);
    final first = await _detect(ref, id, _probe);
    return first.stopped ? _detect(ref, id, _stoppedWatch) : first;
  },
);

class AghProfiles {
  const AghProfiles(this.all, this.active);

  final List<AghServer> all;
  final AghServer active;
}

enum AghCheck { works, auth, unreachable, notAdGuard, failed }

class AghProfilesNotifier
    extends AutoDisposeFamilyAsyncNotifier<AghProfiles, String?> {
  AghStore get _store => ref.read(aghStoreProvider);

  bool get _demo => aghDemo(ref);

  @override
  Future<AghProfiles> build(String? arg) => _load();

  Future<AghProfiles> _load() async {
    final routerId = arg;
    if (routerId == null) throw CoreError.sessionLost();
    final routers = await ref.watch(routersProvider.future);
    final host = routers.routers
        .where((r) => r.id == routerId)
        .map((r) => r.hostOnly)
        .firstOrNull;
    final local = AghServer.onRouter(routerId: routerId, address: host ?? '');
    if (_demo) return AghProfiles([local], local);
    final all = await _store.profilesFor(routerId, host ?? '');
    final saved = await _store.activeId(routerId);
    final active = all.firstWhere(
      (p) => p.id == saved,
      orElse: () => all.firstWhere((p) => p.onThisRouter),
    );
    return AghProfiles(all, active);
  }

  Future<void> _reload() async {
    state = AsyncData<AghProfiles>(await _load());
  }

  Future<void> select(String id) async {
    if (_demo) return;
    await _store.setActiveId(arg!, id);
    await _reload();
  }

  Future<void> save(AghServer profile, {AghCreds? creds}) async {
    if (_demo) return;
    await _store.saveProfile(profile);
    if (creds != null &&
        creds.username.isNotEmpty &&
        creds.password.isNotEmpty) {
      await _store.saveCreds(profile.id, creds);
    }
    await select(profile.id);
  }

  Future<void> remove(String id) async {
    if (_demo) return;
    await _store.deleteProfile(id);
    if (await _store.activeId(arg!) == id) await _store.clearActiveId(arg!);
    await _reload();
  }

  Future<AghCheck> testConnection(AghServer profile, {AghCreds? creds}) async {
    if (_demo) return AghCheck.works;
    final api = AghApi(
      host: profile.address,
      port: profile.port,
      https: profile.secure,
      guard: TlsGuard(ref.read(routerStoreProvider).pins),
      creds: creds,
      timeout: const Duration(seconds: 4),
    );
    try {
      await api.status();
      return AghCheck.works;
    } on AghError catch (e) {
      switch (e.kind) {
        case AghErrorKind.auth:
          return AghCheck.auth;
        case AghErrorKind.notAdGuard:
          return AghCheck.notAdGuard;
        case AghErrorKind.unreachable:
        case AghErrorKind.timeout:
        case AghErrorKind.busy:
          return AghCheck.unreachable;
        case AghErrorKind.http:
          return (e.code ?? 0) >= 500 ? AghCheck.unreachable : AghCheck.failed;
        case AghErrorKind.bad:
          return AghCheck.failed;
      }
    } finally {
      api.close();
    }
  }
}

final aghProfilesProvider = AsyncNotifierProvider.autoDispose
    .family<AghProfilesNotifier, AghProfiles, String?>(AghProfilesNotifier.new);

class AghInstance {
  const AghInstance(this.profile, this.api);

  final AghServer profile;
  final AghApi api;
}

final aghInstanceProvider = FutureProvider.autoDispose
    .family<AghInstance, String?>((ref, id) async {
      final profile = (await ref.watch(aghProfilesProvider(id).future)).active;
      if (aghDemo(ref)) return AghInstance(profile, AghDemo());
      if (profile.onThisRouter) ref.listen(aghDetectProvider(id), (_, _) {});
      final host = profile.address;
      var port = profile.port;
      if (profile.onThisRouter) {
        port = (await ref.read(aghDetectProvider(id).future)).webPort ?? 3000;
      }
      final creds = await ref.read(aghStoreProvider).creds(profile.id);
      final api = AghApi(
        host: host,
        port: port,
        https: profile.secure,
        guard: TlsGuard(ref.read(routerStoreProvider).pins),
        creds: creds,
        tryHttps: profile.onThisRouter,
      );
      ref.onDispose(api.close);
      return AghInstance(profile, api);
    });

class AghView {
  const AghView({
    this.period = AghPeriod.all,
    this.every = const Duration(seconds: 10),
  });

  final AghPeriod period;
  final Duration every;
}

class AghViewNotifier extends AutoDisposeFamilyNotifier<AghView, String?> {
  @override
  AghView build(String? arg) => const AghView();

  void setPeriod(AghPeriod period) =>
      state = AghView(period: period, every: state.every);

  void setEvery(Duration every) =>
      state = AghView(period: state.period, every: every);
}

final aghViewProvider = NotifierProvider.autoDispose
    .family<AghViewNotifier, AghView, String?>(AghViewNotifier.new);

class AghQuery {
  const AghQuery({
    required this.instance,
    required this.address,
    required this.period,
    required this.every,
  });

  final String instance;
  final String address;
  final AghPeriod period;
  final Duration every;

  @override
  bool operator ==(Object other) =>
      other is AghQuery &&
      other.instance == instance &&
      other.address == address &&
      other.period == period &&
      other.every == every;

  @override
  int get hashCode => Object.hash(instance, address, period, every);
}

final aghQueryProvider = FutureProvider.autoDispose.family<AghQuery, String?>((
  ref,
  id,
) async {
  final profile = (await ref.watch(aghInstanceProvider(id).future)).profile;
  final view = ref.watch(aghViewProvider(id));
  return AghQuery(
    instance: profile.id,
    address: '${profile.address}:${profile.port}',
    period: view.period,
    every: view.every,
  );
});

Reply<T> _fresh<T>(T data) => Reply<T>(
  data: data,
  same: false,
  rev: null,
  up: null,
  errors: const <String, SectionError>{},
  origin: Origin.rpcd,
  at: DateTime.now(),
);

Future<(T?, String?)> _part<T>(Future<T> Function() read) async {
  try {
    return (await read(), null);
  } on AghError catch (e) {
    return (null, e.message);
  }
}

class AghOverviewNotifier extends PollFamilyNotifier<AghOverview, AghQuery> {
  AghStats? _stats;
  AghFiltering? _filtering;
  DateTime? _filteredAt;
  bool _force = false;

  @override
  PollSpec<AghOverview> specFor(AghQuery query) {
    final routerId = arg.$1;
    ref.listen(aghInstanceProvider(routerId), (_, _) {});
    return PollSpec<AghOverview>(
      method: 'agh.overview',
      params: <String, Object?>{
        'instance': query.instance,
        'address': query.address,
        'period': query.period.name,
      },
      screen: aghScreen,
      every: query.every,
      polls: query.every > Duration.zero,
      fetch: (_, _) => _load(routerId, query),
      parse: AghOverview.fromJson,
      raw: (data) => data.toJson(),
    );
  }

  @override
  Future<void> refresh() {
    _force = true;
    return super.refresh();
  }

  Future<Reply<AghOverview>> _load(String? routerId, AghQuery query) async {
    final instance = await ref.read(aghInstanceProvider(routerId).future);
    if (instance.profile.id != query.instance) throw CoreError.sessionLost();
    final api = instance.api;
    if (api is! AghDemo && instance.profile.onThisRouter) {
      final detect = await ref.read(aghDetectProvider(routerId).future);
      if (detect.idle) {
        throw const AghError(
          AghErrorKind.unreachable,
          'AdGuard Home is not running.',
        );
      }
    }
    final status = await api.status();
    final now = DateTime.now();
    final last = _filteredAt;
    final due =
        _force ||
        _filtering == null ||
        last == null ||
        now.difference(last) >= _filteringEvery;
    _force = false;
    final (stats, statsError) = await _part(() => api.stats(query.period));
    final (filtering, filterError) = due
        ? await _part(api.filtering)
        : (null, null);
    _stats = stats ?? _stats;
    if (filtering != null) {
      _filtering = filtering;
      _filteredAt = now;
    }
    return _fresh(
      AghOverview(
        status: status,
        stats: _stats,
        filtering: _filtering,
        statsError: statsError,
        filterError: filterError,
      ),
    );
  }
}

final aghOverviewProvider = AsyncNotifierProvider.autoDispose
    .family<AghOverviewNotifier, Reply<AghOverview>, PollArg<AghQuery>>(
      AghOverviewNotifier.new,
    );

final aghRouterSideProvider = Provider.autoDispose.family<RouterSide?, String?>(
  (ref, id) {
    if (aghDemo(ref)) return RouterSide.demo();
    final session = ref.watch(activeSessionProvider);
    if (session == null) return null;
    final apply = SafeApply.forSession(session);
    ref.onDispose(apply.dispose);
    return RouterSide(SessionUbus(session), apply);
  },
);

class AghRouterNotifier extends PollFamilyNotifier<RouterFacts, Object?> {
  @override
  PollSpec<RouterFacts> specFor(Object? _) {
    final routerId = arg.$1;
    final side = ref.watch(aghRouterSideProvider(routerId));
    ref.listen(aghInstanceProvider(routerId), (_, _) {});
    return PollSpec<RouterFacts>(
      method: 'agh.router',
      screen: aghScreen,
      every: const Duration(seconds: 60),
      fetch: (_, _) async {
        final instance = await ref.read(aghInstanceProvider(routerId).future);
        if (side == null || !instance.profile.onThisRouter) {
          return _fresh(const RouterFacts());
        }
        if (instance.api is! AghDemo) {
          final detect = await ref.read(aghDetectProvider(routerId).future);
          if (detect.idle) return _fresh(const RouterFacts());
        }
        return _fresh(await side.facts());
      },
      parse: RouterFacts.fromJson,
      raw: (data) => data.toJson(),
    );
  }
}

final aghRouterProvider = AsyncNotifierProvider.autoDispose
    .family<AghRouterNotifier, Reply<RouterFacts>, PollArg<Object?>>(
      AghRouterNotifier.new,
    );

const Object _keep = Object();

class AghActions {
  const AghActions({
    this.protectionBusy = false,
    this.serviceBusy = false,
    this.listBusy = false,
    this.dnsBusy = false,
    this.protectionError,
    this.protectionNote,
    this.serviceError,
    this.listError,
  });

  final bool protectionBusy;
  final bool serviceBusy;
  final bool listBusy;
  final bool dnsBusy;
  final String? protectionError;
  final String? protectionNote;
  final String? serviceError;
  final String? listError;

  AghActions copyWith({
    bool? protectionBusy,
    bool? serviceBusy,
    bool? listBusy,
    bool? dnsBusy,
    Object? protectionError = _keep,
    Object? protectionNote = _keep,
    Object? serviceError = _keep,
    Object? listError = _keep,
  }) => AghActions(
    protectionBusy: protectionBusy ?? this.protectionBusy,
    serviceBusy: serviceBusy ?? this.serviceBusy,
    listBusy: listBusy ?? this.listBusy,
    dnsBusy: dnsBusy ?? this.dnsBusy,
    protectionError: identical(protectionError, _keep)
        ? this.protectionError
        : protectionError as String?,
    protectionNote: identical(protectionNote, _keep)
        ? this.protectionNote
        : protectionNote as String?,
    serviceError: identical(serviceError, _keep)
        ? this.serviceError
        : serviceError as String?,
    listError: identical(listError, _keep)
        ? this.listError
        : listError as String?,
  );
}

String _said(Object error) => switch (error) {
  AghError(:final message) => message,
  CoreError(:final message) => message,
  _ => '$error',
};

String? _serverText(Object error) =>
    error is AghError &&
        (error.kind == AghErrorKind.http || error.kind == AghErrorKind.bad)
    ? error.message
    : null;

String? _listProblem(String name, String url) {
  if (name.trim().isEmpty || url.trim().isEmpty) {
    return 'Filter list name and URL cannot be empty.';
  }
  final uri = Uri.tryParse(url.trim());
  final web = uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  return web && uri.host.isNotEmpty
      ? null
      : 'Enter a web address that starts with http:// or https://.';
}

class AghActionsNotifier
    extends AutoDisposeFamilyNotifier<AghActions, String?> {
  @override
  AghActions build(String? arg) {
    ref.listen(aghQueryProvider(arg), (_, _) {});
    return const AghActions();
  }

  Future<T> _queued<T>(Future<T> Function(AghApi api) job) =>
      ref.read(writeQueueProvider).run(() async {
        final instance = await ref.read(aghInstanceProvider(arg).future);
        return job(instance.api);
      });

  Future<AghQuery> _query() => ref.read(aghQueryProvider(arg).future);

  Future<void> _refreshOverview() async {
    final query = await _query();
    await ref.read(aghOverviewProvider((arg, query)).notifier).refresh();
  }

  Future<void> _refreshDetect() async {
    final stopped = ref.read(aghDetectProvider(arg)).valueOrNull?.stopped;
    await ref.read(moduleProvider((arg, _probe)).notifier).refresh();
    if (stopped ?? false) {
      await ref.read(moduleProvider((arg, _stoppedWatch)).notifier).refresh();
    }
  }

  Future<void> _refreshRouter() =>
      ref.read(aghRouterProvider((arg, null)).notifier).refresh();

  Future<bool> setProtection(bool enabled, {Duration? pause}) async {
    state = state.copyWith(
      protectionBusy: true,
      protectionError: null,
      protectionNote: null,
    );
    try {
      final note = await _queued(
        (api) => api.setProtection(enabled, pause: pause),
      );
      state = state.copyWith(protectionBusy: false, protectionNote: note);
      await _refreshOverview();
      return true;
    } catch (e) {
      final plain =
          e is AghError &&
          (e.kind == AghErrorKind.http || e.kind == AghErrorKind.bad);
      state = state.copyWith(
        protectionBusy: false,
        protectionError: plain
            ? "Couldn't turn protection on or off"
            : 'Protection mutation error: ${_said(e)}',
      );
      return false;
    }
  }

  Future<bool> _listWrite(
    Future<void> Function(AghApi api) job, {
    String? problem,
  }) async {
    if (problem != null) {
      state = state.copyWith(listError: problem);
      return false;
    }
    state = state.copyWith(listBusy: true, listError: null);
    try {
      await _queued(job);
      state = state.copyWith(listBusy: false);
      await _refreshOverview();
      return true;
    } catch (e) {
      state = state.copyWith(listBusy: false, listError: _serverText(e));
      return false;
    }
  }

  Future<bool> saveRules(List<String> lines) => _listWrite(
    (api) => api.setRules([
      for (final line in lines)
        if (line.trim().isNotEmpty) line.trimRight(),
    ]),
  );

  Future<bool> addList(String name, String url, {required bool allow}) async {
    final query = await _query();
    final known = ref.read(aghOverviewProvider((arg, query))).valueOrNull?.data;
    final lists = allow
        ? known?.filtering?.allowlists
        : known?.filtering?.blocklists;
    final duplicate = (lists ?? const []).any((l) => l.url == url.trim());
    return _listWrite(
      (api) => api.addFilterList(name.trim(), url.trim(), allow: allow),
      problem:
          _listProblem(name, url) ??
          (duplicate ? 'A filter list with this URL already exists.' : null),
    );
  }

  Future<bool> editList(
    AghFilterList list, {
    required String name,
    required String url,
    required bool enabled,
  }) => _listWrite(
    (api) => api.updateFilterList(
      list.url.isEmpty ? list.name : list.url,
      name: name.trim(),
      newUrl: url.trim(),
      enabled: enabled,
      allow: list.allow,
    ),
    problem: _listProblem(name, url),
  );

  Future<bool> removeList(AghFilterList list) => _listWrite(
    (api) => api.removeFilterList(
      list.url.isEmpty ? list.name : list.url,
      allow: list.allow,
    ),
  );

  Future<bool> refreshLists() => _listWrite((api) => api.refreshFilterLists());

  Future<bool> serviceAction(String action) async {
    final instance = await ref.read(aghInstanceProvider(arg).future);
    if (!instance.profile.onThisRouter) {
      state = state.copyWith(
        serviceError:
            'Only an AdGuard Home on this router can be started or stopped from here.',
      );
      return false;
    }
    final side = ref.read(aghRouterSideProvider(arg));
    state = state.copyWith(serviceBusy: true, serviceError: null);
    try {
      final done = await ref.read(writeQueueProvider).run(() async {
        final service = await side?.service();
        if (side == null || service == null) throw CoreError.sessionLost();
        if (!service.manageable) {
          return null;
        }
        return side.serviceAction(service.name, action);
      });
      if (done == null) {
        state = state.copyWith(
          serviceBusy: false,
          serviceError:
              'This router has no start/stop script for AdGuard Home.',
        );
        return false;
      }
      if (!done) {
        state = state.copyWith(
          serviceBusy: false,
          serviceError: "Couldn't $action AdGuard Home",
        );
        return false;
      }
      state = state.copyWith(serviceBusy: false);
      await _refreshDetect();
      await _refreshRouter();
      await _refreshOverview();
      return true;
    } catch (e) {
      state = state.copyWith(
        serviceBusy: false,
        serviceError: 'Service action $action error: ${_said(e)}',
      );
      return false;
    }
  }

  Future<String?> signIn(AghCreds creds) async {
    final instance = await ref.read(aghInstanceProvider(arg).future);
    try {
      await instance.api.signIn(creds);
    } on AghError catch (e) {
      return e.kind == AghErrorKind.auth
          ? 'The sign-in was refused. Check the username and password.'
          : e.message;
    }
    if (instance.api is! AghDemo) {
      await ref.read(aghStoreProvider).saveCreds(instance.profile.id, creds);
    }
    await _refreshOverview();
    return null;
  }

  Future<String> _routerHost() async {
    final routers = await ref.read(routersProvider.future);
    return routers.routers
            .where((r) => r.id == arg)
            .map((r) => r.hostOnly)
            .firstOrNull ??
        '';
  }

  Future<({String host, int port, AghInstance instance})> _target() async {
    final instance = await ref.read(aghInstanceProvider(arg).future);
    final query = await _query();
    var status = ref
        .read(aghOverviewProvider((arg, query)))
        .valueOrNull
        ?.data
        ?.status;
    if (status == null) {
      try {
        status = await instance.api.status();
      } on AghError catch (_) {}
    }
    final port = (status?.dnsPort ?? 0) > 0 ? status!.dnsPort : 53;
    final host = instance.profile.onThisRouter
        ? '127.0.0.1'
        : instance.profile.address;
    return (host: host, port: port, instance: instance);
  }

  Future<ConfigurePreflight> configurePreflight() async {
    final side = ref.read(aghRouterSideProvider(arg));
    if (side == null) {
      return const ConfigurePreflight(
        forwarder: '',
        host: '',
        dnsPort: 0,
        servers: [],
        notes: [noSessionWarning],
      );
    }
    final target = await _target();
    final forwarder = forwarderFor(target.host, target.port);
    final dnsmasq = await side.dnsmasq(forwarder: forwarder);
    final v6 = await side.v6Addresses();
    final routerHost = await _routerHost();
    List<String>? upstreams;
    Object? failure;
    try {
      upstreams = await target.instance.api.upstreams();
    } on AghError catch (e) {
      failure = e.message;
    }
    return planConfigure(
      host: target.host,
      dnsPort: target.port,
      local: target.instance.profile.onThisRouter,
      dnsmasqPort: dnsmasq.port,
      servers: dnsmasq.servers,
      dnat: dnsmasq.dnat,
      routerAddresses: {
        '127.0.0.1',
        'localhost',
        '::1',
        '0.0.0.0',
        routerHost,
        ...v6,
      },
      v6Known: v6.isNotEmpty,
      upstreams: upstreams,
      upstreamError: failure,
    );
  }

  Future<RevertPreflight> revertPreflight() async {
    final side = ref.read(aghRouterSideProvider(arg));
    final target = await _target();
    final forwarder = forwarderFor(target.host, target.port);
    var current = <String>[];
    if (side != null) {
      current = (await side.dnsmasq(forwarder: forwarder)).servers;
    }
    if (current.isEmpty) {
      final detect = await ref.read(aghDetectProvider(arg).future);
      current = serversOf(dnsmasqSection(detect.dhcp));
    }
    return planRevert(forwarder, current);
  }

  Future<DnsResult> _dnsWrite(
    Future<DnsResult> Function(RouterSide side) job,
  ) async {
    final side = ref.read(aghRouterSideProvider(arg));
    if (side == null) {
      return const DnsResult(
        DnsOutcome.failed,
        'No authenticated router session available.',
      );
    }
    state = state.copyWith(dnsBusy: true);
    try {
      final result = await ref.read(writeQueueProvider).run(() => job(side));
      try {
        await _refreshDetect();
        await _refreshRouter();
      } on CoreError catch (_) {}
      return result;
    } on CoreError catch (e) {
      return DnsResult(DnsOutcome.failed, e.message);
    } finally {
      state = state.copyWith(dnsBusy: false);
    }
  }

  Future<DnsResult> configureDns(
    ConfigurePreflight plan, {
    required bool keepOld,
  }) => _dnsWrite((side) => side.configure(plan.forwarder, keepOld: keepOld));

  Future<DnsResult> revertDns(String forwarder) =>
      _dnsWrite((side) => side.revert(forwarder));
}

final aghActionsProvider = NotifierProvider.autoDispose
    .family<AghActionsNotifier, AghActions, String?>(AghActionsNotifier.new);
