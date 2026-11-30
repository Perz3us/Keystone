// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/devices.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/diagnostics/net_check.dart';
import 'package:keystone/modules/diagnostics/report.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';

typedef Waiter = Future<void> Function(Duration wait);

class TroubleshootRunner {
  TroubleshootRunner({
    required this.queue,
    this.source,
    this.ubus,
    this.reviewer = false,
    this.host,
    this.wait = Future<void>.delayed,
  });

  factory TroubleshootRunner.of(Ref ref) {
    final reviewer = ref.read(reviewerProvider);
    final session = ref.read(activeSessionProvider);
    final id = ref.read(activeRouterIdProvider);
    RouterSource? source;
    try {
      source = ref.read(sourceProvider);
    } catch (_) {
      source = null;
    }
    String? host;
    for (final r
        in ref.read(routersProvider).valueOrNull?.routers ?? const []) {
      if (r.id == id) host = cleanHost(r.host);
    }
    return TroubleshootRunner(
      queue: ref.read(writeQueueProvider),
      source: source,
      ubus: reviewer || session == null ? null : SessionUbus(session),
      reviewer: reviewer,
      host: reviewer ? '192.168.1.1' : host,
    );
  }

  final WriteQueue queue;
  final RouterSource? source;
  final Ubus? ubus;
  final bool reviewer;
  final String? host;
  final Waiter wait;

  Tools? get tools {
    final from = source;
    if (from == null || (!reviewer && ubus == null)) return null;
    return Tools(from, ubus: reviewer ? null : ubus);
  }

  Future<({bool ok, String message})?> clearCache() async {
    if (reviewer) {
      await wait(const Duration(milliseconds: 300));
      return (ok: true, message: '');
    }
    final bus = ubus;
    if (bus == null) return null;
    try {
      await queue.run(() => _flush(bus));
      return (ok: true, message: '');
    } catch (error) {
      return (
        ok: false,
        message: "Couldn't clear the name cache: ${errorText(error)}",
      );
    }
  }

  Future<void> _flush(Ubus bus) async {
    Object? failure;
    var answered = false;
    Future<Json?> send(String object, String method, Json params) async {
      try {
        final reply = await bus.call(object, method, params);
        answered = true;
        return reply;
      } catch (error) {
        failure = error;
        return null;
      }
    }

    final list = await send('rc', 'list', {});
    var flushed = false;
    for (final (name, action) in const [
      ('dnsmasq', 'reload'),
      ('unbound', 'reload'),
      ('smartdns', 'reload'),
      ('adguardhome', 'restart'),
    ]) {
      final entry = readMap(list?[name]);
      if (entry == null) continue;
      final on =
          entry['running'] == true ||
          (name == 'dnsmasq' && entry['enabled'] == true);
      if (on &&
          await send('rc', 'init', {'name': name, 'action': action}) != null) {
        flushed = true;
      }
    }
    if (!flushed) {
      flushed =
          await send('rc', 'init', {'name': 'dnsmasq', 'action': 'reload'}) !=
          null;
    }
    if (!flushed) {
      await send('file', 'exec', {
        'command': '/bin/killall',
        'params': ['-HUP', 'dnsmasq'],
      });
    }
    if (!answered) throw failure!;
  }

  Future<String?> _ip(Tools tools, List<String> params) async {
    for (final path in const ['/sbin/ip', '/usr/sbin/ip']) {
      try {
        final (output, code) = await tools.exec(path, params);
        if (code == 0) return output;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Future<List<NeighbourRow>?> _neighbours(Tools tools) async {
    final text = await _ip(tools, const ['neigh', 'show']);
    List<Neigh>? found = text == null ? null : parseNeighbours(text);
    if (found == null) {
      try {
        final arp = readString(
          (await ubus!.call('file', 'read', {'path': '/proc/net/arp'}))['data'],
        );
        if (arp != null) found = parseArp(arp);
      } catch (_) {
        found = null;
      }
    }
    if (found == null) return null;
    return [
      for (final n in found)
        NeighbourRow(n.addr, mac: n.mac, iface: n.dev, state: n.state),
    ];
  }

  Future<ModuleData?> diagnostics() async {
    try {
      return (await source?.module('diagnostics'))?.data;
    } catch (_) {
      return null;
    }
  }

  Future<NetTables?> tables([Future<ModuleData?>? module]) async {
    final t = tools;
    if (t == null) return null;
    module ??= diagnostics();
    final direct = t.ubus != null;
    final routeText = direct
        ? _ip(t, const ['-4', 'route', 'show', 'table', 'all'])
        : Future<String?>.value();
    final neighbours = direct
        ? _neighbours(t)
        : Future<List<NeighbourRow>?>.value();
    final data = await module;
    final text = await routeText;
    final routes = text == null ? const <RouteRow>[] : ipRoutes(text);
    return NetTables(
      routes: routes.isNotEmpty ? routes : moduleRoutes(data),
      neighbours: await neighbours ?? moduleNeighbours(data),
      conntrack: moduleConntrack(data),
    );
  }

  Future<String?> report() async {
    final t = tools;
    if (t == null) return null;
    try {
      final module = diagnostics();
      return await buildReport(
        tools: t,
        tables: tables(module),
        diagnostics: module,
        host: host ?? '192.168.1.1',
      );
    } catch (_) {
      return null;
    }
  }
}

String toolError(Object error, String tool) =>
    error is CoreError &&
        error.kind == CoreErrorKind.agent &&
        error.agentCode == AgentErrorCode.badParam
    ? "That isn't a valid name or address."
    : "The router didn't run it: $tool";

const Object _keep = Object();

class TroubleshootState {
  const TroubleshootState({
    this.running = false,
    this.progress = 0,
    this.step,
    this.report,
    this.error,
    this.pinging = false,
    this.tracing = false,
    this.lookingUp = false,
    this.ping,
    this.trace,
    this.lookup,
  });

  final bool running;
  final double progress;
  final String? step;
  final CheckReport? report;
  final String? error;
  final bool pinging;
  final bool tracing;
  final bool lookingUp;
  final PingResult? ping;
  final TraceResult? trace;
  final LookupResult? lookup;

  TroubleshootState copyWith({
    bool? running,
    double? progress,
    Object? step = _keep,
    Object? report = _keep,
    Object? error = _keep,
    bool? pinging,
    bool? tracing,
    bool? lookingUp,
    PingResult? ping,
    TraceResult? trace,
    LookupResult? lookup,
  }) => TroubleshootState(
    running: running ?? this.running,
    progress: progress ?? this.progress,
    step: identical(step, _keep) ? this.step : step as String?,
    report: identical(report, _keep) ? this.report : report as CheckReport?,
    error: identical(error, _keep) ? this.error : error as String?,
    pinging: pinging ?? this.pinging,
    tracing: tracing ?? this.tracing,
    lookingUp: lookingUp ?? this.lookingUp,
    ping: ping ?? this.ping,
    trace: trace ?? this.trace,
    lookup: lookup ?? this.lookup,
  );
}

class TroubleshootNotifier extends FamilyNotifier<TroubleshootState, String?> {
  bool _disposed = false;
  int _run = 0;
  int _cancelled = -1;

  @override
  TroubleshootState build(String? routerId) {
    ref.onDispose(() => _disposed = true);
    return const TroubleshootState();
  }

  void _set(TroubleshootState next) {
    if (!_disposed) state = next;
  }

  Future<void> runCheck() async {
    if (state.running) return;
    final tools = TroubleshootRunner.of(ref).tools;
    if (tools == null) {
      state = state.copyWith(
        error: 'Router connection is unavailable or not authenticated.',
      );
      return;
    }
    final run = ++_run;
    bool live() => !_disposed && run == _run;
    state = state.copyWith(
      running: true,
      progress: 0.05,
      step: 'Starting the checks…',
      error: null,
    );
    try {
      final report = await NetCheck(
        tools,
        onStep: (progress, title) {
          if (live() && _cancelled != run) {
            state = state.copyWith(progress: progress, step: title);
          }
        },
        stopped: () => _disposed || _cancelled == run,
      ).run();
      if (!live()) return;
      state = state.copyWith(
        running: false,
        progress: 1,
        step: null,
        report: report,
      );
    } catch (error) {
      if (!live()) return;
      state = state.copyWith(
        running: false,
        error: "Couldn't finish: ${errorText(error)}",
      );
    }
  }

  Future<({bool ok, String message})?> clearCache() =>
      TroubleshootRunner.of(ref).clearCache();

  Future<String?> report() => TroubleshootRunner.of(ref).report();

  void cancel() {
    _cancelled = _run;
    state = state.copyWith(running: false);
  }

  Future<void> ping(String input) async {
    final tools = TroubleshootRunner.of(ref).tools;
    if (tools == null || state.pinging) return;
    final host = cleanHost(input);
    state = state.copyWith(pinging: true);
    PingResult result;
    try {
      result = await tools.ping(host, count: 5);
    } catch (error) {
      result = PingResult(target: host, error: toolError(error, 'ping'));
    }
    _set(state.copyWith(pinging: false, ping: result));
  }

  Future<void> trace(String input) async {
    final tools = TroubleshootRunner.of(ref).tools;
    if (tools == null || state.tracing) return;
    final host = cleanHost(input);
    state = state.copyWith(tracing: true);
    TraceResult result;
    try {
      result = await tools.trace(host);
    } catch (error) {
      result = TraceResult(host, error: toolError(error, 'traceroute'));
    }
    _set(state.copyWith(tracing: false, trace: result));
  }

  Future<void> lookup(String input) async {
    final tools = TroubleshootRunner.of(ref).tools;
    if (tools == null || state.lookingUp) return;
    final host = cleanHost(input);
    state = state.copyWith(lookingUp: true);
    LookupResult result;
    try {
      result = await tools.lookup(host);
    } catch (error) {
      result = LookupResult(host, error: toolError(error, 'nslookup'));
    }
    _set(state.copyWith(lookingUp: false, lookup: result));
  }
}

final troubleshootProvider =
    NotifierProvider.family<TroubleshootNotifier, TroubleshootState, String?>(
      TroubleshootNotifier.new,
    );

final tablesProvider = FutureProvider.autoDispose.family<NetTables?, String?>(
  (ref, routerId) => TroubleshootRunner.of(ref).tables(),
);
