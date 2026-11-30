// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/advanced_reboot/boot_options.dart';
import 'package:keystone/modules/advanced_reboot/boot_runner.dart';

import 'fake_ubus.dart';

const _switch = BootOptions(
  mechanism: Mechanism.bootPartReady,
  target: '2',
  commands: [
    ['boot_part', '2'],
    ['boot_part_ready', '2'],
  ],
  undo: [
    ['boot_part', '1'],
    ['boot_part_ready', '1'],
  ],
  setenv: '/sbin/fw_setenv',
);

const _off = BootOptions(powerOff: true, why: 'nope');

class _Harness {
  _Harness(
    Answer answer, {
    List<bool> online = const [],
    this.reviewer = false,
    this.stopAfter,
  }) : ubus = FakeUbus(answer),
       _online = List.of(online);

  final FakeUbus ubus;
  final bool reviewer;
  final int? stopAfter;
  final List<bool> _online;
  final queue = WriteQueue();
  final states = <RunState>[];
  final waits = <Duration>[];
  int probes = 0;

  List<String> get messages => [for (final s in states) s.message];
  RunState get last => states.last;

  Future<void> run(
    BootAction action, {
    BootOptions? options = _switch,
    String? target = '2',
    bool session = true,
  }) {
    final writer = BootWriter(
      queue: queue,
      ubus: session ? ubus : null,
      address: Uri.parse('http://192.168.1.1/ubus'),
      reviewer: reviewer,
      probe: (_) async {
        probes++;
        return _online.isEmpty ? false : _online.removeAt(0);
      },
      wait: (d) async => waits.add(d),
    );
    return writer.run(
      action,
      options: options,
      target: target,
      emit: states.add,
      stopped: () => stopAfter != null && waits.length >= stopAfter!,
    );
  }
}

Object? _ok(String object, String method, Json params) =>
    method == 'exec' ? out('') : <String, Object?>{};

Answer _after(Answer base, {String? boot}) => (o, m, p) {
  if (o == 'system' && m == 'board') return {'board_name': 'a'};
  final key = FakeUbus.key(o, m, p);
  if (boot != null && key == 'stat /usr/sbin/fw_printenv') return {};
  if (boot != null && key == 'exec /usr/sbin/fw_printenv') {
    return out('boot_part=$boot\n');
  }
  return base(o, m, p);
};

void main() {
  group('refusals', () {
    test('no session', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.powerOff, session: false);
      expect(h.last.failed, isTrue);
      expect(
        h.last.message,
        'Cannot execute: active session or capabilities missing.',
      );
      expect(h.last.reason, 'Missing router session or capabilities');
      expect(h.ubus.calls, isEmpty);
    });

    test('no detection result', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.powerOff, options: null);
      expect(h.last.reason, 'Missing router session or capabilities');
    });

    test('unsupported action', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.otherFirmware, options: _off);
      expect(h.last.message, 'Operation rejected: nope');
      expect(h.last.reason, 'nope');
      final p = _Harness(_ok);
      await p.run(BootAction.powerOff, options: _switch);
      expect(p.last.message, startsWith('Operation rejected: '));
      expect(h.ubus.calls, isEmpty);
    });

    test('switch without target', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.otherFirmware, target: null);
      expect(h.last.message, 'Target partition slot is not defined.');
      expect(h.last.reason, 'Missing target partition identifier');
      expect(h.ubus.calls, isEmpty);
    });
  });

  group('commands', () {
    test('setenv with path and argv, then system reboot', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.otherFirmware);
      expect(h.ubus.calls.take(3), [
        'exec /sbin/fw_setenv boot_part 2',
        'exec /sbin/fw_setenv boot_part_ready 2',
        'system reboot',
      ]);
    });

    test('argv is sent as a list', () async {
      final params = <Object?>[];
      final h = _Harness((o, m, p) {
        if (m == 'exec') params.add(p['params']);
        return _ok(o, m, p);
      });
      await h.run(BootAction.otherFirmware);
      expect(params.first, ['boot_part', '2']);
    });

    test('/sbin/reboot when system reboot has no answer', () async {
      final h = _Harness((o, m, p) {
        if (o == 'system' && m == 'reboot') return CoreError.methodMissing();
        return _ok(o, m, p);
      });
      await h.run(BootAction.otherFirmware);
      expect(h.ubus.calls.take(4).last, 'exec /sbin/reboot');
      expect(h.messages, contains('Waiting for the router to restart…'));
    });

    test('a failed setenv stops before any reboot', () async {
      final h = _Harness((o, m, p) => m == 'exec' ? out('', 1) : {});
      await h.run(BootAction.otherFirmware);
      expect(h.ubus.calls, ['exec /sbin/fw_setenv boot_part 2']);
      expect(h.last.message, 'Couldn\'t send the command to the router.');
      expect(h.last.reason, 'Router command submission rejected');
    });

    test('a dropped link on setenv puts the old value back', () async {
      var first = true;
      final h = _Harness((o, m, p) {
        if (first) {
          first = false;
          return CoreError.timeout();
        }
        return _ok(o, m, p);
      });
      await h.run(BootAction.otherFirmware);
      expect(h.ubus.calls, [
        'exec /sbin/fw_setenv boot_part 2',
        'exec /sbin/fw_setenv boot_part 1',
      ]);
      expect(h.last.reason, 'Router command submission rejected');
    });

    test('a refused reboot puts every value back, last first', () async {
      final h = _Harness((o, m, p) {
        if (o == 'system') return CoreError.denied();
        if ((p['command'] as String?) == '/sbin/reboot') return out('', 1);
        return _ok(o, m, p);
      });
      await h.run(BootAction.otherFirmware);
      expect(h.ubus.calls.skip(4), [
        'exec /sbin/fw_setenv boot_part_ready 1',
        'exec /sbin/fw_setenv boot_part 1',
      ]);
      expect(h.last.message, 'Couldn\'t send the command to the router.');
    });

    test('says so when the old value cannot be put back', () async {
      final h = _Harness((o, m, p) {
        if (o == 'system') return CoreError.denied();
        final args = p['params'] as List?;
        if (args != null && args.length == 2 && args[1] == '1') {
          return out('', 1);
        }
        if ((p['command'] as String?) == '/sbin/reboot') return out('', 1);
        return _ok(o, m, p);
      });
      await h.run(BootAction.otherFirmware);
      expect(h.last.failed, isTrue);
      expect(h.last.reason, 'Boot setting left switched without a restart');
    });

    test('other setenv errors are execution errors', () async {
      final h = _Harness((o, m, p) => CoreError.denied());
      await h.run(BootAction.otherFirmware);
      expect(h.last.message, startsWith('Reboot execution error: '));
      expect(h.last.reason, CoreError.denied().toString());
    });

    test('power off runs /sbin/poweroff', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.powerOff, options: _off);
      expect(h.ubus.calls, ['exec /sbin/poweroff']);
    });

    test('a dropped link on reboot or power off counts as sent', () async {
      final h = _Harness((o, m, p) {
        if (o == 'system') return CoreError.unreachable();
        return _ok(o, m, p);
      });
      await h.run(BootAction.otherFirmware);
      expect(h.ubus.calls, isNot(contains('exec /sbin/reboot')));
      expect(h.last.failed, isFalse);

      final off = _Harness((o, m, p) => CoreError.sessionLost());
      await off.run(BootAction.powerOff, options: _off);
      expect(off.last.phase, RunPhase.succeeded);
    });

    test('all commands run inside one queue job', () async {
      final h = _Harness(_ok);
      var other = false;
      final blocker = h.queue.run(() async {
        other = true;
      });
      final run = h.run(BootAction.otherFirmware);
      final later = h.queue.run(() async {
        expect(h.ubus.calls.take(3).last, 'system reboot');
      });
      await Future.wait([blocker, run, later]);
      expect(other, isTrue);
    });
  });

  group('after the command', () {
    test('power off, router gone', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.powerOff, options: _off);
      expect(h.messages, [
        'Checking the router first…',
        'Sending the command to the router…',
        'Waiting for the router to shut down…',
        'The router is off. Use its power button or unplug and replug '
            'it to turn it back on.',
      ]);
      expect(h.waits, [const Duration(seconds: 5)]);
      expect(h.probes, 1);
    });

    test('power off, router still answers', () async {
      final h = _Harness(_ok, online: [true]);
      await h.run(BootAction.powerOff, options: _off);
      expect(h.last.phase, RunPhase.unknown);
      expect(
        h.last.reason,
        'The router stayed online after the power-off command',
      );
    });

    test('switch, never back', () async {
      final h = _Harness(_ok);
      await h.run(BootAction.otherFirmware);
      expect(h.probes, 30);
      expect(
        h.messages,
        contains('Polling for router availability (attempt 30 of 30)...'),
      );
      expect(h.waits.take(8), [
        const Duration(seconds: 5),
        const Duration(seconds: 15),
        const Duration(seconds: 3),
        const Duration(seconds: 5),
        const Duration(seconds: 5),
        const Duration(seconds: 8),
        const Duration(seconds: 8),
        const Duration(seconds: 12),
      ]);
      expect(h.last.phase, RunPhase.unknown);
      expect(h.last.reason, 'Reconnection polling timed out');
    });

    test('switch, verified', () async {
      final h = _Harness(_after(_ok, boot: '2'), online: [false, true]);
      await h.run(BootAction.otherFirmware);
      expect(h.messages.skip(2), [
        'Waiting for the router to restart…',
        'The router is restarting. Waiting for it to come back…',
        'Polling for router availability (attempt 1 of 30)...',
        'Polling for router availability (attempt 2 of 30)...',
        'The router is back. Checking which system started…',
        'Verification successful: router booted into Partition Slot 2.',
      ]);
      expect(h.last.phase, RunPhase.succeeded);
    });

    test('switch, reverted', () async {
      final h = _Harness(_after(_ok, boot: '1'), online: [true]);
      await h.run(BootAction.otherFirmware);
      expect(
        h.last.message,
        'Reboot completed, but the router reverted to Partition Slot 1 '
        'instead of target Slot 2.',
      );
      expect(h.last.reason, 'Bootloader reverted to original partition');
    });

    test('switch, slot unknown', () async {
      final h = _Harness(_after(_ok), online: [true]);
      await h.run(BootAction.otherFirmware);
      expect(h.last.phase, RunPhase.unknown);
      expect(
        h.last.message,
        'Router rebooted, but active partition could not be verified '
        '(Active slot could not be read after reconnection).',
      );
    });

    test('switch, re-read throws', () async {
      var rebooted = false;
      final h = _Harness((o, m, p) {
        if (o == 'system' && m == 'reboot') rebooted = true;
        if (rebooted && o == 'system' && m == 'board') {
          return CoreError.wrongPassword();
        }
        return _ok(o, m, p);
      }, online: [true]);
      await h.run(BootAction.otherFirmware);
      expect(h.last.phase, RunPhase.unknown);
      expect(
        h.last.reason,
        'Post-boot verification query failed: '
        '${CoreError.wrongPassword()}',
      );
    });

    test('closing the sheet stops the waits and probes', () async {
      final h = _Harness(_ok, stopAfter: 2);
      await h.run(BootAction.otherFirmware);
      expect(h.waits, hasLength(2));
      expect(h.probes, 0);
      expect(h.ubus.calls.take(3).last, 'system reboot');
      expect(h.last.phase, RunPhase.reconnecting);
    });
  });

  test('reviewer mode sends nothing', () async {
    final h = _Harness(_ok, reviewer: true);
    await h.run(BootAction.otherFirmware, session: false);
    expect(h.ubus.calls, isEmpty);
    expect(h.probes, 0);
    expect(h.waits, [const Duration(milliseconds: 300)]);
    expect(h.last.phase, RunPhase.succeeded);
    expect(h.last.message, demoDone);
    expect(demoDone, 'This is a demo router, nothing was changed.');
  });
}
