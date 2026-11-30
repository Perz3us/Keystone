// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/advanced_reboot/boot_facts.dart';
import 'package:keystone/modules/advanced_reboot/boot_options.dart';

enum BootAction { otherFirmware, powerOff }

enum _Sent { yes, no, stuck }

enum RunPhase {
  idle,
  preflight,
  executing,
  waitingForDisconnect,
  reconnecting,
  verifying,
  succeeded,
  failed,
  unknown,
}

class RunState {
  const RunState(this.phase, [this.message = '', this.reason]);

  final RunPhase phase;
  final String message;
  final String? reason;

  bool get idle => phase == RunPhase.idle;
  bool get failed => phase == RunPhase.failed;
  bool get busy => !idle && !terminal;
  bool get dispatching =>
      phase == RunPhase.preflight || phase == RunPhase.executing;
  bool get terminal =>
      phase == RunPhase.succeeded ||
      phase == RunPhase.failed ||
      phase == RunPhase.unknown;
}

typedef Prober = Future<bool> Function(Uri address);
typedef Waiter = Future<void> Function(Duration wait);

Future<bool> probeUbus(Uri address) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..badCertificateCallback = (_, _, _) => true;
  try {
    final request = await client.postUrl(address);
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'list', 'params': []}),
    );
    final reply = await request.close().timeout(const Duration(seconds: 4));
    await reply.drain<void>();
    return const {200, 400, 403}.contains(reply.statusCode);
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

bool _linkDropped(Object e) =>
    e is CoreError &&
    (e.kind == CoreErrorKind.unreachable ||
        e.kind == CoreErrorKind.timeout ||
        e.kind == CoreErrorKind.sessionLost);

Duration probeDelay(int attempt) => Duration(
  seconds: attempt == 1
      ? 3
      : attempt <= 3
      ? 5
      : attempt <= 5
      ? 8
      : 12,
);

const demoDone = 'This is a demo router, nothing was changed.';

class BootWriter {
  BootWriter({
    required this.queue,
    this.ubus,
    this.address,
    this.reviewer = false,
    this.source,
    this.probe = probeUbus,
    this.wait = Future<void>.delayed,
    this.attempts = 30,
  });

  factory BootWriter.of(Ref ref, {Waiter wait = Future<void>.delayed}) {
    final reviewer = ref.read(reviewerProvider);
    final session = ref.read(activeSessionProvider);
    final id = ref.read(activeRouterIdProvider);
    final routers = ref.read(routersProvider).valueOrNull?.routers ?? const [];
    Uri? address;
    for (final r in routers) {
      if (r.id == id) {
        address = Uri.parse('${r.https ? 'https' : 'http'}://${r.host}/ubus');
      }
    }
    return BootWriter(
      queue: ref.read(writeQueueProvider),
      ubus: session == null ? null : SessionUbus(session),
      address: address,
      reviewer: reviewer,
      source: reviewer ? ref.read(sourceProvider) : null,
      wait: wait,
    );
  }

  final WriteQueue queue;
  final Ubus? ubus;
  final Uri? address;
  final bool reviewer;
  final RouterSource? source;
  final Prober probe;
  final Waiter wait;
  final int attempts;

  Future<(BootFacts, BootOptions)> detect() async {
    const none = (BootFacts(failed: true), BootOptions());
    try {
      if (reviewer) {
        final status = (await source!.module('reboot')).data?.status ?? {};
        final facts = BootFacts.demo(status);
        return (
          facts,
          BootOptions(
            mechanism: status['switching'] == true ? Mechanism.bootPart : null,
            target: facts.other,
            powerOff: status['power_off'] == true,
          ),
        );
      }
      final bus = ubus;
      if (bus == null) return none;
      final reader = BootReader(bus);
      var facts = await reader.read();
      final options = BootOptions.decide(facts);
      if (options.canSwitch && facts.otherOs == null) {
        facts = facts.withOtherOs(await reader.otherOsFromPartition(facts));
      }
      return (facts, options);
    } catch (_) {
      return none;
    }
  }

  Future<bool> _online() async {
    final at = address;
    return at != null && await probe(at);
  }

  Future<int?> _exec(Ubus bus, String command, List<String> params) async {
    final reply = await bus.call('file', 'exec', {
      'command': command,
      'params': params,
    });
    return readInt(reply['code']);
  }

  Future<_Sent> _send(Ubus bus, BootAction action, BootOptions options) async {
    if (action == BootAction.powerOff) {
      try {
        return await _exec(bus, '/sbin/poweroff', const []) == 0
            ? _Sent.yes
            : _Sent.no;
      } catch (e) {
        if (_linkDropped(e)) return _Sent.yes;
        rethrow;
      }
    }
    var written = 0;
    try {
      for (final params in options.commands) {
        if (await _exec(bus, options.setenv!, params) != 0) break;
        written++;
      }
      if (written == options.commands.length && await _reboot(bus)) {
        return _Sent.yes;
      }
    } catch (e) {
      final dropped = _linkDropped(e);
      if (!await _undo(bus, options, dropped ? written + 1 : written)) {
        return _Sent.stuck;
      }
      if (dropped) return _Sent.no;
      rethrow;
    }
    return await _undo(bus, options, written) ? _Sent.no : _Sent.stuck;
  }

  Future<bool> _reboot(Ubus bus) async {
    try {
      await bus.call('system', 'reboot', const <String, Object?>{});
      return true;
    } catch (e) {
      if (_linkDropped(e)) return true;
    }
    try {
      return await _exec(bus, '/sbin/reboot', const []) == 0;
    } catch (e) {
      if (_linkDropped(e)) return true;
      rethrow;
    }
  }

  Future<bool> _undo(Ubus bus, BootOptions options, int count) async {
    for (final params in options.undo.take(count).toList().reversed) {
      try {
        if (await _exec(bus, options.setenv!, params) != 0) return false;
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  Future<void> run(
    BootAction action, {
    required BootOptions? options,
    required String? target,
    required void Function(RunState) emit,
    required bool Function() stopped,
  }) async {
    void fail(String message, String reason) =>
        emit(RunState(RunPhase.failed, message, reason));

    emit(const RunState(RunPhase.preflight, 'Checking the router first…'));
    if (reviewer) {
      await wait(const Duration(milliseconds: 300));
      if (!stopped()) emit(const RunState(RunPhase.succeeded, demoDone));
      return;
    }
    final bus = ubus;
    if (bus == null || options == null) {
      return fail(
        'Cannot execute: active session or capabilities missing.',
        'Missing router session or capabilities',
      );
    }
    final switching = action == BootAction.otherFirmware;
    final supported = switching ? options.canSwitch : options.powerOff;
    if (!supported) {
      final why = switching ? options.why : 'Power off is not supported';
      return fail('Operation rejected: $why', why);
    }
    if (switching && target == null) {
      return fail(
        'Target partition slot is not defined.',
        'Missing target partition identifier',
      );
    }

    emit(
      const RunState(RunPhase.executing, 'Sending the command to the router…'),
    );
    final _Sent sent;
    try {
      sent = await queue.run(() => _send(bus, action, options));
    } catch (e) {
      return fail('Reboot execution error: $e', '$e');
    }
    if (sent == _Sent.stuck) {
      return fail(
        'The restart was not sent, and the boot setting could not be put '
            'back. The router will start the other firmware the next time '
            'it restarts.',
        'Boot setting left switched without a restart',
      );
    }
    if (sent == _Sent.no) {
      return fail(
        "Couldn't send the command to the router.",
        'Router command submission rejected',
      );
    }
    if (stopped()) return;

    emit(
      RunState(
        RunPhase.waitingForDisconnect,
        switching
            ? 'Waiting for the router to restart…'
            : 'Waiting for the router to shut down…',
      ),
    );
    await wait(const Duration(seconds: 5));
    if (stopped()) return;

    if (!switching) {
      final online = await _online();
      if (stopped()) return;
      emit(
        online
            ? const RunState(
                RunPhase.unknown,
                'The power-off command was sent, but the router still answers. '
                    'It may be slow to shut down, or the hardware may not '
                    'support it.',
                'The router stayed online after the power-off command',
              )
            : const RunState(
                RunPhase.succeeded,
                'The router is off. Use its power button or unplug and replug '
                'it to turn it back on.',
              ),
      );
      return;
    }

    emit(
      const RunState(
        RunPhase.reconnecting,
        'The router is restarting. Waiting for it to come back…',
      ),
    );
    await wait(const Duration(seconds: 15));
    var back = false;
    for (var n = 1; n <= attempts; n++) {
      if (stopped()) return;
      emit(
        RunState(
          RunPhase.reconnecting,
          'Polling for router availability (attempt $n of $attempts)...',
        ),
      );
      if (await _online()) {
        back = true;
        break;
      }
      if (stopped()) return;
      await wait(probeDelay(n));
    }
    if (stopped()) return;
    if (!back) {
      return emit(
        const RunState(
          RunPhase.unknown,
          'Reboot was initiated, but the router did not become reachable '
              'within the timeout window. If you rebooted into an alternate '
              'firmware, it may have different network settings or IP '
              'address.',
          'Reconnection polling timed out',
        ),
      );
    }

    emit(
      const RunState(
        RunPhase.verifying,
        'The router is back. Checking which system started…',
      ),
    );
    String? slot;
    String why = 'Active slot could not be read after reconnection';
    try {
      slot = (await BootReader(bus).read()).active;
    } catch (e) {
      why = 'Post-boot verification query failed: $e';
    }
    if (stopped()) return;
    if (slot == target) {
      emit(
        RunState(
          RunPhase.succeeded,
          'Verification successful: router booted into Partition Slot '
          '$target.',
        ),
      );
    } else if (slot != null) {
      fail(
        'Reboot completed, but the router reverted to Partition Slot $slot '
            'instead of target Slot $target.',
        'Bootloader reverted to original partition',
      );
    } else {
      emit(
        RunState(
          RunPhase.unknown,
          'Router rebooted, but active partition could not be verified ($why).',
          why,
        ),
      );
    }
  }
}
