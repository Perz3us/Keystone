import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/source/agent_source.dart';
import 'package:keystone/core/source/source.dart';

import '../support/fake_router.dart';

Map<String, Object?> fixture(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  return (jsonDecode(text) as Map).cast<String, Object?>();
}

void main() {
  late FakeRouter fake;
  late Session session;
  late AgentSource source;
  FakeResponse Function(FakeRequest) reply = (_) => ubusStatus(4);

  setUp(() async {
    reply = (_) => ubusStatus(4);
    fake = await FakeRouter.start(
      handler: (request) {
        final params = request.rpc;
        if (params[1] == 'session' && params[2] == 'login') {
          return ubusOk({'ubus_rpc_session': 'tok'});
        }
        return reply(request);
      },
    );
    final guard = TlsGuard(PinStore(MemoryKeyValueStore()));
    session = Session(
      target: RouterTarget(
        id: 'r',
        host: fake.host,
        username: 'root',
        password: 'pw',
        https: false,
      ),
      login: Login(guard: guard),
      guard: guard,
    );
    await session.signIn();
    source = AgentSource(session, clock: () => DateTime.utc(2026, 1, 2));
  });

  tearDown(() async {
    session.close();
    await fake.close();
  });

  void serve(String name) => reply = (_) => ubusOk(fixture(name));

  FakeRequest lastCall() => fake.requests.last;

  Map<String, Object?> sentParams() =>
      (lastCall().rpc[3] as Map).cast<String, Object?>();

  test('home reply carries data, rev, up and origin', () async {
    serve('home');
    final r = await source.home();
    expect(r.data, isA<Home>());
    expect(r.same, false);
    expect(r.rev, 'a1b2c3d4');
    expect(r.up, 12.34);
    expect(r.origin, Origin.agent);
    expect(r.at, DateTime.utc(2026, 1, 2));
  });

  test('same reply has no data', () async {
    serve('same');
    final r = await source.home(rev: 'a1b2c3d4');
    expect(r.same, true);
    expect(r.data, isNull);
    expect(r.rev, 'a1b2c3d4');
    expect(r.up, 12.34);
  });

  test('section errors reach the reply', () async {
    serve('success_errors');
    final r = await source.home();
    expect(r.errors['modem'], SectionError.timeout);
    expect(r.errors['plan'], SectionError.badData);
    expect(r.data, isNotNull);
  });

  test('agent not_found becomes notFound', () async {
    serve('failure');
    try {
      await source.device('aa:bb');
      fail('should throw');
    } on CoreError catch (error) {
      expect(error.kind, CoreErrorKind.notFound);
      expect(error.agentMessage, 'No such device');
      expect(error.agentCode, AgentErrorCode.notFound);
    }
  });

  test('other agent errors keep code and message', () async {
    reply = (_) => ubusOk({
      'v': 1,
      'error': {'code': 'bad_param', 'message': 'bad id'},
    });
    try {
      await source.wifiKey('x');
      fail('should throw');
    } on CoreError catch (error) {
      expect(error.kind, CoreErrorKind.agent);
      expect(error.agentCode, AgentErrorCode.badParam);
      expect(error.message, 'bad id');
    }
  });

  test('an envelope with neither data nor same is badReply', () async {
    reply = (_) => ubusOk({'v': 1, 'rev': 'x'});
    try {
      await source.home();
      fail('should throw');
    } on CoreError catch (error) {
      expect(error.kind, CoreErrorKind.badReply);
    }
  });

  test('ubus status 4 is notFound, with no retry', () async {
    reply = (_) => ubusStatus(4);
    final before = fake.requests.length;
    try {
      await source.home();
      fail('should throw');
    } on CoreError catch (error) {
      expect(error.kind, CoreErrorKind.notFound);
      expect(error.agentCode, isNull);
    }
    expect(fake.requests.length, before + 1);
  });

  group('requests', () {
    void expectCall(String method, Map<String, Object?> params) {
      expect(lastCall().rpc[0], 'tok');
      expect(lastCall().rpc[1], 'keystone.agent');
      expect(lastCall().rpc[2], method);
      expect(sentParams(), params);
    }

    test('info', () async {
      serve('info');
      await source.info();
      expectCall('info', {});
    });

    test('home', () async {
      serve('home');
      await source.home();
      expectCall('home', {});
      await source.home(rev: 'r1');
      expectCall('home', {'rev': 'r1'});
    });

    test('devices', () async {
      serve('devices');
      await source.devices();
      expectCall('devices', {});
      await source.devices(offline: true, rev: 'r');
      expectCall('devices', {'offline': true, 'rev': 'r'});
    });

    test('device', () async {
      serve('device');
      await source.device('aa:bb');
      expectCall('device', {'mac': 'aa:bb'});
      await source.device('aa:bb', rev: 'r');
      expectCall('device', {'mac': 'aa:bb', 'rev': 'r'});
    });

    test('wifi and wifi_key', () async {
      serve('wifi');
      await source.wifi(rev: 'r');
      expectCall('wifi', {'rev': 'r'});
      serve('wifi_key');
      await source.wifiKey('radio0.net0');
      expectCall('wifi_key', {'id': 'radio0.net0'});
    });

    test('modem', () async {
      serve('modem');
      await source.modem();
      expectCall('modem', {});
      await source.modem(id: 'm1', full: true, rev: 'r');
      expectCall('modem', {'id': 'm1', 'full': true, 'rev': 'r'});
    });

    test('router, network', () async {
      serve('router');
      await source.router();
      expectCall('router', {});
      serve('network');
      await source.network(rev: 'r');
      expectCall('network', {'rev': 'r'});
    });

    test('traffic', () async {
      serve('traffic');
      await source.traffic('live');
      expectCall('traffic', {'period': 'live'});
      await source.traffic('day', rev: 'r');
      expectCall('traffic', {'period': 'day', 'rev': 'r'});
    });

    test('module params are merged at the top level', () async {
      serve('module');
      await source.module('firewall', params: {'configs': 'a,b'}, rev: 'r');
      expectCall('module', {'id': 'firewall', 'configs': 'a,b', 'rev': 'r'});
    });

    test('module params cannot override the id', () async {
      serve('module');
      await source.module('firewall', params: {'id': 'other'});
      expectCall('module', {'id': 'firewall'});
    });

    test('diag', () async {
      serve('diag');
      await source.diag('ping', '1.1.1.1', count: 3);
      expectCall('diag', {'tool': 'ping', 'host': '1.1.1.1', 'count': 3});
      await source.diag('ping', '1.1.1.1');
      expectCall('diag', {'tool': 'ping', 'host': '1.1.1.1'});
    });
  });

  group('fixtures parse to the right model', () {
    test('info', () async {
      serve('info');
      expect((await source.info()).data, isA<Info>());
    });
    test('home', () async {
      serve('home');
      expect((await source.home()).data, isA<Home>());
    });
    test('devices', () async {
      serve('devices');
      expect((await source.devices()).data, isA<DevicesData>());
    });
    test('device', () async {
      serve('device');
      expect((await source.device('m')).data, isA<DeviceDetail>());
    });
    test('wifi', () async {
      serve('wifi');
      expect((await source.wifi()).data, isA<WifiData>());
    });
    test('wifi_key', () async {
      serve('wifi_key');
      final data = (await source.wifiKey('x')).data;
      expect(data, isA<WifiKey>());
    });
    test('modem', () async {
      serve('modem');
      expect((await source.modem()).data, isA<Modem>());
    });
    test('router', () async {
      serve('router');
      expect((await source.router()).data, isA<RouterStatus>());
    });
    test('network', () async {
      serve('network');
      expect((await source.network()).data, isA<NetworkData>());
    });
    test('traffic', () async {
      serve('traffic');
      expect((await source.traffic('live')).data, isA<TrafficData>());
    });
    test('module', () async {
      serve('module');
      expect((await source.module('firewall')).data, isA<ModuleData>());
    });
    test('diag', () async {
      serve('diag');
      expect((await source.diag('ping', 'h')).data, isA<DiagResult>());
    });
  });
}
