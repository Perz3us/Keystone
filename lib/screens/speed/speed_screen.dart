// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/screens/speed/speed_test.dart';
import 'package:keystone/screens/speed/speed_view.dart';
import 'package:keystone/utils/error_words.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const String _binary = '/usr/bin/ookla-speedtest';
const String _outFile = '/tmp/keystone_speedtest.jsonl';
const String _errFile = '/tmp/keystone_speedtest.err';
const String _historyKey = 'speed_history';
const int _historyMax = 10;

class SpeedScreen extends ConsumerStatefulWidget {
  const SpeedScreen({
    super.key,
    this.pollEvery = const Duration(milliseconds: 400),
    this.limit = const Duration(minutes: 2),
  });

  final Duration pollEvery;
  final Duration limit;

  @override
  ConsumerState<SpeedScreen> createState() => _SpeedScreenState();
}

class _SpeedScreenState extends ConsumerState<SpeedScreen> {
  bool _available = false;
  SpeedTestProgress? _progress;
  List<SpeedResult> _saved = const [];
  DateTime? _finishedAt;
  int _round = 0;
  Timer? _deadline;
  bool _overdue = false;
  int _lastLength = -1;
  int _stalled = 0;
  Completer<void>? _foregroundAgain;
  Timer? _nap;
  Completer<void>? _napDone;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open());
    });
  }

  @override
  void dispose() {
    _round++;
    _deadline?.cancel();
    _nap?.cancel();
    for (final wait in [_napDone, _foregroundAgain]) {
      if (wait != null && !wait.isCompleted) wait.complete();
    }
    super.dispose();
  }

  Session? get _session => ref.read(activeSessionProvider);

  Future<String> _sh(String script) async {
    final session = _session;
    if (session == null) throw StateError('no session');
    final reply = await session.call('file', 'exec', <String, Object?>{
      'command': '/bin/sh',
      'params': <String>['-c', script],
    });
    return reply['stdout']?.toString() ?? '';
  }

  Future<String> _read(String path) async {
    final session = _session;
    if (session == null) throw StateError('no session');
    final reply = await session.call('file', 'read', <String, Object?>{
      'path': path,
    });
    return reply['data']?.toString() ?? '';
  }

  Future<void> _open() async {
    final round = ++_round;
    _deadline?.cancel();
    setState(() {
      _available = false;
      _progress = null;
      _finishedAt = null;
    });
    if (_session == null) return;
    try {
      final out = await _sh(
        '[ -x $_binary ] && echo yes; pidof ookla-speedtest || :',
      );
      if (!mounted || round != _round) return;
      final lines = out.split('\n').map((l) => l.trim());
      final present = lines.contains('yes');
      final running = lines.any((l) => RegExp(r'^\d+( \d+)*$').hasMatch(l));
      setState(() {
        _available = present;
        if (present && running) _progress = const SpeedTestProgress();
      });
      if (present && running) _follow(round);
    } catch (_) {
      if (mounted && round == _round) setState(() => _available = false);
    }
  }

  Future<void> _start() async {
    final round = ++_round;
    _deadline?.cancel();
    setState(() {
      _progress = const SpeedTestProgress();
      _finishedAt = null;
    });
    try {
      await ref
          .read(writeQueueProvider)
          .run(
            () => _sh(
              'echo > $_outFile; echo > $_errFile; '
              'run=\'$_binary --accept-license --accept-gdpr --format=jsonl '
              '--progress=yes </dev/null >>$_outFile 2>>$_errFile '
              '|| echo "Speed test exited with status \$?" >>$_errFile\'; '
              'if command -v start-stop-daemon >/dev/null; then '
              'rm -f /tmp/keystone_speedtest.pid; '
              'start-stop-daemon -S -b -m -p /tmp/keystone_speedtest.pid '
              '-x /bin/sh -- -c "\$run"; '
              'else /bin/sh -c "\$run" </dev/null >/dev/null 2>&1 & fi',
            ),
          );
    } catch (error) {
      if (!mounted || round != _round) return;
      setState(
        () =>
            _progress = const SpeedTestProgress().failedWith(errorWords(error)),
      );
      return;
    }
    if (!mounted || round != _round) return;
    _follow(round);
  }

  Future<void> _cancel() async {
    _round++;
    _deadline?.cancel();
    setState(() => _progress = null);
    try {
      await ref
          .read(writeQueueProvider)
          .run(
            () => _sh('killall ookla-speedtest; : > $_outFile; : > $_errFile'),
          );
    } catch (_) {}
  }

  void _follow(int round) {
    _overdue = false;
    _lastLength = -1;
    _stalled = 0;
    _deadline?.cancel();
    _deadline = Timer(widget.limit, () => _overdue = true);
    unawaited(_loop(round));
  }

  Future<void> _loop(int round) async {
    while (mounted && round == _round) {
      if (!ref.read(foregroundProvider)) {
        final wake = _foregroundAgain ??= Completer<void>();
        await wake.future;
        continue;
      }
      try {
        final out = _lastLength > 0
            ? await _read(_outFile)
            : await _read(_outFile).catchError((Object _) => '');
        if (!mounted || round != _round) return;
        _stalled = out.length == _lastLength ? _stalled + 1 : 0;
        _lastLength = out.length;
        final starting = _progress?.phase == SpeedPhase.starting;
        final err = starting || _stalled >= 3
            ? await _read(_errFile).catchError((Object _) => '')
            : '';
        if (!mounted || round != _round) return;
        final next = SpeedTestProgress.parse(out, errors: err);
        if (await _show(next, round)) return;
      } catch (_) {
        if (!mounted || round != _round) return;
        if (_expire()) return;
      }
      await _rest(widget.pollEvery);
    }
  }

  Future<void> _rest(Duration span) {
    final done = Completer<void>();
    _napDone = done;
    _nap = Timer(span, done.complete);
    return done.future;
  }

  bool _expire() {
    final current = _progress;
    if (!_overdue || current == null || !current.running) return false;
    setState(
      () => _progress = current.failedWith(
        'The router stopped answering during the test.',
      ),
    );
    return true;
  }

  Future<bool> _show(SpeedTestProgress next, int round) async {
    setState(() => _progress = next);
    if (next.phase == SpeedPhase.done) {
      _deadline?.cancel();
      await _remember(next);
      return true;
    }
    if (next.phase == SpeedPhase.failed) {
      _deadline?.cancel();
      return true;
    }
    return _expire();
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final found = <SpeedResult>[];
      for (final text in prefs.getStringList(_historyKey) ?? const []) {
        try {
          found.add(
            SpeedResult.fromJson(
              Map<String, Object?>.from(jsonDecode(text) as Map),
            ),
          );
        } catch (_) {}
      }
      if (mounted) setState(() => _saved = found);
    } catch (_) {}
  }

  Future<void> _remember(SpeedTestProgress done) async {
    final entry = SpeedResult(
      at: DateTime.now(),
      downMbps: done.downMbps ?? 0,
      upMbps: done.upMbps ?? 0,
      pingMs: done.pingMs,
      server: done.server,
      routerId: ref.read(activeRouterIdProvider),
    );
    final all = <SpeedResult>[entry, ..._saved].take(_historyMax).toList();
    if (mounted) {
      setState(() {
        _saved = all;
        _finishedAt = entry.at;
      });
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_historyKey, [
        for (final item in all) jsonEncode(item.toJson()),
      ]);
    } catch (_) {}
  }

  bool _mobileData() {
    final info = ref.watch(capsProvider).valueOrNull?.info.data;
    if (info == null) return false;
    final modem = info.modem;
    return (modem != ModemSource.none && modem != ModemSource.unknown) ||
        info.modems.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(activeRouterIdProvider, (before, after) {
      if (before != after) unawaited(_open());
    });
    ref.listen<bool>(foregroundProvider, (_, now) {
      if (!now) return;
      final wake = _foregroundAgain;
      _foregroundAgain = null;
      if (wake != null && !wake.isCompleted) wake.complete();
    });
    final routerId = ref.watch(activeRouterIdProvider);
    final history = [
      for (final entry in _saved)
        if ((entry.routerId == null || entry.routerId == routerId) &&
            entry.at != _finishedAt)
          entry,
    ];
    return KsPage(
      title: 'Speed test',
      body: SpeedView(
        progress: _progress,
        available: _available,
        mobileData: _mobileData(),
        history: history,
        onStart: _start,
        onCancel: _cancel,
      ),
    );
  }
}
