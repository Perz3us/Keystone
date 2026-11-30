// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/adguard_profile.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_demo.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';
import 'package:keystone/modules/adguard_home/data/agh_store.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';
import 'package:keystone/modules/adguard_home/screens/adguard_home_screen.dart';

import '../core/t07_support.dart' show Timers;
import '../support/reviewer.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

AghStatus aghStatus({
  bool running = true,
  AghProtection protection = AghProtection.enabled,
  DateTime? pausedUntil,
  int httpPort = 3000,
}) => AghStatus(
  running: running,
  protection: protection,
  pausedUntil: pausedUntil,
  version: 'v0.107.52',
  dnsPort: 53,
  httpPort: httpPort,
  dnsServers: const ['192.168.1.1'],
);

AghStats aghStats({int queries = 1200, int blocked = 300}) => AghStats(
  queries: queries,
  blocked: blocked,
  avgMs: 15.4,
  topQueried: const [AghTop('google.com', 900), AghTop('apple.com', 300)],
  topBlocked: const [
    AghTop('ads.google.com', 200),
    AghTop('tracker.example', 100),
    AghTop('metrics.example', 50),
  ],
  topClients: const [
    AghTop('192.168.1.100', 800),
    AghTop('192.168.1.105', 400),
  ],
);

AghFilterList aghList(
  int id,
  String name, {
  bool allow = false,
  bool enabled = true,
  int rules = 5,
  String? updated,
}) => AghFilterList(
  id: id,
  name: name,
  url: 'https://example.com/$id.txt',
  enabled: enabled,
  rules: rules,
  updated: updated,
  allow: allow,
);

class FakeApi extends Fake implements AghApi {
  FakeApi({this.https = false});

  @override
  final bool https;
  AghStatus statusValue = aghStatus();
  AghStats? statsValue = aghStats();
  AghFiltering? filteringValue = AghFiltering(
    blocklists: [aghList(1, 'First list')],
    allowlists: const [],
    customRules: const ['||x.example^'],
  );
  Object? statusError;
  Object? statsError;
  Object? filterError;
  Object? writeError;
  Object? upstreamError;
  List<String> upstreamList = const ['1.1.1.1'];
  AghCreds? accepts;
  bool locked = false;
  Completer<void>? statusGate;
  Completer<void>? signInGate;
  Completer<void>? writeGate;
  final List<String> calls = <String>[];
  final List<AghPeriod> periods = <AghPeriod>[];

  int count(String call) => calls.where((c) => c == call).length;

  @override
  bool get needsSignIn => locked;

  @override
  Future<AghStatus> status() async {
    calls.add('status');
    await statusGate?.future;
    final error = statusError;
    if (error != null) throw error;
    return statusValue;
  }

  @override
  Future<AghStats> stats(AghPeriod period) async {
    calls.add('stats');
    periods.add(period);
    final error = statsError;
    if (error != null) throw error;
    return statsValue!;
  }

  @override
  Future<AghFiltering> filtering() async {
    calls.add('filtering');
    final error = filterError;
    if (error != null) throw error;
    return filteringValue!;
  }

  @override
  Future<void> signIn(AghCreds next) async {
    calls.add('signIn ${next.username}');
    await signInGate?.future;
    final wanted = accepts;
    if (wanted == null ||
        wanted.username != next.username ||
        wanted.password != next.password) {
      throw AghError.auth();
    }
    statusError = null;
    locked = false;
  }

  Future<void> _write(String call) async {
    calls.add(call);
    await writeGate?.future;
    final error = writeError;
    if (error != null) throw error;
  }

  @override
  Future<String?> setProtection(bool enabled, {Duration? pause}) async {
    await _write('protection $enabled ${pause?.inMinutes}');
    statusValue = aghStatus(
      protection: enabled ? AghProtection.enabled : AghProtection.disabled,
    );
    return null;
  }

  @override
  Future<void> setRules(List<String> rules) async {
    await _write('rules ${rules.join('|')}');
    filteringValue = AghFiltering(
      blocklists: filteringValue!.blocklists,
      allowlists: filteringValue!.allowlists,
      customRules: rules,
    );
  }

  @override
  Future<void> addFilterList(String name, String url, {required bool allow}) =>
      _write('add $name $url $allow');

  @override
  Future<void> updateFilterList(
    String url, {
    required String name,
    required String newUrl,
    required bool enabled,
    required bool allow,
  }) => _write('update $url $name $newUrl $enabled $allow');

  @override
  Future<void> removeFilterList(String url, {required bool allow}) =>
      _write('remove $url $allow');

  @override
  Future<void> refreshFilterLists() => _write('refresh');

  @override
  Future<List<String>> upstreams() async {
    calls.add('upstreams');
    final error = upstreamError;
    if (error != null) throw error;
    return upstreamList;
  }
}

class FakeSide extends Fake implements RouterSide {
  RouterFacts factsValue = const RouterFacts();
  List<String> servers = const ['127.0.0.1#5353', '1.1.1.1'];
  Set<String> v6 = <String>{};
  bool serviceOk = true;
  Object? serviceError;
  Object? dnsmasqError;
  DnsResult configureResult = const DnsResult(
    DnsOutcome.success,
    'Router DNS forwarding configured.',
    servers: ['127.0.0.1', '1.1.1.1'],
  );
  DnsResult revertResult = const DnsResult(
    DnsOutcome.success,
    'Router DNS forwarding removed.',
    servers: ['1.1.1.1'],
  );
  Completer<void>? configureGate;
  Completer<void>? dnsmasqGate;
  int dnsmasqPortValue = 5353;
  final List<String> calls = <String>[];

  @override
  bool get demo => false;

  @override
  Future<RouterFacts> facts() async => factsValue;

  @override
  Future<AghService> service() async =>
      factsValue.service ??
      const AghService(name: 'adguardhome', enabled: true, manageable: true);

  @override
  Future<bool> serviceAction(String name, String action) async {
    calls.add('service $name $action');
    final error = serviceError;
    if (error != null) throw error;
    return serviceOk;
  }

  @override
  Future<Set<String>> v6Addresses() async => v6;

  @override
  Future<({List<String> servers, int port, bool dnat})> dnsmasq({
    required String forwarder,
  }) async {
    calls.add('dnsmasq');
    await dnsmasqGate?.future;
    final error = dnsmasqError;
    if (error != null) throw error;
    return (servers: servers, port: dnsmasqPortValue, dnat: false);
  }

  @override
  Future<DnsResult> configure(String forwarder, {required bool keepOld}) async {
    calls.add('configure $forwarder $keepOld');
    await configureGate?.future;
    return configureResult;
  }

  @override
  Future<DnsResult> revert(String forwarder) async {
    calls.add('revert $forwarder');
    return revertResult;
  }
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

class IdleSource extends Fake implements RouterSource {}

class FailingWrites extends MemoryKeyValueStore {
  FailingWrites(super.initial);

  bool failing = false;

  @override
  Future<void> write(String key, String value) async {
    if (failing) throw StateError('disk full');
    await super.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    if (failing) throw StateError('disk full');
    await super.delete(key);
  }
}

class ScriptedProfiles extends AghProfilesNotifier {
  ScriptedProfiles(this.rig);

  final Rig rig;

  @override
  Future<AghCheck> testConnection(AghServer profile, {AghCreds? creds}) async {
    rig.checks.add((profile, creds));
    return rig.checkResult;
  }
}

class Rig {
  Rig({
    String routerHost = '192.168.1.1',
    Map<String, String> stored = const {},
    this.demo = false,
  }) : kv = FailingWrites({
         'routers': jsonEncode([
           {
             'id': 'r1',
             'ipAddress': routerHost,
             'username': 'root',
             'password': 'x',
             'useHttps': false,
           },
         ]),
         ...stored,
       });

  final FailingWrites kv;
  final bool demo;
  final Timers timers = Timers();
  final Map<String, FakeApi> apis = <String, FakeApi>{};
  final FakeSide side = FakeSide();
  AghDetect detect = const AghDetect(installed: true, running: true);
  bool sideAvailable = true;
  AghCheck checkResult = AghCheck.works;
  final List<(AghServer, AghCreds?)> checks = <(AghServer, AghCreds?)>[];

  FakeApi get local => apis.putIfAbsent('local_r1', FakeApi.new);

  FakeApi external(String id) => apis.putIfAbsent(id, FakeApi.new);

  void addExternal({
    String id = 'ext_1',
    String name = 'Pi',
    String host = '10.0.0.9',
    int port = 3000,
    bool https = false,
    bool active = true,
  }) {
    kv.values[AghStore.profilesKey] = jsonEncode([
      AghServer.remote(
        id: id,
        label: name,
        address: host,
        port: port,
        secure: https,
      ).toJson(),
    ]);
    if (active) kv.values['agh_active_profile_r1'] = id;
  }

  Widget app({Widget? home}) => ProviderScope(
    overrides: [
      reviewerAs(false),
      sourceProvider.overrideWithValue(
        demo
            ? DemoSource(
                load: (_) async =>
                    '{"v":1,"up":1,"data":{"id":"adguard","status":{}}}',
              )
            : IdleSource(),
      ),
      activeRouterIdProvider.overrideWithValue('r1'),
      activeSessionProvider.overrideWithValue(null),
      keyValueStoreProvider.overrideWithValue(kv),
      replyCacheProvider.overrideWithValue(NoCache()),
      pollTimerProvider.overrideWithValue(timers.make),
      writeQueueProvider.overrideWithValue(WriteQueue()),
      aghProfilesProvider.overrideWith(() => ScriptedProfiles(this)),
      aghDetectProvider.overrideWith((ref, id) async => detect),
      aghRouterSideProvider.overrideWith(
        (ref, id) => demo
            ? RouterSide.demo()
            : sideAvailable
            ? side
            : null,
      ),
      aghInstanceProvider.overrideWith((ref, id) async {
        final profile = (await ref.watch(
          aghProfilesProvider(id).future,
        )).active;
        return AghInstance(profile, demo ? AghDemo() : external(profile.id));
      }),
    ],
    child: MaterialApp(
      theme: keystoneDark(),
      navigatorObservers: [coreRouteObserver],
      home: home ?? const AdGuardHomeScreen(),
    ),
  );

  ProviderContainer container(WidgetTester t) =>
      ProviderScope.containerOf(t.element(find.byType(Scaffold).first));

  Future<void> refresh(WidgetTester t) async {
    final c = container(t);
    final query = await c.read(aghQueryProvider('r1').future);
    await c.read(aghOverviewProvider(('r1', query)).notifier).refresh();
    await t.pump();
  }
}

Future<void> openRig(WidgetTester t, Rig rig, {Widget? home}) async {
  t.view.physicalSize = const Size(900, 7000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(rig.app(home: home));
  await t.pumpAndSettle();
}

Finder key(String name) => find.byKey(Key(name));

Finder switchOf(String name) =>
    find.descendant(of: key(name), matching: find.byType(Switch));

class Launches {
  final List<String> urls = <String>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          (call) async {
            if (call.method == 'launch') {
              urls.add((call.arguments as Map)['url'] as String);
            }
            return true;
          },
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('first load and failures', () {
    testWidgets('shows the loading bar and the checking line first', (t) async {
      final rig = Rig();
      rig.local.statusGate = Completer<void>();
      t.view.physicalSize = const Size(900, 7000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(rig.app());
      await t.pump();
      await t.pump();
      expect(key('agh_initial_loading_view'), findsOneWidget);
      expect(find.text('Checking AdGuard Home…'), findsOneWidget);
      rig.local.statusGate!.complete();
      await t.pumpAndSettle();
      expect(key('agh_initial_loading_view'), findsNothing);
      expect(key('agh_protection_toggle_switch'), findsOneWidget);
    });

    testWidgets('local can not reach: text, retry and add one', (t) async {
      final rig = Rig();
      rig.local.statusError = const AghError(
        AghErrorKind.unreachable,
        "AdGuard Home isn't answering.",
      );
      await openRig(t, rig);
      expect(find.text("Keystone can't reach AdGuard Home."), findsOneWidget);
      expect(
        t.widget<Text>(key('agh_discovery_error_view')).data,
        'Keystone works with AdGuard Home that is already set up on the '
        'router. Make sure its service is running, or add one that runs on '
        'another device.',
      );
      expect(key('agh_configure_external_button'), findsOneWidget);
      expect(key('agh_protection_toggle_switch'), findsNothing);

      rig.local.statusError = null;
      await t.tap(key('agh_error_retry_button'));
      await t.pumpAndSettle();
      expect(key('agh_discovery_error_view'), findsNothing);
      expect(key('agh_protection_toggle_switch'), findsOneWidget);
    });

    testWidgets('add one on another device opens the profile form', (t) async {
      final rig = Rig();
      rig.local.statusError = const AghError(
        AghErrorKind.unreachable,
        "AdGuard Home isn't answering.",
      );
      await openRig(t, rig);
      await t.tap(key('agh_configure_external_button'));
      await t.pumpAndSettle();
      expect(find.text('AdGuard Home on another device'), findsOneWidget);
    });

    testWidgets('external can not reach: its own text and no add button', (
      t,
    ) async {
      final rig = Rig()..addExternal();
      rig.external('ext_1').statusError = const AghError(
        AghErrorKind.timeout,
        "AdGuard Home isn't answering.",
      );
      await openRig(t, rig);
      expect(
        t.widget<Text>(key('agh_discovery_error_view')).data,
        'Check the address and that the other device is on.',
      );
      expect(key('agh_configure_external_button'), findsNothing);
    });

    testWidgets('not installed: marked view, nothing polled over http', (
      t,
    ) async {
      final rig = Rig()..detect = const AghDetect(installed: false);
      await openRig(t, rig);
      final text = t.widget<Text>(key('agh_discovery_error_view')).data!;
      expect(text, startsWith("AdGuard Home isn't installed on this router."));
      expect(key('agh_configure_external_button'), findsOneWidget);
      expect(find.text('Service'), findsNothing);
      expect(find.text('Start'), findsNothing);
      expect(rig.local.calls, isEmpty);
    });

    testWidgets('stopped: marked view with Start and start with the router', (
      t,
    ) async {
      final rig = Rig()
        ..detect = const AghDetect(installed: true, running: false);
      await openRig(t, rig);
      expect(
        t.widget<Text>(key('agh_discovery_error_view')).data,
        startsWith('AdGuard Home is installed but not running.'),
      );
      expect(find.text('Service'), findsOneWidget);
      expect(find.text('Start with the router'), findsOneWidget);
      expect(rig.local.calls, isEmpty);
      await t.tap(find.text('Start'));
      await t.pumpAndSettle();
      expect(rig.side.calls, contains('service adguardhome start'));
    });

    testWidgets('auth needed shows the note and Sign in opens the sheet', (
      t,
    ) async {
      final rig = Rig();
      rig.local.statusError = AghError.auth();
      await openRig(t, rig);
      expect(key('agh_auth_required_banner'), findsOneWidget);
      expect(key('agh_general_error_banner'), findsNothing);
      expect(key('agh_discovery_error_view'), findsNothing);
      await t.tap(find.text('Sign in'));
      await t.pumpAndSettle();
      expect(find.text('Sign in to AdGuard Home'), findsOneWidget);
    });
  });

  group('banners', () {
    Future<Rig> withData(WidgetTester t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(key('agh_general_error_banner'), findsNothing);
      return rig;
    }

    testWidgets('something else answers', (t) async {
      final rig = await withData(t);
      rig.local.statusError = const AghError(
        AghErrorKind.notAdGuard,
        'Something else answers on that port, not AdGuard Home.',
      );
      await rig.refresh(t);
      expect(
        find.text('Something else answers on that port, not AdGuard Home.'),
        findsOneWidget,
      );
      expect(key('agh_protection_toggle_switch'), findsOneWidget);
    });

    testWidgets('not answering', (t) async {
      final rig = await withData(t);
      rig.local.statusError = const AghError(
        AghErrorKind.busy,
        "AdGuard Home isn't answering.",
      );
      await rig.refresh(t);
      expect(
        find.text("AdGuard Home isn't answering. Pull down to try again."),
        findsOneWidget,
      );
    });

    testWidgets('numbers failed while the status worked', (t) async {
      final rig = await withData(t);
      rig.local.statsError = const AghError(AghErrorKind.timeout, 'slow');
      await rig.refresh(t);
      expect(
        find.text("Some numbers couldn't be read this time."),
        findsOneWidget,
      );
      expect(key('agh_general_error_banner'), findsOneWidget);
      expect(
        find.text('1,200 lookups, 300 blocked, 15 ms each'),
        findsOneWidget,
      );
    });

    testWidgets('unexpected failure shows its message, once', (t) async {
      final rig = await withData(t);
      rig.local.statusError = const AghError(AghErrorKind.http, 'boom', 500);
      await rig.refresh(t);
      expect(find.text('Unexpected refresh failure: boom'), findsOneWidget);
      expect(key('agh_general_error_banner'), findsOneWidget);
    });

    testWidgets('auth wins over an error text', (t) async {
      final rig = await withData(t);
      rig.local.statusError = AghError.auth();
      await rig.refresh(t);
      expect(key('agh_auth_required_banner'), findsOneWidget);
      expect(key('agh_general_error_banner'), findsNothing);
    });

    testWidgets('a missing stats reading shows its text neutrally', (t) async {
      final rig = Rig();
      rig.local.statsError = const AghError(AghErrorKind.http, 'no stats', 500);
      await openRig(t, rig);
      expect(find.text('no stats'), findsOneWidget);
      expect(find.text('Lookups'), findsNothing);
    });
  });

  group('state line and protection', () {
    testWidgets('enabled with lookups', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(
        find.text('Blocking ads and trackers. 25% of lookups were blocked.'),
        findsOneWidget,
      );
      expect(find.text('Turn off to pause it'), findsOneWidget);
      expect(
        t.widget<Switch>(switchOf('agh_protection_toggle_switch')).value,
        isTrue,
      );
    });

    testWidgets('enabled without lookups', (t) async {
      final rig = Rig();
      rig.local.statsValue = aghStats(queries: 0, blocked: 0);
      await openRig(t, rig);
      expect(
        find.text('Blocking ads and trackers on every device.'),
        findsOneWidget,
      );
    });

    testWidgets('disabled', (t) async {
      final rig = Rig();
      rig.local.statusValue = aghStatus(protection: AghProtection.disabled);
      await openRig(t, rig);
      expect(find.text('Ad blocking is off.'), findsOneWidget);
      expect(find.text('Turn off to pause it'), findsNothing);
      expect(
        t.widget<Switch>(switchOf('agh_protection_toggle_switch')).value,
        isFalse,
      );
    });

    testWidgets('stopped service: no switch', (t) async {
      final rig = Rig();
      rig.local.statusValue = aghStatus(running: false);
      await openRig(t, rig);
      expect(
        find.text('AdGuard Home is stopped, so nothing is blocked.'),
        findsOneWidget,
      );
      expect(key('agh_protection_toggle_switch'), findsNothing);
    });

    testWidgets('paused counts whole minutes up and ticks without a call', (
      t,
    ) async {
      final rig = Rig()..addExternal();
      rig.external('ext_1').statusValue = aghStatus(
        protection: AghProtection.paused,
        pausedUntil: DateTime.now().add(
          const Duration(minutes: 4, seconds: 30),
        ),
      );
      await openRig(t, rig);
      expect(
        find.text('Paused. Blocking starts again in 5 min.'),
        findsOneWidget,
      );
      final seen = rig.external('ext_1').calls.length;
      final minute = rig.timers.all.where(
        (x) => x.active && x.after == const Duration(minutes: 1),
      );
      expect(minute, hasLength(1));
      final due = rig.timers.all.firstWhere(
        (x) => x.active && x.after == const Duration(minutes: 1),
      );
      due.active = false;
      due.run();
      await t.pump();
      expect(rig.external('ext_1').calls.length, seen);
      expect(
        rig.timers.all.where(
          (x) => x.active && x.after == const Duration(minutes: 1),
        ),
        hasLength(1),
      );
    });

    testWidgets('when the pause is over the screen reads once more', (t) async {
      final rig = Rig()..addExternal();
      final api = rig.external('ext_1');
      api.statusValue = aghStatus(
        protection: AghProtection.paused,
        pausedUntil: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      await openRig(t, rig);
      final before = api.count('status');
      api.statusValue = aghStatus();
      final due = rig.timers.all.firstWhere(
        (x) => x.active && x.after == const Duration(minutes: 1),
      );
      due.active = false;
      due.run();
      await t.pumpAndSettle();
      expect(api.count('status'), before + 1);
      expect(find.textContaining('Blocking ads and trackers.'), findsOneWidget);
    });

    testWidgets('turning it off asks how long and sends the pause', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      await t.tap(key('agh_protection_toggle_switch'));
      await t.pumpAndSettle();
      expect(find.text('Pause ad blocking'), findsOneWidget);
      await t.tap(key('agh_pause_30m_option'));
      await t.pumpAndSettle();
      expect(rig.local.calls, contains('protection false 30'));
      expect(find.text('Ad blocking is off.'), findsOneWidget);
    });

    testWidgets('cancelling the pause sheet changes nothing', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      await t.tap(key('agh_protection_toggle_switch'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(rig.local.calls.where((c) => c.startsWith('protection')), isEmpty);
    });

    testWidgets('turning it on sends enable', (t) async {
      final rig = Rig();
      rig.local.statusValue = aghStatus(protection: AghProtection.disabled);
      await openRig(t, rig);
      await t.tap(key('agh_protection_toggle_switch'));
      await t.pumpAndSettle();
      expect(rig.local.calls, contains('protection true null'));
      expect(find.textContaining('Blocking ads and trackers.'), findsOneWidget);
    });

    testWidgets('a refused write shows the banner', (t) async {
      final rig = Rig();
      rig.local.statusValue = aghStatus(protection: AghProtection.disabled);
      rig.local.writeError = const AghError(AghErrorKind.http, 'no', 500);
      await openRig(t, rig);
      await t.tap(key('agh_protection_toggle_switch'));
      await t.pumpAndSettle();
      expect(find.text("Couldn't turn protection on or off"), findsOneWidget);
    });

    testWidgets('a thrown write shows its message', (t) async {
      final rig = Rig();
      rig.local.statusValue = aghStatus(protection: AghProtection.disabled);
      rig.local.writeError = StateError('x');
      await openRig(t, rig);
      await t.tap(key('agh_protection_toggle_switch'));
      await t.pumpAndSettle();
      expect(
        find.text('Protection mutation error: Bad state: x'),
        findsOneWidget,
      );
    });

    testWidgets('the demo toggles stay for the screen life', (t) async {
      final rig = Rig(demo: true);
      await openRig(t, rig);
      await t.tap(key('agh_protection_toggle_switch'));
      await t.pumpAndSettle();
      await t.tap(key('agh_pause_off_option'));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.text('Ad blocking is off.'), findsOneWidget);
    });
  });

  group('lookups', () {
    testWidgets('line formats and the period sheet', (t) async {
      final rig = Rig();
      rig.local.statsValue = aghStats(queries: 12345, blocked: 2500);
      await openRig(t, rig);
      expect(
        find.text('12k lookups, 2,500 blocked, 15 ms each'),
        findsOneWidget,
      );
      expect(find.text('All'), findsOneWidget);
      await t.tap(key('agh_stats_period_button'));
      await t.pumpAndSettle();
      for (final label in [
        'Last 24 hours',
        'Last 7 days',
        'Last 30 days',
        'Everything kept',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byIcon(LucideIcons.check), findsOneWidget);
      await t.tap(find.text('Last 7 days'));
      await t.pumpAndSettle();
      expect(find.text('7 days'), findsOneWidget);
      expect(rig.local.periods.last, AghPeriod.week);
      expect(find.text('Everything kept'), findsNothing);
    });

    testWidgets('Most blocked opens the Blocked tab', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(find.text('ads.google.com, tracker.example'), findsOneWidget);
      await t.tap(key('agh_top_blocked_view_all_button'));
      await t.pumpAndSettle();
      expect(key('agh_top_lists_bottom_sheet'), findsOneWidget);
      expect(find.text('ads.google.com'), findsOneWidget);
      expect(find.text('google.com'), findsNothing);
    });

    testWidgets('Busiest devices opens the Devices tab', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(find.text('192.168.1.100, 192.168.1.105'), findsOneWidget);
      await t.tap(find.text('Busiest devices'));
      await t.pumpAndSettle();
      expect(find.text('192.168.1.100'), findsOneWidget);
      expect(find.text('ads.google.com'), findsNothing);
    });

    testWidgets('empty top lists hide their rows', (t) async {
      final rig = Rig();
      rig.local.statsValue = const AghStats(
        queries: 1,
        blocked: 0,
        avgMs: 0,
        topQueried: [],
        topBlocked: [],
        topClients: [],
      );
      await openRig(t, rig);
      expect(key('agh_top_blocked_view_all_button'), findsNothing);
      expect(find.text('Busiest devices'), findsNothing);
    });
  });

  group('what it blocks', () {
    testWidgets('block lists and rules subtitles', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(find.text('1 on, 6 rules'), findsOneWidget);
      expect(find.text('1 rules'), findsOneWidget);
    });

    testWidgets('no rules and no filtering reading', (t) async {
      final rig = Rig();
      rig.local.filteringValue = null;
      rig.local.filterError = const AghError(AghErrorKind.timeout, 'slow');
      await openRig(t, rig);
      expect(find.text('slow'), findsOneWidget);
      expect(find.text('Block or allow single sites'), findsOneWidget);
    });

    testWidgets('block lists wait with Reading… until they come', (t) async {
      final rig = Rig();
      rig.local.filterError = const AghError(AghErrorKind.timeout, 'slow');
      rig.local.filteringValue = null;
      await openRig(t, rig);
      expect(find.text('Reading…'), findsNothing);
      expect(find.text('slow'), findsOneWidget);
    });

    testWidgets('filtering is read once, then only after a pull', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(rig.local.count('filtering'), 1);
      await rig.refresh(t);
      await rig.refresh(t);
      expect(rig.local.count('filtering'), 3);
    });
  });

  group('router and service', () {
    const dnsmasq = {
      '.type': 'dnsmasq',
      '.name': 'cfg01',
      'port': '5353',
      'server': ['1.1.1.1'],
    };

    testWidgets('forwarded: every device uses it, revert row shown', (t) async {
      final rig = Rig()
        ..detect = const AghDetect(
          installed: true,
          running: true,
          dhcp: [dnsmasq],
        );
      await openRig(t, rig);
      expect(find.text('Every device uses it'), findsOneWidget);
      expect(
        find.text('The router sends all lookups to AdGuard Home'),
        findsOneWidget,
      );
      expect(key('agh_revert_router_dns_btn'), findsOneWidget);
    });

    testWidgets('port conflict is never forwarded and has no revert row', (
      t,
    ) async {
      final rig = Rig()
        ..detect = const AghDetect(
          installed: true,
          running: true,
          dhcp: [
            {'.type': 'dnsmasq', '.name': 'cfg01', 'port': '53'},
          ],
        );
      await openRig(t, rig);
      expect(find.text('Point the router at it'), findsOneWidget);
      expect(find.text('Some devices may skip AdGuard Home'), findsOneWidget);
      expect(key('agh_revert_router_dns_btn'), findsNothing);
    });

    testWidgets('no traffic yet is not forwarded, but the rule can be undone', (
      t,
    ) async {
      final rig = Rig()
        ..detect = const AghDetect(
          installed: true,
          running: true,
          dhcp: [
            {
              '.type': 'dnsmasq',
              '.name': 'cfg01',
              'port': '5353',
              'server': ['127.0.0.1#53'],
            },
          ],
        );
      rig.local.statsValue = const AghStats(
        queries: 0,
        blocked: 0,
        avgMs: 0,
        topQueried: [],
        topBlocked: [],
        topClients: [],
      );
      await openRig(t, rig);
      expect(find.text('Point the router at it'), findsOneWidget);
      expect(key('agh_revert_router_dns_btn'), findsOneWidget);
    });

    testWidgets('external instances never show router or service rows', (
      t,
    ) async {
      final rig = Rig()..addExternal();
      await openRig(t, rig);
      expect(key('agh_configure_router_dns_btn'), findsNothing);
      expect(find.text('Router'), findsNothing);
      expect(find.text('Service'), findsNothing);
      expect(find.text('Start with the router'), findsNothing);
      expect(key('agh_external_topology_disclaimer'), findsOneWidget);
    });

    testWidgets('service line with version and memory', (t) async {
      final rig = Rig();
      rig.side.factsValue = const RouterFacts(
        service: AghService(
          name: 'adguardhome',
          enabled: true,
          manageable: true,
        ),
        memoryMb: 5.4,
      );
      await openRig(t, rig);
      expect(find.text('Running, v0.107.52, 5 MB memory'), findsOneWidget);
    });

    testWidgets('service line without a memory figure', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(find.text('Running, v0.107.52'), findsOneWidget);
    });

    testWidgets('running: autostart switch, Restart and Stop', (t) async {
      final rig = Rig();
      rig.side.factsValue = const RouterFacts(
        service: AghService(
          name: 'adguardhome',
          enabled: true,
          manageable: true,
        ),
      );
      await openRig(t, rig);
      expect(find.text('Restart'), findsOneWidget);
      expect(key('agh_service_stop_button'), findsOneWidget);
      expect(find.text('Start'), findsNothing);
      await t.tap(find.text('Restart'));
      await t.pumpAndSettle();
      expect(rig.side.calls, contains('service adguardhome restart'));
      await t.tap(key('agh_service_stop_button'));
      await t.pumpAndSettle();
      expect(rig.side.calls, contains('service adguardhome stop'));
      await t.tap(find.text('Start with the router'));
      await t.pumpAndSettle();
      expect(rig.side.calls, contains('service adguardhome disable'));
    });

    testWidgets('stopped status shows Start only', (t) async {
      final rig = Rig();
      rig.local.statusValue = aghStatus(running: false);
      await openRig(t, rig);
      expect(find.text('Stopped, v0.107.52'), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('Restart'), findsNothing);
      expect(key('agh_service_stop_button'), findsNothing);
    });

    testWidgets('a service that is not manageable shows no rows', (t) async {
      final rig = Rig();
      rig.side.factsValue = const RouterFacts(
        service: AghService(
          name: 'adguardhome',
          enabled: null,
          manageable: false,
        ),
      );
      await openRig(t, rig);
      expect(find.text('Start with the router'), findsNothing);
      expect(find.text('Restart'), findsNothing);
      expect(find.text('Running, v0.107.52'), findsOneWidget);
    });

    testWidgets('a refused action shows the banner', (t) async {
      final rig = Rig();
      rig.side.serviceOk = false;
      await openRig(t, rig);
      await t.tap(find.text('Restart'));
      await t.pumpAndSettle();
      expect(find.text("Couldn't restart AdGuard Home"), findsOneWidget);
      expect(key('agh_service_error_banner'), findsOneWidget);
    });

    testWidgets('a thrown action shows its message', (t) async {
      final rig = Rig();
      rig.side.serviceError = StateError('boom');
      await openRig(t, rig);
      await t.tap(key('agh_service_stop_button'));
      await t.pumpAndSettle();
      expect(
        find.text('Service action stop error: Bad state: boom'),
        findsOneWidget,
      );
    });
  });

  group('more', () {
    testWidgets('update the numbers has exactly the five options', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(find.text('Update the numbers'), findsOneWidget);
      await t.tap(
        find.byWidgetPredicate((w) => w is DropdownButtonFormField),
        warnIfMissed: false,
      );
      await t.pumpAndSettle();
      final items = t.widgetList<DropdownMenuItem<Object?>>(
        find.byWidgetPredicate((w) => w is DropdownMenuItem),
      );
      expect(
        [
          for (final item in items.toList().sublist(items.length - 4))
            ((item.child as Text).data),
        ],
        [
          'Every 5 seconds',
          'Every 10 seconds',
          'Every 30 seconds',
          'Only when I pull down',
        ],
      );
      expect(find.textContaining('60'), findsNothing);
    });

    testWidgets('choosing pull-down stops the polling timer', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(
        rig.timers.all.where(
          (x) => x.active && x.after == const Duration(seconds: 10),
        ),
        isNotEmpty,
      );
      await t.tap(
        find.byWidgetPredicate((w) => w is DropdownButtonFormField),
        warnIfMissed: false,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Only when I pull down').last);
      await t.pumpAndSettle();
      expect(
        rig.timers.all.where(
          (x) => x.active && x.after == const Duration(seconds: 10),
        ),
        isEmpty,
      );
      final calls = rig.local.count('status');
      await rig.refresh(t);
      expect(rig.local.count('status'), calls + 1);
    });

    testWidgets('use one on another device: only with one local profile', (
      t,
    ) async {
      final rig = Rig();
      await openRig(t, rig);
      expect(key('agh_add_external_profile_button'), findsOneWidget);
      expect(key('agh_profile_selector_button'), findsNothing);
    });

    testWidgets(
      'with another profile the add row goes and the selector shows',
      (t) async {
        final rig = Rig()..addExternal(active: false);
        await openRig(t, rig);
        expect(key('agh_add_external_profile_button'), findsNothing);
        expect(key('agh_profile_selector_button'), findsOneWidget);
        expect(find.text('Router (192.168.1.1)'), findsOneWidget);
      },
    );

    testWidgets('pull to refresh reads again', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      final before = rig.local.count('status');
      await t
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await t.pumpAndSettle();
      expect(rig.local.count('status'), before + 1);
    });
  });

  group('instance sheet', () {
    testWidgets('rows, check mark and subtitles', (t) async {
      final rig = Rig()..addExternal();
      await openRig(t, rig);
      expect(find.text('Pi'), findsOneWidget);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      expect(find.text('Which AdGuard Home'), findsOneWidget);
      expect(key('agh_profile_item_local_r1'), findsOneWidget);
      expect(find.text('On this router'), findsOneWidget);
      expect(find.text('10.0.0.9:3000'), findsOneWidget);
      expect(
        find.descendant(
          of: key('agh_profile_item_ext_1'),
          matching: find.byIcon(LucideIcons.check),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('agh_profile_item_local_r1'),
          matching: find.byIcon(LucideIcons.check),
        ),
        findsNothing,
      );
      expect(find.text('Edit Pi'), findsOneWidget);
      expect(find.text('Remove Pi'), findsOneWidget);
      expect(key('agh_add_external_profile_button'), findsOneWidget);
    });

    testWidgets('picking the local one switches and saves the choice', (
      t,
    ) async {
      final rig = Rig()..addExternal();
      await openRig(t, rig);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      await t.tap(key('agh_profile_item_local_r1'));
      await t.pumpAndSettle();
      expect(rig.kv.values['agh_active_profile_r1'], 'local_r1');
      expect(find.text('Router (192.168.1.1)'), findsOneWidget);
      expect(find.text('Pi'), findsNothing);
    });

    testWidgets('the local row has no edit or remove', (t) async {
      final rig = Rig()..addExternal(active: false);
      await openRig(t, rig);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      expect(key('agh_edit_active_profile_button'), findsNothing);
      expect(key('agh_delete_active_profile_button'), findsNothing);
    });

    testWidgets('remove asks first and cancel keeps it', (t) async {
      final rig = Rig()..addExternal();
      await openRig(t, rig);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      await t.tap(key('agh_delete_active_profile_button'));
      await t.pumpAndSettle();
      expect(find.text('Remove Pi?'), findsOneWidget);
      expect(
        find.text('Keystone forgets this AdGuard Home and its password.'),
        findsOneWidget,
      );
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(rig.kv.values[AghStore.profilesKey], contains('ext_1'));
      expect(find.text('Pi'), findsOneWidget);
    });

    testWidgets('remove forgets the profile and its sign-in', (t) async {
      final rig = Rig()..addExternal();
      rig.kv.values['agh_creds_ext_1'] = '{"username":"u","password":"p"}';
      await openRig(t, rig);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      await t.tap(key('agh_delete_active_profile_button'));
      await t.pumpAndSettle();
      await t.tap(find.text('Remove'));
      await t.pumpAndSettle();
      expect(rig.kv.values[AghStore.profilesKey], isNot(contains('ext_1')));
      expect(rig.kv.values.containsKey('agh_creds_ext_1'), isFalse);
      expect(rig.kv.values.containsKey('agh_active_profile_r1'), isFalse);
      expect(find.text('Router (192.168.1.1)'), findsNothing);
      expect(key('agh_protection_toggle_switch'), findsOneWidget);
    });

    testWidgets('a failed remove says so', (t) async {
      final rig = Rig()..addExternal();
      await openRig(t, rig);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      await t.tap(key('agh_delete_active_profile_button'));
      await t.pumpAndSettle();
      rig.kv.failing = true;
      await t.tap(find.text('Remove'));
      await t.pumpAndSettle();
      expect(find.text("Couldn't remove it. Try again."), findsOneWidget);
    });

    testWidgets('edit opens the form with the profile', (t) async {
      final rig = Rig()..addExternal();
      await openRig(t, rig);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      await t.tap(key('agh_edit_active_profile_button'));
      await t.pumpAndSettle();
      expect(find.text('Edit this AdGuard Home'), findsOneWidget);
      expect(find.text('10.0.0.9'), findsOneWidget);
    });
  });

  group('browser link', () {
    late Launches launches;

    setUp(() => launches = Launches()..install());

    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            null,
          ),
    );

    testWidgets('local IPv4 with the status http port', (t) async {
      final rig = Rig(routerHost: '192.168.1.1');
      rig.local.statusValue = aghStatus(httpPort: 8080);
      await openRig(t, rig);
      await t.tap(key('agh_appbar_web_ui_button'));
      await t.pumpAndSettle();
      expect(launches.urls, ['http://192.168.1.1:8080']);
    });

    testWidgets('local IPv6 is bracketed', (t) async {
      final rig = Rig(routerHost: '[fe80::1]');
      await openRig(t, rig);
      await t.tap(key('agh_appbar_web_ui_button'));
      await t.pumpAndSettle();
      expect(launches.urls, ['http://[fe80::1]:3000']);
    });

    testWidgets('the scheme the client used', (t) async {
      final rig = Rig();
      rig.apis['local_r1'] = FakeApi(https: true);
      await openRig(t, rig);
      await t.tap(key('agh_appbar_web_ui_button'));
      await t.pumpAndSettle();
      expect(launches.urls, ['https://192.168.1.1:3000']);
    });

    testWidgets('external with its own scheme, host and port', (t) async {
      final rig = Rig()..addExternal(host: '10.0.0.9', port: 3443, https: true);
      rig.apis['ext_1'] = FakeApi(https: true);
      await openRig(t, rig);
      await t.tap(key('agh_appbar_web_ui_button'));
      await t.pumpAndSettle();
      expect(launches.urls, ['https://10.0.0.9:3443']);
    });

    testWidgets('the demo opens nothing and says so', (t) async {
      final rig = Rig(demo: true);
      await openRig(t, rig);
      await t.tap(key('agh_appbar_web_ui_button'));
      await t.pumpAndSettle();
      expect(launches.urls, isEmpty);
      expect(
        find.text('The demo has no AdGuard Home page to open.'),
        findsOneWidget,
      );
    });
  });

  group('demo', () {
    testWidgets('shows the fixed reviewer data', (t) async {
      final rig = Rig(demo: true);
      await openRig(t, rig);
      expect(
        find.text('35k lookups, 5,219 blocked, 15 ms each'),
        findsOneWidget,
      );
      expect(find.text('2 on, 78k rules'), findsOneWidget);
      expect(find.text('3 rules'), findsOneWidget);
      expect(find.text('Running, v0.107.52, 5 MB memory'), findsOneWidget);
      expect(
        find.text('ads.google.com, analytics.facebook.com'),
        findsOneWidget,
      );
    });
  });

  group('visibility', () {
    testWidgets('polling stops while a page covers the screen', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      final c = rig.container(t);
      expect(c.read(visibleProvider), contains(aghScreen));
      expect(rig.timers.live, isNotNull);

      t
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await t.pumpAndSettle();
      expect(c.read(visibleProvider), isNot(contains(aghScreen)));
      expect(rig.timers.live, isNull);

      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pumpAndSettle();
      expect(c.read(visibleProvider), contains(aghScreen));
      expect(rig.timers.live, isNotNull);
    });

    testWidgets('the block lists page keeps the polling alive', (t) async {
      final rig = Rig();
      await openRig(t, rig);
      await t.tap(key('agh_filtering_card'));
      await t.pumpAndSettle();
      expect(key('agh_filter_lists_dialog'), findsOneWidget);
      expect(rig.container(t).read(visibleProvider), contains(aghScreen));
      expect(rig.timers.live, isNotNull);
    });
  });
}
