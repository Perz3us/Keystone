import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';

import '../t07_support.dart';

class KeyNotifier extends PollNotifier<WifiKey> {
  @override
  PollSpec<WifiKey> get spec => PollSpec<WifiKey>(
    method: 'wifi_key',
    screen: 'home',
    every: const Duration(seconds: 3),
    fetch: (source, rev) async => Reply<WifiKey>(
      data: WifiKey.fromJson({
        'id': 'x',
        'key': 'FakeKey-Secret99',
        'password': 'FakePass-77',
      }),
      same: false,
      rev: null,
      up: null,
      errors: const {},
      origin: Origin.agent,
      at: DateTime(2026),
    ),
    parse: WifiKey.fromJson,
    raw: (data) => data.raw,
  );
}

class OnceNotifier extends PollNotifier<Home> {
  @override
  PollSpec<Home> get spec => PollSpec<Home>(
    method: 'home',
    screen: 'once',
    every: const Duration(seconds: 3),
    polls: false,
    fetch: (source, rev) => source.home(rev: rev),
    parse: Home.fromJson,
    raw: (data) => data.raw,
  );
}

final onceProvider = AsyncNotifierProvider.autoDispose
    .family<OnceNotifier, Reply<Home>, String?>(OnceNotifier.new);

final keyProvider = AsyncNotifierProvider.autoDispose
    .family<KeyNotifier, Reply<WifiKey>, String?>(KeyNotifier.new);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late ReplyCache cache;
  late FakeSource source;
  late Timers timers;
  late ProviderContainer container;
  final now = DateTime(2026, 11, 28, 12);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('poll');
    cache = ReplyCache(root: () async => dir, clock: () => now);
    source = FakeSource();
    timers = Timers();
    container = pollContainer(source: source, cache: cache, timers: timers);
    container.listen(homeProvider('r1'), (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await settle();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  void show() => container.read(visibleProvider.notifier).show('home');
  void hide() => container.read(visibleProvider.notifier).hide('home');

  test('no cache stays loading until visible, then fetches', () async {
    await settle();
    expect(container.read(homeProvider('r1')).isLoading, isTrue);
    expect(source.homeCalls, 0);
    show();
    await settle();
    expect(source.homeCalls, 1);
    expect(container.read(homeProvider('r1')).value!.origin, Origin.agent);
    expect(timers.live!.after, const Duration(seconds: 3));
  });

  test('cache shows first, then live reply replaces it', () async {
    container.dispose();
    await cache.put(
      'r1',
      ReplyCache.key('home'),
      CachedReply(
        text: jsonEncode(fixtureData('home')),
        rev: 'old',
        at: now,
        origin: Origin.agent,
      ),
    );
    container = pollContainer(source: source, cache: cache, timers: timers);
    container.listen(homeProvider('r1'), (_, _) {});
    await settle();
    expect(container.read(homeProvider('r1')).value!.origin, Origin.cache);
    show();
    await settle();
    expect(source.revs.single, 'old');
    expect(container.read(homeProvider('r1')).value!.origin, Origin.agent);
  });

  test('same keeps data and only moves at', () async {
    show();
    await settle();
    final first = container.read(homeProvider('r1')).value!;
    source.same = true;
    source.now = now.add(const Duration(seconds: 3));
    timers.fire();
    await settle();
    final next = container.read(homeProvider('r1')).value!;
    expect(identical(next.data, first.data), isTrue);
    expect(next.at, source.now);
    expect(source.revs.last, 'rev1');
  });

  test('hiding stops timer without loading; resume fetches at once', () async {
    show();
    await settle();
    hide();
    await settle();
    expect(timers.live, isNull);
    expect(container.read(homeProvider('r1')).hasValue, isTrue);
    expect(container.read(homeProvider('r1')).isLoading, isFalse);
    container.read(foregroundProvider.notifier).set(false);
    show();
    await settle();
    expect(source.homeCalls, 1);
    container.read(foregroundProvider.notifier).set(true);
    await settle();
    expect(source.homeCalls, 2);
  });

  test('overlapping ticks are skipped', () async {
    show();
    await settle();
    for (var i = 0; i < 100 && timers.live == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    source.gate = Completer<void>();
    timers.fire();
    await settle();
    timers.fire();
    await settle();
    expect(source.homeCalls, 2);
    source.gate!.complete();
    await settle();
  });

  test('errors keep data, back off to 60 s and reset', () async {
    show();
    await settle();
    source.failWith = CoreError.timeout();
    final seen = <Duration>[];
    for (var i = 0; i < 7; i++) {
      timers.fire();
      await settle();
      seen.add(timers.live!.after);
    }
    expect(seen.first, const Duration(seconds: 6));
    expect(seen.last, const Duration(seconds: 60));
    final state = container.read(homeProvider('r1'));
    expect(state.hasError, isTrue);
    expect(state.hasValue, isTrue);
    source.failWith = null;
    timers.fire();
    await settle();
    timers.fire();
    await settle();
    expect(timers.live!.after, const Duration(seconds: 3));
  });

  test('wrong password stops polling', () async {
    show();
    await settle();
    source.failWith = CoreError.wrongPassword();
    timers.fire();
    await settle();
    expect(timers.live, isNull);
    expect(container.read(sessionProvider).value, isA<SessionFailed>());
  });

  test('refresh joins an in-flight fetch', () async {
    show();
    await settle();
    source.gate = Completer<void>();
    final a = container.read(homeProvider('r1').notifier).refresh();
    final b = container.read(homeProvider('r1').notifier).refresh();
    source.gate!.complete();
    await Future.wait([a, b]);
    expect(source.homeCalls, 2);
  });

  test('no secret ever reaches the cache folder', () async {
    container.listen(keyProvider('r1'), (_, _) {});
    show();
    await settle();
    expect(container.read(keyProvider('r1')).hasValue, isTrue);
    await cache.flush();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final file in dir.listSync(recursive: true).whereType<File>()) {
      final text = file.readAsStringSync();
      expect(text.contains('FakeKey-Secret99'), isFalse);
      expect(text.contains('FakePass-77'), isFalse);
    }
  });

  test('same reply after cache makes the origin live', () async {
    container.dispose();
    await cache.put(
      'r1',
      ReplyCache.key('home'),
      CachedReply(
        text: jsonEncode(fixtureData('home')),
        rev: 'old',
        at: now,
        origin: Origin.agent,
      ),
    );
    container = pollContainer(source: source, cache: cache, timers: timers);
    container.listen(homeProvider('r1'), (_, _) {});
    await settle();
    source.same = true;
    show();
    await settle();
    expect(container.read(homeProvider('r1')).value!.origin, Origin.agent);
  });

  test('another router starts with no previous value', () async {
    show();
    await settle();
    expect(container.read(homeProvider('r1')).hasValue, isTrue);
    hide();
    container.listen(homeProvider('r2'), (_, _) {});
    await settle();
    expect(container.read(homeProvider('r2')).hasValue, isFalse);
    await container.read(homeProvider('r1').notifier).refresh();
    expect(container.read(homeProvider('r1')).hasValue, isTrue);
  });

  test(
    'a provider that does not poll fetches once with nothing visible',
    () async {
      container.listen(onceProvider('r1'), (_, _) {});
      await settle();
      expect(source.homeCalls, 1);
      container.read(visibleProvider.notifier).show('other');
      await settle();
      container.read(foregroundProvider.notifier).set(false);
      container.read(foregroundProvider.notifier).set(true);
      await settle();
      expect(source.homeCalls, 1);
      expect(timers.live, isNull);
      await container.read(onceProvider('r1').notifier).refresh();
      expect(source.homeCalls, 2);
    },
  );
}
