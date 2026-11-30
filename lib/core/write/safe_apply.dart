import 'dart:async';

import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/uci.dart';

enum ApplyMode { rollback, direct }

enum ConfirmStyle { auto, ask }

enum ApplyResult { done, unprotected, undone, rolledBack }

class ApplyPending {
  const ApplyPending(this.secondsLeft, this.reachable);

  final int secondsLeft;
  final bool reachable;
}

enum _Choice { none, keep, undo }

const Map<String, Object?> _noArgs = <String, Object?>{};

final Stopwatch _clock = Stopwatch()..start();
final DateTime _epoch = DateTime.now();

DateTime _monotonic() => _epoch.add(_clock.elapsed);

class SafeApply {
  SafeApply({
    required this.ubus,
    required this.pin,
    required this.unpin,
    required this.signIn,
    this.now = _monotonic,
    this.sleep = Future<void>.delayed,
    this.checkEvery = const Duration(seconds: 2),
  });

  factory SafeApply.forSession(Session session) => SafeApply(
    ubus: SessionUbus(session),
    pin: session.pinSession,
    unpin: session.unpinSession,
    signIn: session.signIn,
  );

  final Ubus ubus;
  final void Function() pin;
  final void Function() unpin;
  final Future<void> Function() signIn;
  final DateTime Function() now;
  final Future<void> Function(Duration) sleep;
  final Duration checkEvery;

  bool? _canConfirm;
  bool _dropped = false;
  _Choice _choice = _Choice.none;
  Completer<void> _nudge = Completer<void>();
  final _ticks = StreamController<ApplyPending>.broadcast();

  Stream<ApplyPending> get pending => _ticks.stream;

  void keep() => _pick(_Choice.keep);

  void undo() => _pick(_Choice.undo);

  void _pick(_Choice choice) {
    _choice = choice;
    if (!_nudge.isCompleted) _nudge.complete();
  }

  static bool _nothingPending(Object e) =>
      e is CoreError && e.kind == CoreErrorKind.ubus && e.ubusStatus == 5;

  static bool _linkDown(Object e) =>
      e is CoreError &&
      const {CoreErrorKind.unreachable, CoreErrorKind.timeout}.contains(e.kind);

  Future<bool> _hasConfirm() async {
    final cached = _canConfirm;
    if (cached != null) return cached;
    final listing = await ubus.list('uci');
    final inner = listing['uci'];
    final methods = inner is Map ? inner : listing;
    return _canConfirm = methods.containsKey('confirm');
  }

  static bool _lost(Object e) =>
      e is CoreError &&
      const {CoreErrorKind.sessionLost, CoreErrorKind.denied}.contains(e.kind);

  Future<void> _revert(List<String> configs) async {
    final uci = Uci(ubus);
    for (final name in configs) {
      await uci.revert(name).then((_) {}, onError: (Object _) {});
    }
  }

  Future<ApplyResult?> _apply(List<String> configs, Json args) async {
    try {
      await ubus.call('uci', 'apply', args);
      return null;
    } catch (e) {
      if (_nothingPending(e)) return ApplyResult.done;
      if (args['rollback'] == true && _linkDown(e)) {
        _dropped = true;
        return null;
      }
      await _revert(configs);
      rethrow;
    }
  }

  Future<ApplyResult> run(
    List<String> configs, {
    ApplyMode mode = ApplyMode.rollback,
    ConfirmStyle confirm = ConfirmStyle.auto,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final direct = mode == ApplyMode.direct;
    var protectedApply = false;
    if (!direct) {
      try {
        protectedApply = await _hasConfirm();
      } catch (_) {
        await _revert(configs);
        rethrow;
      }
    }
    if (!protectedApply) {
      final early = await _apply(configs, {'rollback': false});
      return early ?? (direct ? ApplyResult.done : ApplyResult.unprotected);
    }
    _choice = _Choice.none;
    _dropped = false;
    _nudge = Completer<void>();
    final deadline = now().add(timeout - const Duration(seconds: 5));
    final early = await _apply(configs, {
      'rollback': true,
      'timeout': timeout.inSeconds,
    });
    if (early != null) return early;
    pin();
    final ApplyResult outcome;
    try {
      outcome = await _watch(deadline, confirm);
    } finally {
      unpin();
    }
    if (outcome == ApplyResult.rolledBack) {
      if (_dropped) await _revert(configs);
      await signIn().then((_) {}, onError: (Object _) {});
    }
    return outcome;
  }

  Future<ApplyResult> _watch(DateTime deadline, ConfirmStyle style) async {
    var answering = false;
    for (;;) {
      final remaining = deadline.difference(now());
      if (remaining <= Duration.zero) return ApplyResult.rolledBack;
      final seconds = (remaining.inMilliseconds + 999) ~/ 1000;
      _ticks.add(ApplyPending(seconds, answering));
      if (_choice == _Choice.undo) {
        await ubus
            .call('uci', 'rollback', _noArgs)
            .then((_) {}, onError: (Object _) {});
        return ApplyResult.undone;
      }
      final keepNow = style == ConfirmStyle.auto || _choice == _Choice.keep;
      if (answering && keepNow) {
        try {
          await ubus.call('uci', 'confirm', _noArgs);
          return ApplyResult.done;
        } catch (e) {
          if (_nothingPending(e)) return ApplyResult.rolledBack;
          if (!_linkDown(e) && !_lost(e)) rethrow;
          answering = false;
        }
      }
      if (_nudge.isCompleted) _nudge = Completer<void>();
      await Future.any<void>([sleep(checkEvery), _nudge.future]);
      if (_choice != _Choice.undo) answering = await _answers();
    }
  }

  Future<bool> _answers() async {
    try {
      await ubus.call('session', 'access', _noArgs);
      return true;
    } catch (e) {
      return !_linkDown(e);
    }
  }

  void dispose() => _ticks.close();
}
