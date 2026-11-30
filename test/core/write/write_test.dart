import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';

class FakeUbus implements Ubus {
  final List<String> calls = <String>[];
  final Map<String, Object> failures = <String, Object>{};
  final Map<String, List<Object>> failQueue = <String, List<Object>>{};
  bool hasConfirm = true;

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    final name = '$object.$method';
    calls.add(params.isEmpty ? name : '$name $params');
    final queued = failQueue[name];
    if (queued != null && queued.isNotEmpty) throw queued.removeAt(0);
    final failure = failures[name];
    if (failure != null) throw failure;
    if (name == 'uci.add') return <String, Object?>{'section': 'cfg01'};
    return <String, Object?>{};
  }

  @override
  Future<Json> list(String object) async {
    calls.add('list $object');
    return <String, Object?>{
      'uci': <String, Object?>{'apply': {}, if (hasConfirm) 'confirm': {}},
    };
  }
}

class _BrokenList implements Ubus {
  _BrokenList(this.inner);

  final FakeUbus inner;

  @override
  Future<Json> call(String o, String m, Json p, {Duration? timeout}) =>
      inner.call(o, m, p, timeout: timeout);

  @override
  Future<Json> list(String object) async => throw CoreError.unreachable();
}

void main() {
  group('WriteQueue', () {
    test('runs in order, one at a time', () async {
      final queue = WriteQueue();
      final log = <String>[];
      final gate = Completer<void>();
      final a = queue.run(() async {
        log.add('a start');
        await gate.future;
        log.add('a end');
      });
      final b = queue.run(() async => log.add('b'));
      await Future<void>.delayed(Duration.zero);
      expect(log, ['a start']);
      gate.complete();
      await Future.wait([a, b]);
      expect(log, ['a start', 'a end', 'b']);
    });

    test('a failing task does not block the next', () async {
      final queue = WriteQueue();
      final a = queue.run<void>(() async => throw StateError('x'));
      final b = queue.run(() async => 2);
      await expectLater(a, throwsStateError);
      expect(await b, 2);
    });

    test('close fails queued and new tasks with sessionLost', () async {
      final queue = WriteQueue();
      final gate = Completer<void>();
      final a = queue.run(() => gate.future);
      final b = queue.run(() async => 1);
      await Future<void>.delayed(Duration.zero);
      queue.close();
      final check = expectLater(
        b,
        throwsA(
          isA<CoreError>().having(
            (e) => e.kind,
            'kind',
            CoreErrorKind.sessionLost,
          ),
        ),
      );
      gate.complete();
      await a;
      await check;
      await expectLater(queue.run(() async => 1), throwsA(isA<CoreError>()));
    });
  });

  group('Uci', () {
    test('sends rpcd uci calls', () async {
      final ubus = FakeUbus();
      final uci = Uci(ubus);
      await uci.set('wireless', 'radio0', {'channel': '6'});
      expect(await uci.add('firewall', 'rule', values: {'name': 'x'}), 'cfg01');
      await uci.delete('firewall', 'cfg01');
      await uci.revert('wireless');
      await uci.commit('wireless');
      expect(ubus.calls.map((c) => c.split(' ').first), [
        'uci.set',
        'uci.add',
        'uci.delete',
        'uci.revert',
        'uci.commit',
      ]);
    });

    test('order sends the sections in the given order', () async {
      final ubus = FakeUbus();
      await Uci(ubus).order('firewall', ['a', 'b']);
      expect(ubus.calls.single, startsWith('uci.order'));
      expect(ubus.calls.single, contains('sections: [a, b]'));
    });
  });

  group('SafeApply', () {
    late FakeUbus ubus;
    late DateTime now;
    late int pins;
    late int signIns;
    late List<ApplyPending> seen;
    late SafeApply apply;

    SafeApply make({bool hold = false}) {
      final created = SafeApply(
        ubus: ubus,
        pin: () => pins++,
        unpin: () => pins--,
        signIn: () async => signIns++,
        now: () => now,
        sleep: hold
            ? (d) => Completer<void>().future
            : (d) async => now = now.add(d),
      );
      created.pending.listen(seen.add);
      return created;
    }

    setUp(() {
      ubus = FakeUbus();
      now = DateTime(2026, 11, 28);
      pins = 0;
      signIns = 0;
      seen = <ApplyPending>[];
      apply = make();
    });

    test('auto confirms on the first reachable check', () async {
      var pinnedDuring = false;
      ubus.failQueue['session.access'] = [CoreError.unreachable()];
      final result = apply.run(['wireless']);
      final outcome = await result;
      pinnedDuring = ubus.calls.contains('uci.confirm');
      expect(outcome, ApplyResult.done);
      expect(pinnedDuring, isTrue);
      expect(ubus.calls.first, 'list uci');
      expect(ubus.calls[1], contains('rollback: true'));
      expect(ubus.calls.where((c) => c == 'session.access').length, 2);
      expect(pins, 0);
      expect(seen.first.reachable, isFalse);
      expect(seen.first.secondsLeft, 55);
    });

    test('ask waits for keep, and keep needs reachable', () async {
      apply = make(hold: true);
      final result = apply.run(['wireless'], confirm: ConfirmStyle.ask);
      await Future<void>.delayed(Duration.zero);
      expect(ubus.calls.contains('uci.confirm'), isFalse);

      apply.keep();
      expect(await result, ApplyResult.done);
    });

    test('keep pressed while unreachable confirms once it answers', () async {
      ubus.failQueue['session.access'] = [
        CoreError.unreachable(),
        CoreError.unreachable(),
      ];
      apply = SafeApply(
        ubus: ubus,
        pin: () => pins++,
        unpin: () => pins--,
        signIn: () async => signIns++,
        now: () => now,
        sleep: (d) async {
          await Future<void>.delayed(Duration.zero);
          now = now.add(d);
        },
      );
      final result = apply.run(['wireless'], confirm: ConfirmStyle.ask);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(ubus.calls.contains('uci.confirm'), isFalse);
      apply.keep();
      expect(await result, ApplyResult.done);
      expect(ubus.calls.last, 'uci.confirm');
    });

    test('ask then undo rolls back', () async {
      apply = make(hold: true);
      final result = apply.run(['wireless'], confirm: ConfirmStyle.ask);
      await Future<void>.delayed(Duration.zero);
      apply.undo();
      expect(await result, ApplyResult.undone);
      expect(ubus.calls, contains('uci.rollback'));
      expect(ubus.calls.contains('uci.confirm'), isFalse);
    });

    test('deadline passes: rolled back and signs in again', () async {
      ubus.failures['session.access'] = CoreError.unreachable();
      final outcome = await apply.run(['network']);
      expect(outcome, ApplyResult.rolledBack);
      expect(signIns, 1);
      expect(pins, 0);
    });

    test(
      'confirm with connection error retries, status 5 is rolled back',
      () async {
        ubus.failQueue['uci.confirm'] = [CoreError.timeout()];
        expect(await apply.run(['network']), ApplyResult.done);
        ubus.calls.clear();
        ubus.failures['uci.confirm'] = CoreError.ubus(5);
        expect(await make().run(['network']), ApplyResult.rolledBack);
      },
    );

    test('nothing staged is done', () async {
      ubus.failures['uci.apply'] = CoreError.ubus(5);
      expect(await apply.run(['wireless']), ApplyResult.done);
      expect(pins, 0);
    });

    test('old rpcd without confirm applies unprotected', () async {
      ubus.hasConfirm = false;
      expect(await apply.run(['wireless']), ApplyResult.unprotected);
      expect(ubus.calls.last, contains('rollback: false'));
    });

    test('apply failure reverts every config and rethrows', () async {
      ubus.failures['uci.apply'] = CoreError.ubus(2);
      await expectLater(
        apply.run(['wireless', 'network']),
        throwsA(isA<CoreError>()),
      );
      expect(ubus.calls.where((c) => c.startsWith('uci.revert')).length, 2);
    });

    test('session is pinned while pending', () async {
      var maxPins = 0;
      final probe = SafeApply(
        ubus: ubus,
        pin: () => maxPins = ++pins,
        unpin: () => pins--,
        signIn: () async {},
        now: () => now,
        sleep: (d) async => now = now.add(d),
      );
      await probe.run(['wireless']);
      expect(maxPins, 1);
      expect(pins, 0);
    });

    test('direct mode applies without rollback', () async {
      expect(
        await apply.run(['wireless'], mode: ApplyMode.direct),
        ApplyResult.done,
      );
      expect(ubus.calls.contains('list uci'), isFalse);
      expect(ubus.calls.single, contains('rollback: false'));
    });
  });

  group('SafeApply edge cases', () {
    late FakeUbus ubus;
    late DateTime now;
    late int signIns;
    SafeApply make() => SafeApply(
      ubus: ubus,
      pin: () {},
      unpin: () {},
      signIn: () async => signIns++,
      now: () => now,
      sleep: (d) async => now = now.add(d),
    );

    setUp(() {
      ubus = FakeUbus();
      now = DateTime(2026, 11, 28);
      signIns = 0;
    });

    test('confirm denied after rpcd restart retries to rolledBack', () async {
      ubus.failures['uci.confirm'] = CoreError.denied();
      expect(await make().run(['network']), ApplyResult.rolledBack);
      expect(signIns, 1);
    });

    test('apply timing out in rollback mode is watched', () async {
      ubus.failQueue['uci.apply'] = [CoreError.timeout()];
      expect(await make().run(['network']), ApplyResult.done);
      expect(ubus.calls.any((c) => c.startsWith('uci.revert')), isFalse);
    });

    test('dropped apply ending rolledBack reverts staged configs', () async {
      ubus.failQueue['uci.apply'] = [CoreError.timeout()];
      ubus.failures['session.access'] = CoreError.unreachable();
      expect(await make().run(['network']), ApplyResult.rolledBack);
      expect(ubus.calls.any((c) => c.startsWith('uci.revert')), isTrue);
    });

    test('list failure reverts staged configs', () async {
      final broken = _BrokenList(ubus);
      final apply = SafeApply(
        ubus: broken,
        pin: () {},
        unpin: () {},
        signIn: () async {},
      );
      await expectLater(apply.run(['a', 'b']), throwsA(isA<CoreError>()));
      expect(ubus.calls.where((c) => c.startsWith('uci.revert')).length, 2);
    });
  });
}
