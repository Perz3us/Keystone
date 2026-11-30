import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/screens/routers/profiles.dart';

const _oldAppFile = '''
﻿{
  "version": 1,
  "exportedAt": "2026-01-02T03:04:05.000Z",
  "app": "Keystone",
  "profiles": [
    {
      "id": "http://192.168.1.1-root",
      "ipAddress": "192.168.1.1",
      "username": "root",
      "password": "secret",
      "useHttps": false,
      "lastKnownHostname": "home",
      "name": "Home"
    },
    {
      "ipAddress": "10.0.0.1",
      "username": "admin",
      "password": "pw",
      "useHttps": "true"
    },
    {
      "id": "reviewer-mock-router",
      "ipAddress": "192.168.1.1",
      "username": "root"
    },
    {"ipAddress": "bad host", "username": "root"},
    "junk"
  ]
}
''';

RouterStore _store([Map<String, String>? initial]) {
  final kv = MemoryKeyValueStore(initial);
  return RouterStore(kv, PinStore(kv));
}

void main() {
  test(
    'a file from the old app imports, skipping demo and bad entries',
    () async {
      final store = _store();
      final r = await importProfiles(store, _oldAppFile, demo: false);
      expect(r.ok, isTrue);
      expect(r.added, 2);
      expect(r.updated, 0);
      expect(r.notes, hasLength(3));
      final all = await store.list();
      expect(
        [for (final x in all) x.id],
        ['http://192.168.1.1-root', 'https://10.0.0.1-admin'],
      );
      expect(all.last.https, isTrue);
      expect(all.first.name, 'Home');
      expect((await store.selected())?.id, 'http://192.168.1.1-root');
    },
  );

  test('an existing router is updated and keeps its other keys', () async {
    final store = _store({
      'routers': jsonEncode([
        {
          'id': 'http://192.168.1.1-root',
          'ipAddress': '192.168.1.1',
          'username': 'root',
          'password': 'old',
          'useHttps': false,
          'httpsWorked': true,
          'name': 'Mine',
        },
      ]),
      'selectedRouterId': 'http://192.168.1.1-root',
    });
    final r = await importProfiles(
      store,
      jsonEncode({
        'ipAddress': '192.168.1.1',
        'username': 'root',
        'password': 'new',
      }),
      demo: false,
    );
    expect(r.updated, 1);
    final one = (await store.list()).single;
    expect(one.password, 'new');
    expect(one.name, 'Mine');
    expect(one.httpsWorked, isTrue);
  });

  test('bad files get a plain message', () async {
    final store = _store();
    Future<String?> text(String s) async =>
        (await importProfiles(store, s, demo: false)).problem;
    expect(await text('  '), 'That file is empty.');
    expect(await text('{'), startsWith('That isn’t valid JSON'));
    expect(await text('3'), 'The file should hold a list or an object.');
    expect(await text('[]'), 'There are no routers in that file.');
    expect(
      (await importProfiles(store, '[]', demo: true)).problem,
      'Routers can’t be imported in reviewer mode.',
    );
  });

  test('export writes the old shape and leaves the demo out', () {
    final text = exportProfilesJson([
      const RouterTarget(
        id: 'http://192.168.1.1-root',
        host: '192.168.1.1',
        username: 'root',
        password: 'secret',
        https: false,
        name: 'Home',
      ),
      const RouterTarget(
        id: 'reviewer-mock-router',
        host: '192.168.1.1',
        username: 'root',
        password: '',
        https: false,
      ),
    ], DateTime.utc(2026, 1, 2));
    final json = jsonDecode(text!) as Map;
    expect(json['version'], 1);
    expect(json['app'], 'Keystone');
    expect(json['profiles'], [
      {
        'id': 'http://192.168.1.1-root',
        'ipAddress': '192.168.1.1',
        'username': 'root',
        'password': 'secret',
        'useHttps': false,
        'name': 'Home',
      },
    ]);
    expect(
      profileFileName(DateTime(2026, 1, 2, 3, 4, 5)),
      'keystone_routers_20260102_030405.json',
    );
  });
}
