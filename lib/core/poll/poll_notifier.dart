import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/decode.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/link.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';

typedef TimerFactory = Timer Function(Duration after, void Function() run);

final pollTimerProvider = Provider<TimerFactory>((ref) => Timer.new);

class PollSpec<T> {
  const PollSpec({
    required this.method,
    required this.screen,
    required this.every,
    required this.fetch,
    required this.parse,
    required this.raw,
    this.params = const <String, Object?>{},
    this.cacheable = true,
    this.polls = true,
  });

  final String method;
  final Map<String, Object?> params;
  final String screen;
  final Duration every;
  final bool cacheable;
  final bool polls;
  final Future<Reply<T>> Function(RouterSource source, String? rev) fetch;
  final T Function(Map<String, Object?> json) parse;
  final Map<String, Object?> Function(T data) raw;
}

const Duration maxBackoff = Duration(seconds: 60);

const Set<CoreErrorKind> _fatal = <CoreErrorKind>{
  CoreErrorKind.wrongPassword,
  CoreErrorKind.certUntrusted,
  CoreErrorKind.certChanged,
};

const Set<CoreErrorKind> _offline = <CoreErrorKind>{
  CoreErrorKind.unreachable,
  CoreErrorKind.timeout,
};

class Poller<T> {
  Poller(this._ref, this.spec, this._routerId, this._get, this._set);

  final Ref<Object?> _ref;
  final PollSpec<T> spec;
  final String? _routerId;
  final AsyncValue<Reply<T>> Function() _get;
  final void Function(AsyncValue<Reply<T>> value) _set;

  RouterSource? _source;
  Timer? _timer;
  Future<void>? _inflight;
  Completer<Reply<T>>? _first;
  String? _rev;
  int _failures = 0;
  bool _stopped = false;
  bool _disposed = false;
  bool _ready = false;
  bool _loadedOnce = false;
  int _generation = 0;

  String get _cacheKey => ReplyCache.key(spec.method, spec.params);

  Duration get interval {
    if (_failures == 0) return spec.every;
    final cap = spec.every > maxBackoff ? spec.every : maxBackoff;
    final grown = spec.every * (1 << (_failures > 6 ? 6 : _failures));
    return grown > cap ? cap : grown;
  }

  Future<Reply<T>> start() async {
    _ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _timer = null;
    });
    try {
      _source = _ref.watch(sourceProvider);
    } catch (_) {
      _source = null;
    }
    final id = _routerId;
    if (id != null) _generation = _ref.read(replyCacheProvider).generation(id);
    _ref.listen<Set<String>>(visibleProvider, (_, _) => _update());
    _ref.listen<bool>(foregroundProvider, (_, _) => _update());
    final cached = await _readCache();
    if (_disposed) throw CoreError.sessionLost();
    _ready = true;
    if (cached != null) {
      _rev = cached.rev;
      scheduleMicrotask(_update);
      return cached;
    }
    if (_source == null) throw CoreError.sessionLost();
    final first = Completer<Reply<T>>();
    _first = first;
    scheduleMicrotask(_update);
    return first.future;
  }

  Future<Reply<T>?> _readCache() async {
    final routerId = _routerId;
    if (routerId == null || !spec.cacheable) return null;
    try {
      final cache = _ref.read(replyCacheProvider);
      final entry = await cache.read(routerId, _cacheKey);
      if (entry == null) return null;
      final model = await decodeModel(entry.text, spec.parse);
      return Reply<T>(
        data: model,
        same: false,
        rev: entry.rev,
        up: null,
        errors: const {},
        origin: Origin.cache,
        at: entry.at,
      );
    } catch (_) {
      return null;
    }
  }

  bool get _canPoll =>
      _ready &&
      !_disposed &&
      !_stopped &&
      _source != null &&
      _ref.read(foregroundProvider) &&
      (!spec.polls || _ref.read(visibleProvider).contains(spec.screen));

  void _update() {
    if (_disposed) return;
    if (!_canPoll) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null) return;
    if (!spec.polls) {
      if (_loadedOnce) return;
      _loadedOnce = true;
    }
    _tick();
  }

  void _tick() {
    _timer = null;
    if (!_canPoll) return;
    if (spec.polls) _timer = _ref.read(pollTimerProvider)(interval, _tick);
    if (_inflight == null) unawaited(_fetch());
  }

  Future<void> refresh() => _inflight ?? _fetch();

  Future<void> _fetch() {
    final source = _source;
    if (source == null || _disposed) return Future<void>.value();
    final run = _run(source);
    _inflight = run;
    return run.whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
  }

  Reply<T>? get _current {
    final first = _first;
    if (first != null && !first.isCompleted) return null;
    return _get().valueOrNull;
  }

  Future<void> _run(RouterSource source) async {
    final current = _current;
    final before = _failures;
    try {
      final reply = await spec.fetch(source, current == null ? null : _rev);
      if (_disposed) return;
      _failures = 0;
      _ref.read(linkProvider.notifier).ok(_routerId);
      final shown = _merge(reply, current);
      if (shown == null) {
        _rev = null;
        return;
      }
      _rev = shown.rev;
      _deliver(AsyncData<Reply<T>>(shown));
      unawaited(_store(shown, reply.same));
    } catch (error, stack) {
      if (_disposed) return;
      _failures++;
      if (error is CoreError && _offline.contains(error.kind)) {
        _ref.read(linkProvider.notifier).failed(_routerId);
      }
      if (error is CoreError && _fatal.contains(error.kind)) {
        _stopped = true;
        _timer?.cancel();
        _timer = null;
        _ref.read(sessionProvider.notifier).reportFailure(error);
      }
      _deliver(AsyncError<Reply<T>>(error, stack));
    } finally {
      if (_failures != before) _retime();
    }
  }

  void _retime() {
    final timer = _timer;
    if (timer == null || _disposed || !spec.polls) return;
    timer.cancel();
    _timer = _ref.read(pollTimerProvider)(interval, _tick);
  }

  Reply<T>? _merge(Reply<T> reply, Reply<T>? current) {
    if (!reply.same) return reply;
    if (current == null || current.data == null) return null;
    return Reply<T>(
      data: current.data,
      same: true,
      rev: reply.rev ?? current.rev,
      up: reply.up ?? current.up,
      errors: reply.errors,
      origin: reply.origin,
      at: reply.at,
    );
  }

  void _deliver(AsyncValue<Reply<T>> value) {
    final first = _first;
    if (first != null && !first.isCompleted) {
      _first = null;
      if (value case AsyncData<Reply<T>>(:final value)) {
        first.complete(value);
      } else if (value case AsyncError<Reply<T>>(
        :final error,
        :final stackTrace,
      )) {
        first.completeError(error, stackTrace);
      }
      return;
    }
    if (value is AsyncError<Reply<T>>) {
      _set(value.copyWithPrevious(_get()));
    } else {
      _set(value);
    }
  }

  Future<void> _store(Reply<T> reply, bool same) async {
    final routerId = _routerId;
    final data = reply.data;
    if (routerId == null || data == null || !spec.cacheable) return;
    if (!ReplyCache.cacheable(spec.method, spec.params, reply.origin)) return;
    final cache = _ref.read(replyCacheProvider);
    if (same) {
      cache.touch(
        routerId,
        _cacheKey,
        reply.at,
        rev: reply.rev,
        generation: _generation,
      );
      return;
    }
    await cache.put(
      routerId,
      _cacheKey,
      CachedReply(
        raw: spec.raw(data),
        rev: reply.rev,
        at: reply.at,
        origin: reply.origin,
      ),
      generation: _generation,
    );
  }
}

typedef PollArg<A> = (String?, A);

abstract class PollNotifier<T>
    extends AutoDisposeFamilyAsyncNotifier<Reply<T>, String?> {
  late Poller<T> _poller;

  PollSpec<T> get spec;

  @override
  Future<Reply<T>> build(String? arg) {
    _poller = Poller<T>(ref, spec, arg, () => state, (value) => state = value);
    return _poller.start();
  }

  Future<void> refresh() => _poller.refresh();
}

abstract class PollFamilyNotifier<T, A>
    extends AutoDisposeFamilyAsyncNotifier<Reply<T>, PollArg<A>> {
  late Poller<T> _poller;

  PollSpec<T> specFor(A arg);

  @override
  Future<Reply<T>> build(PollArg<A> arg) {
    _poller = Poller<T>(
      ref,
      specFor(arg.$2),
      arg.$1,
      () => state,
      (value) => state = value,
    );
    return _poller.start();
  }

  Future<void> refresh() => _poller.refresh();
}
