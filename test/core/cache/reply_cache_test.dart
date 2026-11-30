import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/source/source.dart';

void main() {
  late Directory dir;
  late DateTime now;
  ReplyCache make() => ReplyCache(root: () async => dir, clock: () => now);
  CachedReply entry(String text, {DateTime? at}) =>
      CachedReply(text: text, rev: 'r', at: at ?? now, origin: Origin.agent);

  List<File> files() => dir.existsSync()
      ? dir.listSync(recursive: true).whereType<File>().toList()
      : <File>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('cache');
    now = DateTime(2026, 11, 28, 12);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('key ignores rev and param order', () {
    expect(
      ReplyCache.key('traffic', {'period': 'day', 'rev': 'x', 'a': 1}),
      ReplyCache.key('traffic', {'a': 1, 'period': 'day'}),
    );
    expect(ReplyCache.key('home'), 'home');
  });

  test('never caches wifi_key, diag, logs or demo', () {
    expect(ReplyCache.cacheable('wifi_key', {}, Origin.agent), isFalse);
    expect(ReplyCache.cacheable('diag', {}, Origin.rpcd), isFalse);
    expect(
      ReplyCache.cacheable('module', {'id': 'logs'}, Origin.agent),
      isFalse,
    );
    expect(ReplyCache.cacheable('home', {}, Origin.demo), isFalse);
    expect(ReplyCache.cacheable('home', {}, Origin.rpcd), isTrue);
  });

  test('survives a restart through disk', () async {
    await make().put('r1', 'home', entry('{"a":1}'));
    final read = await make().read('r1', 'home');
    expect(read!.text, '{"a":1}');
    expect(read.rev, 'r');
    expect(read.origin, Origin.agent);
  });

  test('disk writes at most once per 60 s, flush writes the rest', () async {
    final cache = make();
    await cache.put('r1', 'home', entry('{"v":1}'));
    now = now.add(const Duration(seconds: 10));
    await cache.put('r1', 'home', entry('{"v":2}'));
    expect((await make().read('r1', 'home'))!.text, '{"v":1}');
    await cache.flush();
    expect((await make().read('r1', 'home'))!.text, '{"v":2}');
    now = now.add(const Duration(seconds: 61));
    await cache.put('r1', 'home', entry('{"v":3}'));
    expect((await make().read('r1', 'home'))!.text, '{"v":3}');
  });

  test('stale entries are ignored and deleted', () async {
    await make().put('r1', 'home', entry('{}'));
    now = now.add(const Duration(days: 8));
    expect(await make().read('r1', 'home'), isNull);
    expect(files(), isEmpty);
  });

  test('broken file is deleted and treated as a miss', () async {
    await make().put('r1', 'home', entry('{}'));
    files().single.writeAsStringSync('junk');
    expect(await make().read('r1', 'home'), isNull);
    expect(files(), isEmpty);
  });

  test('clear removes memory and disk for one router', () async {
    final cache = make();
    await cache.put('r1', 'home', entry('{}'));
    await cache.put('r2', 'home', entry('{}'));
    await cache.clear('r1');
    expect(await cache.read('r1', 'home'), isNull);
    expect(await make().read('r1', 'home'), isNull);
    expect(await make().read('r2', 'home'), isNotNull);
  });

  test('size cap drops oldest files first', () async {
    final cache = ReplyCache(
      root: () async => dir,
      clock: () => now,
      maxBytes: 3000,
    );
    final big = '"${'x' * 1000}"';
    for (var i = 0; i < 5; i++) {
      await cache.put('r1', 'k$i', entry(big));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(files().length, lessThan(5));
    expect(await make().read('r1', 'k4'), isNotNull);
    expect(await make().read('r1', 'k0'), isNull);
  });

  test('prune removes stale files on start', () async {
    await make().put('r1', 'home', entry('{}'));
    now = now.add(const Duration(days: 8));
    await make().prune();
    expect(files(), isEmpty);
  });

  test('put after clear does not recreate the router folder', () async {
    final cache = make();
    await cache.put('r1', 'home', entry('{}'));
    final stale = cache.generation('r1');
    await cache.clear('r1');
    await cache.put('r1', 'home', entry('{}'), generation: stale);
    await cache.flush();
    expect(files(), isEmpty);
    expect(dir.listSync(), isEmpty);
    await cache.put(
      'r1',
      'home',
      entry('{}'),
      generation: cache.generation('r1'),
    );
    expect(files(), hasLength(1));
  });

  test(
    'prune keeps a fresh tmp, removes an old one and empty folders',
    () async {
      final cache = make();
      await cache.put('r1', 'home', entry('{}'));
      final folder = dir.listSync().whereType<Directory>().single;
      final fresh = File('${folder.path}/a.json.tmp')..writeAsStringSync('x');
      await cache.prune();
      expect(fresh.existsSync(), isTrue);
      fresh.setLastModifiedSync(
        DateTime.now().subtract(const Duration(hours: 1)),
      );
      now = now.add(const Duration(days: 8));
      await make().prune();
      expect(dir.listSync(), isEmpty);
    },
  );

  test('touch with a stale generation is dropped', () async {
    final cache = make();
    await cache.put('r1', 'home', entry('{}'));
    final stale = cache.generation('r1');
    await cache.clear('r1');
    cache.touch('r1', 'home', now, generation: stale);
    await cache.flush();
    expect(files(), isEmpty);
  });

  test('a read that started before clear does not refill memory', () async {
    await make().put('r1', 'home', entry('{"a":1}'));
    final gate = Completer<void>();
    final cache = ReplyCache(
      root: () async {
        await gate.future;
        return dir;
      },
      clock: () => now,
    );
    final reading = cache.read('r1', 'home');
    final clearing = cache.clear('r1');
    gate.complete();
    await reading;
    await clearing;
    expect(await cache.read('r1', 'home'), isNull);
    expect(files(), isEmpty);
  });

  test('prune handles each router folder on its own', () async {
    await make().put('old', 'home', entry('{}'));
    now = now.add(const Duration(days: 8));
    await make().put('new', 'home', entry('{}'));
    await make().prune();
    expect(files(), hasLength(1));
    expect(await make().read('new', 'home'), isNotNull);
    expect(await make().read('old', 'home'), isNull);
  });
}
