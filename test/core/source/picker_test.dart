import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/source/agent_source.dart';
import 'package:keystone/core/source/picker.dart';
import 'package:keystone/core/source/rpcd/rpcd_source.dart';
import 'package:keystone/core/source/source.dart';

import 'rpcd/fixture_ubus.dart';

Reply<T> _reply<T>(Origin origin) => Reply<T>(
  data: null,
  same: true,
  rev: null,
  up: null,
  errors: const {},
  origin: origin,
  at: DateTime.utc(2026),
);

Info _info(List<int> api, List<String> methods) => Info.fromJson({
  'api': api,
  'methods': methods,
  'pkg': 'apk',
  'firewall': 'fw4',
  'modem': 'qmodem',
  'modems': [
    {'id': 'm1', 'label': 'M1'},
  ],
  'ubus': <String>[],
  'configs': <String>[],
  'bins': <String>[],
});

class FakeAgent extends AgentSource {
  FakeAgent() : super(_session());

  Object? Function(String method) behave = (_) => null;
  Future<void> Function()? infoGate;
  Info infoValue = _info([1], ['home', 'devices', 'modem', 'router']);
  final List<String> calls = <String>[];

  static Session _session() {
    final guard = TlsGuard(PinStore(MemoryKeyValueStore()));
    return Session(
      target: const RouterTarget(
        id: 'r',
        host: '127.0.0.1',
        username: 'root',
        password: 'x',
        https: false,
      ),
      login: Login(guard: guard),
      guard: guard,
    );
  }

  Future<Reply<T>> _go<T>(String method) async {
    calls.add(method);
    final outcome = behave(method);
    if (outcome is CoreError) throw outcome;
    return _reply<T>(Origin.agent);
  }

  @override
  Future<Reply<Info>> info() async {
    calls.add('info');
    await infoGate?.call();
    final outcome = behave('info');
    if (outcome is CoreError) throw outcome;
    return Reply<Info>(
      data: infoValue,
      same: false,
      rev: null,
      up: null,
      errors: const {},
      origin: Origin.agent,
      at: DateTime.utc(2026),
    );
  }

  @override
  Future<Reply<Home>> home({String? rev}) => _go('home');

  @override
  Future<Reply<DevicesData>> devices({bool offline = false, String? rev}) =>
      _go('devices');

  @override
  Future<Reply<Modem>> modem({String? id, bool full = false, String? rev}) =>
      _go('modem');

  @override
  Future<Reply<RouterStatus>> router({String? rev}) => _go('router');
}

class FakeRpcd extends RpcdSource {
  FakeRpcd() : super(FixtureUbus());

  final List<String> calls = <String>[];
  Map<String, SectionError> infoErrors = const {};
  Info? lastCaps;

  @override
  Future<Reply<Info>> info() async {
    calls.add('info');
    return Reply<Info>(
      data: _info([], []),
      same: false,
      rev: 'r',
      up: null,
      errors: infoErrors,
      origin: Origin.rpcd,
      at: DateTime.utc(2026),
    );
  }

  @override
  Future<Reply<Home>> home({String? rev, Info? caps}) async {
    calls.add('home');
    lastCaps = caps;
    return _reply<Home>(Origin.rpcd);
  }

  @override
  Future<Reply<DevicesData>> devices({
    bool offline = false,
    String? rev,
  }) async {
    calls.add('devices');
    return _reply<DevicesData>(Origin.rpcd);
  }

  @override
  Future<Reply<Modem>> modem({
    String? id,
    bool full = false,
    String? rev,
    Info? caps,
  }) async {
    calls.add('modem');
    lastCaps = caps;
    return _reply<Modem>(Origin.rpcd);
  }

  @override
  Future<Reply<RouterStatus>> router({String? rev, Info? caps}) async {
    calls.add('router');
    return _reply<RouterStatus>(Origin.rpcd);
  }
}

CoreError _status(int n) => CoreError.fromUbusStatus(n);

void main() {
  late FakeAgent agent;
  late FakeRpcd rpcd;
  late SourcePicker picker;
  var built = 0;

  setUp(() {
    agent = FakeAgent();
    rpcd = FakeRpcd();
    built = 0;
    picker = SourcePicker(agent, () {
      built++;
      return rpcd;
    });
  });

  for (final status in [4, 6]) {
    test(
      'status $status on info turns the agent off for the session',
      () async {
        agent.behave = (m) => m == 'info' ? _status(status) : null;
        final reply = await picker.home();
        expect(reply.origin, Origin.rpcd);
        await picker.devices();
        await picker.router();
        expect(agent.calls, ['info']);
        expect(rpcd.calls, ['info', 'home', 'devices', 'router']);
        expect((await picker.info()).origin, Origin.rpcd);
        expect(picker.agentHint, status == 4 ? 'missing' : isNull);
      },
    );
  }

  test('api without level 1 turns the agent off and hints an update', () async {
    agent.infoValue = _info([2], ['home']);
    final reply = await picker.home();
    expect(reply.origin, Origin.rpcd);
    expect(picker.agentHint, 'update');
    expect(agent.calls, ['info']);
  });

  test('agent answers the methods it lists', () async {
    final reply = await picker.home();
    expect(reply.origin, Origin.agent);
    expect(picker.caps, isNotNull);
    expect(picker.agentHint, isNull);
    expect((await picker.info()).origin, Origin.agent);
    expect(agent.calls, ['info', 'home']);
    expect(rpcd.calls, isEmpty);
  });

  test('a method missing from info.methods goes to rpcd alone', () async {
    expect((await picker.home()).origin, Origin.agent);
    expect((await picker.wifi().then((r) => r.origin)), Origin.rpcd);
  });

  for (final failure in <(String, CoreError)>[
    ('status 3', CoreError.methodMissing()),
    ('status 7', CoreError.timeout()),
    ('internal', CoreError.agent(AgentErrorCode.internal, 'x')),
  ]) {
    test(
      '${failure.$1} on a call is answered by rpcd, then agent again',
      () async {
        var fail = true;
        agent.behave = (m) => m == 'home' && fail ? failure.$2 : null;
        expect((await picker.home()).origin, Origin.rpcd);
        fail = false;
        expect((await picker.home()).origin, Origin.agent);
        expect(agent.calls.where((c) => c == 'info').length, 1);
      },
    );
  }

  test('status 4 on a later call re-probes and answers with rpcd', () async {
    var gone = false;
    agent.behave = (m) => m == 'home' && gone ? _status(4) : null;
    expect((await picker.home()).origin, Origin.agent);
    gone = true;
    expect((await picker.home()).origin, Origin.rpcd);
    expect(picker.caps, isNull);
    gone = false;
    expect((await picker.devices()).origin, Origin.agent);
    expect(agent.calls.where((c) => c == 'info').length, 2);
  });

  test('bad_param from the agent is passed through', () async {
    agent.behave = (m) =>
        m == 'home' ? CoreError.agent(AgentErrorCode.badParam, 'no') : null;
    await expectLater(
      picker.home(),
      throwsA(
        isA<CoreError>().having(
          (e) => e.agentCode,
          'code',
          AgentErrorCode.badParam,
        ),
      ),
    );
    expect(rpcd.calls, isEmpty);
  });

  test('not_found with an agent code is passed through', () async {
    agent.behave = (m) => m == 'devices'
        ? CoreError.notFound(agentCode: AgentErrorCode.notFound)
        : null;
    await expectLater(picker.devices(), throwsA(isA<CoreError>()));
    expect(rpcd.calls, isEmpty);
    expect(agent.calls.where((c) => c == 'info').length, 1);
  });

  test('reset clears state and drops the rpcd instance', () async {
    await picker.home();
    expect(built, 0);
    agent.behave = (m) => m == 'info' ? _status(4) : null;
    picker.reset();
    expect(picker.caps, isNull);
    await picker.home();
    expect(built, 1);
    picker.reset();
    await picker.home();
    expect(built, 2);
    expect(agent.calls.where((c) => c == 'info').length, 3);
  });

  test('concurrent first calls share one probe', () async {
    final gate = Future<void>.delayed(const Duration(milliseconds: 20));
    agent.infoGate = () => gate;
    final results = await Future.wait([
      picker.home(),
      picker.devices(),
      picker.info(),
    ]);
    expect(results.length, 3);
    expect(agent.calls.where((c) => c == 'info').length, 1);
  });

  test('rpcd modem and home get the cached caps', () async {
    agent.behave = (m) => m == 'info' ? _status(4) : null;
    await picker.modem();
    expect(rpcd.lastCaps, isNotNull);
    await picker.home();
    expect(rpcd.lastCaps, same(picker.caps));
  });

  for (final failure in <(String, CoreError)>[
    ('timeout', CoreError.timeout()),
    ('internal', CoreError.agent(AgentErrorCode.internal, 'x')),
    ('status 3', CoreError.methodMissing()),
  ]) {
    test(
      '${failure.$1} on the probe answers from rpcd and probes again',
      () async {
        var fail = true;
        agent.behave = (m) => m == 'info' && fail ? failure.$2 : null;
        expect((await picker.home()).origin, Origin.rpcd);
        expect(picker.caps, isNull);
        fail = false;
        expect((await picker.home()).origin, Origin.agent);
        expect(agent.calls.where((c) => c == 'info').length, 2);
      },
    );
  }

  test(
    'a modem section error on the rpcd info is not cached in caps',
    () async {
      agent.behave = (m) => m == 'info' ? _status(4) : null;
      rpcd.infoErrors = {'modem': SectionError.timeout};
      await picker.home();
      expect(picker.caps, isNull);
      expect(rpcd.lastCaps, isNull);
      rpcd.infoErrors = const {};
      await picker.info();
      await picker.home();
      expect(rpcd.calls.where((c) => c == 'info').length, 2);
    },
  );

  test('reset during a pending probe drops its result', () async {
    final gate = Completer<void>();
    agent.infoGate = () => gate.future;
    final pending = picker.home();
    await Future<void>.delayed(Duration.zero);
    picker.reset();
    gate.complete();
    await pending;
    expect(picker.caps, isNull);
    agent.infoGate = null;
    expect((await picker.devices()).origin, Origin.agent);
    expect(picker.caps, isNotNull);
  });

  test('an rpcd info with a timeout section is not cached', () async {
    agent.behave = (m) => m == 'info' ? _status(4) : null;
    rpcd.infoErrors = {'pkg': SectionError.timeout};
    await picker.home();
    expect(picker.caps, isNull);
    rpcd.infoErrors = const {};
    await picker.home();
    expect(rpcd.calls.where((c) => c == 'info').length, 2);
    expect(picker.caps, isNotNull);
  });

  test('an rpcd info with only a denied section is cached', () async {
    agent.behave = (m) => m == 'info' ? _status(4) : null;
    rpcd.infoErrors = {'modem': SectionError.denied};
    await picker.home();
    expect(picker.caps, isNotNull);
    await picker.home();
    expect(rpcd.calls.where((c) => c == 'info').length, 1);
  });
}
