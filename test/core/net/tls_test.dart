import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/net/transport.dart';
import 'package:keystone/core/routers/kv.dart';

import '../support/fake_router.dart';

class CountingStore extends MemoryKeyValueStore {
  CountingStore([super.initial]);

  int writes = 0;

  @override
  Future<void> write(String key, String value) {
    writes++;
    return super.write(key, value);
  }
}

class FailingReadStore extends MemoryKeyValueStore {
  FailingReadStore([super.initial]);

  @override
  Future<String?> read(String key) => Future<String?>.error(StateError('x'));
}

CertInfo info(String host, int port, String fingerprint) => CertInfo(
  host: host,
  port: port,
  subject: 's',
  issuer: 'i',
  validFrom: DateTime(2020),
  validTo: DateTime(2030),
  fingerprint: fingerprint,
);

Future<void> settle(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  const privateHosts = <String>[
    'localhost',
    'openwrt',
    'OpenWrt',
    'x.LAN',
    'router.local',
    '127.0.0.1',
    '127.255.0.9',
    '10.1.2.3',
    '172.16.0.1',
    '172.31.255.255',
    '192.168.1.1',
    '169.254.1.1',
    '::1',
    '[::1]',
    'fe80::1',
    'fd00::1',
    'fc00::1',
  ];
  const publicHosts = <String>[
    '172.15.0.1',
    '172.32.0.1',
    '100.64.0.1',
    '11.0.0.1',
    '192.169.0.1',
    '2001:db8::1',
    'myrouter.example.com',
    'not an ip',
    '',
  ];

  test('isPrivateHost', () {
    for (final host in privateHosts) {
      expect(isPrivateHost(host), true, reason: host);
    }
    for (final host in publicHosts) {
      expect(isPrivateHost(host), false, reason: host);
    }
  });

  test('CertPolicy.decide private hosts', () {
    for (final host in privateHosts) {
      final key = CertPolicy.pinKey(host, 443);
      expect(
        CertPolicy.decide(host, 443, 'aa', {}),
        CertDecision.pinAndAccept,
        reason: host,
      );
      expect(
        CertPolicy.decide(host, 443, 'aa', {key: 'aa'}),
        CertDecision.accept,
        reason: host,
      );
      expect(
        CertPolicy.decide(host, 443, 'aa', {key: 'bb'}),
        CertDecision.changed,
        reason: host,
      );
    }
  });

  test('CertPolicy.decide public hosts', () {
    const host = 'myrouter.example.com';
    expect(CertPolicy.decide(host, 443, 'aa', {}), CertDecision.untrusted);
    expect(
      CertPolicy.decide(host, 443, 'aa', {'$host:443': 'aa'}),
      CertDecision.accept,
    );
    expect(
      CertPolicy.decide(host, 443, 'aa', {'$host:443': 'bb'}),
      CertDecision.changed,
    );
    expect(
      CertPolicy.decide(host, 443, 'aa', {'192.168.1.1:443': 'aa'}),
      CertDecision.untrusted,
    );
  });

  group('PinStore', () {
    test('reads the old format', () async {
      final store = MemoryKeyValueStore({
        'accepted_certificates': jsonEncode({'192.168.1.1:443': 'ab', 'x': 3}),
      });
      expect(await PinStore(store).load(), {'192.168.1.1:443': 'ab'});
    });

    test('broken and non-map values are empty', () async {
      for (final raw in ['{oops', '[1,2]', '"x"', '']) {
        final store = MemoryKeyValueStore({'accepted_certificates': raw});
        expect(await PinStore(store).load(), isEmpty, reason: raw);
      }
      expect(await PinStore(MemoryKeyValueStore()).load(), isEmpty);
    });

    test('accept replaces an old pin', () async {
      final pins = PinStore(MemoryKeyValueStore());
      await pins.accept(info('192.168.1.1', 443, 'aa'));
      await pins.accept(info('192.168.1.1', 443, 'bb'));
      expect(await pins.load(), {'192.168.1.1:443': 'bb'});
    });

    test('clearFor removes only that host', () async {
      final store = MemoryKeyValueStore({
        'accepted_certificates': jsonEncode({
          '192.168.1.1:443': 'a',
          '192.168.1.1:8443': 'b',
          '192.168.1.1': 'c',
          '192.168.1.10:443': 'd',
          '10.0.0.1:443': 'e',
        }),
      });
      final pins = PinStore(store);
      await pins.clearFor('192.168.1.1', 443);
      expect(await pins.load(), {'192.168.1.10:443': 'd', '10.0.0.1:443': 'e'});
    });

    test('a failed read never overwrites the pins', () async {
      final store = FailingReadStore({'accepted_certificates': '{"a:1":"b"}'});
      final pins = PinStore(store);
      await expectLater(
        pins.accept(info('10.0.0.1', 443, 'a')),
        throwsA(anything),
      );
      expect(store.values['accepted_certificates'], '{"a:1":"b"}');
      expect(await pins.load(), isEmpty);
    });

    test('clearAll empties it', () async {
      final pins = PinStore(MemoryKeyValueStore());
      await pins.accept(info('10.0.0.1', 443, 'a'));
      await pins.clearAll();
      expect(await pins.load(), isEmpty);
    });

    test('two concurrent accepts both persist', () async {
      final pins = PinStore(MemoryKeyValueStore());
      await Future.wait([
        pins.accept(info('10.0.0.1', 443, 'a')),
        pins.accept(info('10.0.0.2', 443, 'b')),
      ]);
      expect(await pins.load(), {'10.0.0.1:443': 'a', '10.0.0.2:443': 'b'});
    });
  });

  group('TLS path', () {
    late FakeRouter fake;
    setUp(() async {
      fake = await FakeRouter.secure(handler: (_) => ubusOk({'a': 1}));
    });
    tearDown(() => fake.close());

    Future<Transport> open(KeyValueStore store) async {
      final guard = TlsGuard(PinStore(store));
      await guard.primePins();
      return Transport(host: fake.host, https: true, guard: guard);
    }

    test('first use pins and a second guard accepts without a write', () async {
      final store = CountingStore();
      final first = await open(store);
      final result = await first.call('0' * 32, 'o', 'm', {});
      expect(result.status, 0);
      first.close();
      await settle(() => store.values.containsKey('accepted_certificates'));
      expect((jsonDecode(store.values['accepted_certificates']!) as Map).keys, [
        '127.0.0.1:${fake.port}',
      ]);
      final writes = store.writes;
      final second = await open(store);
      expect((await second.call('0' * 32, 'o', 'm', {})).status, 0);
      second.close();
      expect(store.writes, writes);
    });

    test('an unprimed guard enforces the stored pin', () async {
      final store = MemoryKeyValueStore({
        'accepted_certificates': jsonEncode({'127.0.0.1:${fake.port}': 'abc'}),
      });
      final transport = Transport(
        host: fake.host,
        https: true,
        guard: TlsGuard(PinStore(store)),
      );
      try {
        await transport.call('0' * 32, 'o', 'm', {});
        fail('should throw');
      } on CoreError catch (error) {
        expect(error.kind, CoreErrorKind.certChanged);
      } finally {
        transport.close();
      }
      expect(fake.requests, isEmpty);
      expect(jsonDecode(store.values['accepted_certificates']!), {
        '127.0.0.1:${fake.port}': 'abc',
      });
    });

    test('an unprimed guard pins only when nothing is stored', () async {
      final store = MemoryKeyValueStore();
      final transport = Transport(
        host: fake.host,
        https: true,
        guard: TlsGuard(PinStore(store)),
      );
      expect((await transport.call('0' * 32, 'o', 'm', {})).status, 0);
      transport.close();
      await settle(() => store.values.containsKey('accepted_certificates'));
      expect(store.values['accepted_certificates'], isNotNull);
    });

    test('a different pin gives certChanged and sends nothing', () async {
      final store = MemoryKeyValueStore({
        'accepted_certificates': jsonEncode({'127.0.0.1:${fake.port}': 'abc'}),
      });
      final transport = await open(store);
      try {
        await transport.call('0' * 32, 'o', 'm', {});
        fail('should throw');
      } on CoreError catch (error) {
        expect(error.kind, CoreErrorKind.certChanged);
        expect(error.oldFingerprint, 'abc');
        expect(error.certInfo!.fingerprint, hasLength(64));
        expect(error.certInfo!.host, '127.0.0.1');
      } finally {
        transport.close();
      }
      expect(fake.requests, isEmpty);
    });
  });
}
