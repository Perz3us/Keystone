import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';

Map<String, Object?> stored({
  String id = 'a',
  String ip = '192.168.1.1',
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'ipAddress': ip,
  'username': 'root',
  'password': 'pw',
  'useHttps': true,
  'lastKnownHostname': 'host',
  'name': 'Home',
  'lastKnownModel': 'AW1000',
  ...extra,
};

CertInfo cert(String host, int port) => CertInfo(
  host: host,
  port: port,
  subject: 's',
  issuer: 'i',
  validFrom: DateTime(2020),
  validTo: DateTime(2030),
  fingerprint: 'ff',
);

void main() {
  late MemoryKeyValueStore kv;
  late PinStore pins;
  late RouterStore store;

  setUp(() {
    kv = MemoryKeyValueStore();
    pins = PinStore(kv);
    store = RouterStore(kv, pins);
  });

  Future<void> seed(Object value) async =>
      kv.write('routers', value is String ? value : jsonEncode(value));

  test('reads the old format with unknown keys', () async {
    await seed([
      stored(extra: {'futureKey': 7}),
    ]);
    final router = (await store.list()).single;
    expect(router.id, 'a');
    expect(router.host, '192.168.1.1');
    expect(router.username, 'root');
    expect(router.password, 'pw');
    expect(router.https, true);
    expect(router.name, 'Home');
    expect(router.hostname, 'host');
    expect(router.model, 'AW1000');
    expect(router.toJson()['futureKey'], 7);
  });

  test('missing useHttps is false', () async {
    final json = stored()..remove('useHttps');
    await seed([json]);
    expect((await store.list()).single.https, false);
  });

  test('httpsWorked is read, written and false when missing', () async {
    await seed([
      stored(),
      stored(id: 'b', extra: {'httpsWorked': true}),
    ]);
    final routers = await store.list();
    expect(routers[0].httpsWorked, false);
    expect(routers[1].httpsWorked, true);
    expect(routers[1].toJson()['httpsWorked'], true);
    expect(routers[0].toJson()['httpsWorked'], false);
  });

  test('update keeps httpsWorked and unknown keys', () async {
    await seed([
      stored(extra: {'httpsWorked': true, 'futureKey': 3}),
    ]);
    final router = (await store.list()).single;
    await store.update(
      RouterTarget.fromJson(<String, Object?>{
        ...router.toJson(),
        'password': 'changed',
      }),
    );
    final after =
        (jsonDecode((await kv.read('routers'))!) as List).single as Map;
    expect(after['httpsWorked'], true);
    expect(after['futureKey'], 3);
    expect(after['password'], 'changed');
  });

  test('update keeps unknown keys', () async {
    await seed([
      stored(extra: {'futureKey': 7}),
    ]);
    final router = (await store.list()).single;
    await store.update(
      const RouterTarget(
        id: 'a',
        host: '10.0.0.1',
        username: 'root',
        password: 'new',
        https: false,
        raw: {'other': 1},
      ),
    );
    final after =
        (jsonDecode((await kv.read('routers'))!) as List).single as Map;
    expect(after['futureKey'], 7);
    expect(after['other'], 1);
    expect(after['ipAddress'], '10.0.0.1');
    expect(after['password'], 'new');
    expect(router.id, 'a');
  });

  test('update of an absent router does nothing', () async {
    await seed([stored()]);
    await store.update(
      const RouterTarget(
        id: 'zzz',
        host: 'x',
        username: 'u',
        password: 'p',
        https: false,
      ),
    );
    expect((await store.list()).map((r) => r.id), ['a']);
  });

  test('add of an existing id replaces it', () async {
    await seed([stored()]);
    await store.add(
      const RouterTarget(
        id: 'a',
        host: '10.9.9.9',
        username: 'root',
        password: 'p',
        https: false,
      ),
    );
    await store.add(
      const RouterTarget(
        id: 'b',
        host: '10.9.9.8',
        username: 'root',
        password: 'p',
        https: false,
      ),
    );
    final routers = await store.list();
    expect(routers.map((r) => r.id), ['a', 'b']);
    expect(routers.first.host, '10.9.9.9');
  });

  test('remove clears the selection and only that pin', () async {
    await seed([stored(), stored(id: 'b', ip: '192.168.2.1')]);
    await pins.accept(cert('192.168.1.1', 443));
    await pins.accept(cert('192.168.2.1', 443));
    await store.select('a');
    await store.remove('a');
    expect((await store.list()).map((r) => r.id), ['b']);
    expect(await store.selected(), isNull);
    expect(await pins.load(), {'192.168.2.1:443': 'ff'});
  });

  test('remove keeps the selection of another router', () async {
    await seed([stored(), stored(id: 'b', ip: '192.168.2.1')]);
    await store.select('b');
    await store.remove('a');
    expect((await store.selected())!.id, 'b');
  });

  test('a host with a scheme or trailing slash is cleaned', () async {
    await seed([stored(ip: 'http://192.168.1.1/')]);
    expect((await store.list()).single.host, '192.168.1.1');
    await seed([stored(ip: 'https://192.168.1.1:8443//')]);
    expect((await store.list()).single.host, '192.168.1.1:8443');
  });

  test('hostOnly and port', () {
    RouterTarget at(String host, bool https) => RouterTarget(
      id: 'x',
      host: host,
      username: 'u',
      password: 'p',
      https: https,
    );
    expect(at('192.168.1.1', false).hostOnly, '192.168.1.1');
    expect(at('192.168.1.1', false).port, 80);
    expect(at('192.168.1.1', true).port, 443);
    expect(at('192.168.1.1:8080', false).hostOnly, '192.168.1.1');
    expect(at('192.168.1.1:8080', false).port, 8080);
    expect(at('[fe80::1]:8443', true).hostOnly, 'fe80::1');
    expect(at('[fe80::1]:8443', true).port, 8443);
    expect(at('[fe80::1]', true).port, 443);
  });

  test('broken JSON is an empty list', () async {
    await seed('{oops');
    expect(await store.list(), isEmpty);
    await seed('{"a":1}');
    expect(await store.list(), isEmpty);
  });

  test('entries without an id are skipped', () async {
    await seed([
      stored(),
      {'ipAddress': 'x'},
      'junk',
      {'id': 5},
    ]);
    expect((await store.list()).map((r) => r.id), ['a']);
  });

  test('a failed read never overwrites saved routers', () async {
    final failing = _FailingRead({
      'routers': jsonEncode([stored()]),
    });
    final broken = RouterStore(failing, PinStore(failing));
    final router = RouterTarget.fromJson(stored(id: 'n'));
    await expectLater(broken.add(router), throwsA(anything));
    await expectLater(broken.update(router), throwsA(anything));
    await expectLater(broken.remove('a'), throwsA(anything));
    expect(failing.values['routers'], jsonEncode([stored()]));
    expect(await broken.list(), isEmpty);
  });

  test('selected after select', () async {
    await seed([stored(), stored(id: 'b')]);
    expect(await store.selected(), isNull);
    await store.select('b');
    expect((await store.selected())!.id, 'b');
    await store.select('gone');
    expect(await store.selected(), isNull);
  });
}

class _FailingRead extends MemoryKeyValueStore {
  _FailingRead([super.initial]);

  @override
  Future<String?> read(String key) => Future<String?>.error(StateError('x'));
}
