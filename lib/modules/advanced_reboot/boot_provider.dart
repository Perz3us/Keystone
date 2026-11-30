// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/modules/advanced_reboot/boot_facts.dart';
import 'package:keystone/modules/advanced_reboot/boot_options.dart';
import 'package:keystone/modules/advanced_reboot/boot_runner.dart';

class BootState {
  const BootState({
    this.detecting = true,
    this.facts,
    this.options,
    this.run = const RunState(RunPhase.idle),
  });

  final bool detecting;
  final BootFacts? facts;
  final BootOptions? options;
  final RunState run;

  BootState copyWith({RunState? run}) => BootState(
    detecting: detecting,
    facts: facts,
    options: options,
    run: run ?? this.run,
  );
}

class BootOptionsNotifier
    extends AutoDisposeFamilyNotifier<BootState, String?> {
  late BootWriter _writer;
  bool _disposed = false;

  @override
  BootState build(String? routerId) {
    ref.onDispose(() => _disposed = true);
    _writer = BootWriter.of(ref);
    unawaited(_detect());
    return const BootState();
  }

  Future<void> _detect() async {
    final (facts, options) = await _writer.detect();
    if (_disposed) return;
    state = BootState(detecting: false, facts: facts, options: options);
  }

  Future<void> run(BootAction action, {String? target}) => _writer.run(
    action,
    options: state.detecting ? null : state.options,
    target: target,
    emit: (run) {
      if (!_disposed) state = state.copyWith(run: run);
    },
    stopped: () => _disposed,
  );
}

final bootOptionsProvider = NotifierProvider.autoDispose
    .family<BootOptionsNotifier, BootState, String?>(BootOptionsNotifier.new);
