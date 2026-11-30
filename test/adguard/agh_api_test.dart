// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_demo.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';

const Map<String, Object?> _status = {
  'protection_enabled': true,
  'dns_port': 53,
  'http_port': 3000,
  'running': true,
  'version': 'v0.107.52',
  'dns_addresses': ['127.0.0.1'],
};

class Hit {
  Hit(this.method, this.path, this.query, this.auth, this.type, this.body);

  final String method;
  final String path;
  final String query;
  final String? auth;
  final String? type;
  final String body;

  Object? get json => jsonDecode(body);
}

class Answer {
  const Answer(this.code, [this.body = '', this.location]);

  final int code;
  final String body;
  final String? location;

  factory Answer.json(Object? value, [int code = 200]) =>
      Answer(code, jsonEncode(value));
}

class Scripted {
  late HttpServer server;
  final List<Hit> hits = <Hit>[];
  Answer Function(Hit hit) handler = (_) => const Answer(404);

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final hit = Hit(
        request.method,
        request.uri.path,
        request.uri.query,
        request.headers.value('authorization'),
        request.headers.contentType?.mimeType,
        body,
      );
      hits.add(hit);
      final answer = handler(hit);
      request.response.statusCode = answer.code;
      if (answer.location != null) {
        request.response.headers.set('location', answer.location!);
      }
      request.response.write(answer.body);
      await request.response.close();
    });
  }

  int get port => server.port;

  Future<void> stop() => server.close(force: true);

  AghApi api({
    AghCreds? creds,
    Duration? timeout,
    int? port,
    bool tryHttps = false,
  }) => AghApi(
    host: '127.0.0.1',
    port: port ?? this.port,
    https: false,
    guard: TlsGuard(PinStore(MemoryKeyValueStore())),
    creds: creds,
    tryHttps: tryHttps,
    timeout: timeout ?? const Duration(seconds: 5),
  );
}

String _basic(String user, String pass) =>
    'Basic ${base64Encode(utf8.encode('$user:$pass'))}';

Matcher _kind(AghErrorKind kind) =>
    throwsA(isA<AghError>().having((e) => e.kind, 'kind', kind));

void main() {
  late Scripted fake;

  setUp(() async {
    fake = Scripted();
    await fake.start();
  });

  tearDown(() => fake.stop());

  group('status and auth', () {
    test('auth off answers without a header', () async {
      fake.handler = (_) => Answer.json(_status);
      final status = await fake.api().status();
      expect(status.version, 'v0.107.52');
      expect(fake.hits.single.auth, isNull);
    });

    test('a stored sign-in is sent and unlocks a 401', () async {
      fake.handler = (hit) => hit.auth == _basic('me', 'pw')
          ? Answer.json(_status)
          : const Answer(401);
      final api = fake.api(creds: const AghCreds('me', 'pw'));
      expect((await api.status()).dnsPort, 53);
      expect(fake.hits.single.auth, _basic('me', 'pw'));
    });

    test('a rejected sign-in is auth and locks the client', () async {
      fake.handler = (_) => const Answer(401);
      final api = fake.api(creds: const AghCreds('me', 'bad'));
      await expectLater(api.status(), _kind(AghErrorKind.auth));
      expect(api.needsSignIn, isTrue);
      fake.hits.clear();
      await expectLater(api.filtering(), _kind(AghErrorKind.auth));
      expect(fake.hits, isEmpty);
    });

    test(
      'no sign-in stored: auth, and nothing but our own header is ever sent',
      () async {
        fake.handler = (_) => const Answer(401);
        await expectLater(fake.api().status(), _kind(AghErrorKind.auth));
        expect(fake.hits.every((h) => h.auth == null), isTrue);
      },
    );

    test('403 and a login redirect are auth', () async {
      fake.handler = (_) => const Answer(403);
      await expectLater(fake.api().status(), _kind(AghErrorKind.auth));
      fake.handler = (_) => const Answer(302, '', '/login.html');
      await expectLater(fake.api().status(), _kind(AghErrorKind.auth));
    });

    test('another redirect is not AdGuard and is not followed', () async {
      fake.handler = (_) => const Answer(302, '', '/somewhere');
      await expectLater(fake.api().status(), _kind(AghErrorKind.notAdGuard));
      expect(fake.hits, hasLength(1));
    });

    test('200 that is not AdGuard, or not JSON', () async {
      fake.handler = (_) => Answer.json({'hello': 'world'});
      await expectLater(fake.api().status(), _kind(AghErrorKind.notAdGuard));
      fake.handler = (_) => const Answer(200, '<html>');
      await expectLater(fake.api().status(), _kind(AghErrorKind.notAdGuard));
    });

    test('a json string reply is read', () async {
      fake.handler = (_) => Answer(200, jsonEncode(jsonEncode(_status)));
      expect((await fake.api().status()).running, isTrue);
    });

    test('500 carries its code, 429 and 503 are busy', () async {
      fake.handler = (_) => const Answer(500, 'database is locked');
      await expectLater(
        fake.api().filtering(),
        throwsA(
          isA<AghError>()
              .having((e) => e.kind, 'kind', AghErrorKind.http)
              .having((e) => e.code, 'code', 500)
              .having((e) => e.message, 'message', 'database is locked'),
        ),
      );
      fake.handler = (_) => const Answer(429);
      await expectLater(fake.api().filtering(), _kind(AghErrorKind.busy));
      fake.handler = (_) => const Answer(503);
      await expectLater(fake.api().filtering(), _kind(AghErrorKind.busy));
    });

    test('a bare error gets a plain message', () async {
      fake.handler = (_) => const Answer(500);
      await expectLater(
        fake.api().filtering(),
        throwsA(
          isA<AghError>().having(
            (e) => e.message,
            'message',
            'AdGuard Home said no (HTTP 500).',
          ),
        ),
      );
    });

    test('a refused connection is unreachable', () async {
      final spare = await HttpServer.bind('127.0.0.1', 0);
      final port = spare.port;
      await spare.close();
      await expectLater(
        fake.api(port: port).status(),
        _kind(AghErrorKind.unreachable),
      );
    });

    test('a slow server times out', () async {
      final gate = Completer<void>();
      final slow = await HttpServer.bind('127.0.0.1', 0);
      slow.listen((request) async {
        await gate.future;
        await request.response.close();
      });
      await expectLater(
        fake
            .api(port: slow.port, timeout: const Duration(milliseconds: 200))
            .status(),
        _kind(AghErrorKind.timeout),
      );
      gate.complete();
      await slow.close(force: true);
    });

    test('messages never carry the password or header', () async {
      fake.handler = (_) => const Answer(500, 'nope');
      final api = fake.api(creds: const AghCreds('me', 'hunter2'));
      try {
        await api.filtering();
      } on AghError catch (e) {
        expect(e.message, isNot(contains('hunter2')));
        expect(e.message, isNot(contains(_basic('me', 'hunter2'))));
      }
    });

    test('sign in clears the lock and a wrong one keeps it', () async {
      fake.handler = (hit) => hit.auth == _basic('me', 'pw')
          ? Answer.json(_status)
          : const Answer(401);
      final api = fake.api();
      await expectLater(api.status(), _kind(AghErrorKind.auth));
      await expectLater(
        api.signIn(const AghCreds('me', 'bad')),
        _kind(AghErrorKind.auth),
      );
      expect(api.needsSignIn, isTrue);
      await api.signIn(const AghCreds('me', 'pw'));
      expect(api.needsSignIn, isFalse);
      expect((await api.status()).enabled, isTrue);
    });
  });

  group('reads', () {
    test('stats sends recent and retries without it on 400', () async {
      fake.handler = (hit) => hit.query.contains('recent')
          ? const Answer(400, 'unknown parameter')
          : Answer.json({'num_dns_queries': 12});
      final stats = await fake.api().stats(AghPeriod.week);
      expect(stats.queries, 12);
      expect(
        fake.hits.first.query,
        'recent=${const Duration(days: 7).inMilliseconds}',
      );
      expect(fake.hits.last.query, isEmpty);
    });

    test('stats for everything sends no recent', () async {
      fake.handler = (_) => Answer.json({'num_dns_queries': 1});
      await fake.api().stats(AghPeriod.all);
      expect(fake.hits.single.query, isEmpty);
    });

    test('filtering parses', () async {
      fake.handler = (_) => Answer.json({
        'filters': [
          {'name': 'A', 'url': 'https://a', 'enabled': true, 'rules_count': 3},
        ],
        'user_rules': ['x'],
      });
      final f = await fake.api().filtering();
      expect(f.blocklists.single.rules, 3);
      expect(f.customRules, ['x']);
    });

    test('upstreams as a list and as a newline string', () async {
      fake.handler = (_) => Answer.json({
        'upstream_dns': ['1.1.1.1', ' ', '8.8.8.8'],
      });
      expect(await fake.api().upstreams(), ['1.1.1.1', '8.8.8.8']);
      fake.handler = (_) =>
          Answer.json({'upstream_dns': '1.1.1.1\n\n9.9.9.9\n'});
      expect(await fake.api().upstreams(), ['1.1.1.1', '9.9.9.9']);
      fake.handler = (_) => Answer.json({'upstream_dns': []});
      expect(await fake.api().upstreams(), isEmpty);
    });
  });

  group('writes', () {
    test('protection payloads', () async {
      fake.handler = (_) => const Answer(200, 'OK');
      final api = fake.api();
      await api.setProtection(true);
      await api.setProtection(false);
      await api.setProtection(false, pause: const Duration(minutes: 5));
      expect(fake.hits.map((h) => h.path), everyElement('/control/protection'));
      expect(fake.hits[0].json, {'enabled': true});
      expect(fake.hits[1].json, {'enabled': false, 'duration': 0});
      expect(fake.hits[2].json, {'enabled': false, 'duration': 300000});
    });

    test('old versions fall back to dns_config', () async {
      fake.handler = (hit) => hit.path == '/control/protection'
          ? const Answer(404)
          : const Answer(200);
      expect(await fake.api().setProtection(true), isNull);
      expect(fake.hits.last.path, '/control/dns_config');
      expect(fake.hits.last.json, {'protection_enabled': true});
    });

    test(
      'older ones use enable and disable, and a pause cannot be timed',
      () async {
        fake.handler = (hit) =>
            hit.path.startsWith('/control/enable') ||
                hit.path.startsWith('/control/disable')
            ? const Answer(200)
            : const Answer(404);
        final note = await fake.api().setProtection(
          false,
          pause: const Duration(minutes: 5),
        );
        expect(fake.hits.last.path, '/control/disable_protection');
        expect(
          note,
          'This AdGuard Home can only turn blocking off, not pause it.',
        );
        expect(await fake.api().setProtection(true), isNull);
        expect(fake.hits.last.path, '/control/enable_protection');
      },
    );

    test('set_rules sends json, then text on 400 or 415', () async {
      fake.handler = (_) => const Answer(200);
      await fake.api().setRules(['||a^', '@@||b^']);
      expect(fake.hits.single.json, {
        'rules': ['||a^', '@@||b^'],
      });
      fake.hits.clear();
      fake.handler = (hit) => hit.type == 'application/json'
          ? const Answer(415)
          : const Answer(200);
      await fake.api().setRules(['||a^', '@@||b^']);
      expect(fake.hits.last.type, 'text/plain');
      expect(fake.hits.last.body, '||a^\n@@||b^');
    });

    test('list payloads', () async {
      fake.handler = (_) => const Answer(200);
      final api = fake.api();
      await api.addFilterList('N', 'https://n', allow: false);
      await api.updateFilterList(
        'https://n',
        name: 'M',
        newUrl: 'https://m',
        enabled: false,
        allow: true,
      );
      await api.removeFilterList('https://m', allow: true);
      expect(fake.hits[0].path, '/control/filtering/add_url');
      expect(fake.hits[0].json, {
        'name': 'N',
        'url': 'https://n',
        'whitelist': false,
      });
      expect(fake.hits[1].path, '/control/filtering/set_url');
      expect(fake.hits[1].json, {
        'url': 'https://n',
        'data': {'name': 'M', 'url': 'https://m', 'enabled': false},
        'whitelist': true,
      });
      expect(fake.hits[2].json, {'url': 'https://m', 'whitelist': true});
    });

    test(
      'refresh all does block then allow and stops at the first failure',
      () async {
        fake.handler = (_) => const Answer(200);
        await fake.api().refreshFilterLists();
        expect(fake.hits.map((h) => (h.json as Map)['whitelist']), [
          false,
          true,
        ]);
        fake.hits.clear();
        fake.handler = (_) => const Answer(500, 'busy');
        await expectLater(
          fake.api().refreshFilterLists(),
          _kind(AghErrorKind.http),
        );
        expect(fake.hits, hasLength(1));
      },
    );
  });

  group('local scheme', () {
    test('http answers, https is never tried', () async {
      fake.handler = (_) => Answer.json(_status);
      final api = fake.api(tryHttps: true);
      await api.status();
      expect(api.https, isFalse);
      expect(fake.hits, hasLength(1));
    });

    test(
      'an http-to-https error page flips to https once, and a failure there restores http',
      () async {
        fake.handler = (_) => const Answer(
          400,
          'Client sent an HTTP request to an HTTPS server.',
        );
        final api = fake.api(tryHttps: true);
        await expectLater(api.status(), _kind(AghErrorKind.unreachable));
        expect(api.https, isFalse);
      },
    );

    test('external profiles stay on their scheme', () async {
      final spare = await HttpServer.bind('127.0.0.1', 0);
      final port = spare.port;
      await spare.close();
      final api = fake.api(port: port);
      await expectLater(api.status(), _kind(AghErrorKind.unreachable));
      expect(api.https, isFalse);
    });
  });

  group('demo', () {
    test('keeps its changes and never opens a socket', () async {
      final demo = AghDemo();
      expect((await demo.status()).version, 'v0.107.52');
      await demo.setProtection(false, pause: const Duration(minutes: 5));
      final paused = await demo.status();
      expect(paused.protection, AghProtection.paused);
      await demo.setProtection(true);
      expect((await demo.status()).enabled, isTrue);

      await demo.setRules(['||a^']);
      expect((await demo.filtering()).customRules, ['||a^']);

      await demo.addFilterList('Mine', 'https://m', allow: true);
      var filtering = await demo.filtering();
      expect(filtering.allowlists.single.name, 'Mine');
      await demo.updateFilterList(
        'https://m',
        name: 'Renamed',
        newUrl: 'https://m',
        enabled: false,
        allow: true,
      );
      filtering = await demo.filtering();
      expect(filtering.allowlists.single.name, 'Renamed');
      expect(filtering.allowlists.single.enabled, isFalse);
      await demo.removeFilterList('https://m', allow: true);
      expect((await demo.filtering()).allowlists, isEmpty);

      final before = (await demo.filtering()).blocklists.first.updated;
      await demo.refreshFilterLists();
      expect((await demo.filtering()).blocklists.first.updated, isNot(before));
      expect(await demo.upstreams(), ['1.1.1.1', '8.8.8.8']);
      expect((await demo.stats(AghPeriod.all)).queries, 34812);
    });
  });
}
