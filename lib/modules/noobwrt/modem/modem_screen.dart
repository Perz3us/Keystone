// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import '../noob_polls.dart';
import '../noob_rpc.dart';
import '../noob_widgets.dart';
import '../cellular/cell_guard.dart';
import '../cellular/cellular_data.dart';
import '../cellular/lock_controls.dart';
import '../cellular/preferred_towers.dart';
import '../history/helper_sheet.dart';
import 'align_screen.dart';
import 'modem_actions.dart';
import 'modem_controls.dart';
import 'modem_metrics.dart';
import 'modem_pages.dart';
import 'modem_settings.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _screen = 'module:noobwrt_modem';

class ModemScreen extends ConsumerStatefulWidget {
  const ModemScreen({super.key});

  @override
  ConsumerState<ModemScreen> createState() => _ModemScreenState();
}

class _ModemScreenState extends ConsumerState<ModemScreen> {
  List<String> _files = const [];
  String? _file;
  ModemMetrics? _metrics;
  final _live = ValueNotifier<ModemMetrics?>(null);
  String? _error;
  bool _loading = true;
  ProviderSubscription<AsyncValue<Reply<ModemMetrics>>>? _sub;
  late final _bus = noobBus(ref);
  late final _locks = FiveGModemLocks(_bus, write: _queued);
  late final _controls = FiveGModemControls(
    _bus,
    write: _queued,
    reviewer: noobReviewer(ref),
    safe: _safe,
  );

  SafeApply Function()? get _safe {
    final session = ref.read(activeSessionProvider);
    return session == null ? null : () => SafeApply.forSession(session);
  }

  Future<T> _queued<T>(Future<T> Function() job) =>
      ref.read(writeQueueProvider).run(job);

  @override
  void initState() {
    super.initState();
    _findFiles();
  }

  @override
  void dispose() {
    _sub?.close();
    _live.dispose();
    super.dispose();
  }

  Future<void> _findFiles({bool retry = false}) async {
    try {
      _files = await listModemMetrics(_bus);
      if (_files.isEmpty) throw const NoobRpcError('No metrics files');
      if (mounted) _pick(_files.first, retry: retry);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _pick(String file, {bool retry = false}) {
    _sub?.close();
    final arg = (ref.read(activeRouterIdProvider), file);
    setState(() => _file = file);
    _sub = ref.listenManual(fiveGMetricsProvider(arg), _onReply);
    if (retry) ref.read(fiveGMetricsProvider(arg).notifier).retry();
  }

  void _onReply(
    AsyncValue<Reply<ModemMetrics>>? _,
    AsyncValue<Reply<ModemMetrics>> next,
  ) {
    if (next.isLoading) return;
    final reply = next.valueOrNull;
    var m = reply?.data;
    if (m != null && reply!.origin == Origin.cache && m.age != null) {
      m = ModemMetrics(
        m.raw,
        age: m.age! + DateTime.now().difference(reply.at).inSeconds,
      );
    }
    if (m != null && !next.hasError) _live.value = m;
    setState(() {
      if (m != null && !next.hasError) _metrics = m;
      _error = next.hasError ? next.error.toString() : null;
      _loading = false;
    });
  }

  Future<void> _load() {
    final file = _file;
    if (file == null) return _findFiles();
    final arg = (ref.read(activeRouterIdProvider), file);
    return ref.read(fiveGMetricsProvider(arg).notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final body = _body();
    return VisibleWhile(
      screen: _screen,
      child: NoobPage(
        title: 'Modem',
        body: body is _Sections ? null : body,
        onRefresh: _load,
        actions: [
          if (_files.length > 1)
            PopupMenuButton<String>(
              tooltip: 'Which SIM',
              color: context.ks.sheet,
              icon: Icon(LucideIcons.cardSim, color: context.ks.mu),
              onSelected: _pick,
              itemBuilder: (_) => [
                for (final f in _files)
                  PopupMenuItem(
                    value: f,
                    child: Text(
                      f.replaceAll(RegExp(r'^metrics_|_?\.json$'), ''),
                    ),
                  ),
              ],
            ),
        ],
        children: body is _Sections ? body.children : null,
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final m = _metrics;
    if (m == null) {
      return NoobProblem(
        title: 'No modem data',
        detail:
            'The app reads the modem from luci-app-5gmodem. Install it from '
            'System > Software, then open Modem > 5G Modem in LuCI once so it '
            'starts collecting.',
        error: _error,
        onRetry: () {
          _sub?.close();
          setState(() {
            _loading = true;
            _file = null;
          });
          _findFiles(retry: true);
        },
      );
    }
    final bus = _bus;
    final file = _file!;
    Future<bool> online() async =>
        (await readModemMetrics(bus, file)).connected;
    final bands = m.carriers.map((c) => c.band.split(' ').first).join(' + ');
    final sim = [
      if (m['simslot'] case final s?) 'SIM $s',
      ?m['iface_apn'],
    ].join(' · ');
    return _Sections([
      _summary(m),
      ModemActions(
        key: const ValueKey('modem-network'),
        controls: _controls,
        online: online,
        parts: const {ModemPart.network},
      ),
      NoobSection(
        title: 'Signal',
        icon: LucideIcons.signal,
        children: [
          NoobRow(
            'Strength (RSRP)',
            _unit(m['rsrp'], 'dBm'),
            color: m.rsrpQuality.tone(context.ks),
          ),
          if (m['sinr'] != null)
            NoobRow(
              'Clearness (SINR)',
              _unit(m['sinr'], 'dB'),
              color: m.sinrQuality.tone(context.ks),
            ),
          if (m['rsrq'] != null)
            NoobRow(
              'Quality (RSRQ)',
              _unit(m['rsrq'], 'dB'),
              color: m.rsrqQuality.tone(context.ks),
            ),
        ],
      ),
      const SizedBox(height: 16),
      const HistoryRow(),
      KsRow(
        leading: const Icon(LucideIcons.radar),
        title: 'Aim the antenna',
        subtitle: 'Live signal with a tone',
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => AlignScreen(file: file)),
          );
        },
      ),
      ModemActions(
        key: const ValueKey('modem-fix'),
        controls: _controls,
        online: online,
        parts: const {ModemPart.fix},
      ),
      const SizedBox(height: 16),
      ModemPageRow(
        icon: LucideIcons.radioTower,
        title: 'Towers and bands',
        subtitle: bands.isEmpty ? 'Carriers, bands and cell lock' : bands,
        screen: _screen,
        live: _live,
        children: (_) => _towers(_live.value ?? m),
      ),
      ModemPageRow(
        icon: LucideIcons.cardSim,
        title: 'SIM and APN',
        subtitle: sim.isEmpty ? 'SIM, APN and roaming' : sim,
        screen: _screen,
        live: _live,
        children: (_) => [
          SimSettings(key: const ValueKey('sim-settings'), controls: _controls),
        ],
      ),
      ModemPageRow(
        icon: LucideIcons.zap,
        title: 'Speed options',
        subtitle: 'Carrier aggregation and 256QAM',
        screen: _screen,
        live: _live,
        children: (_) => [
          SpeedOptions(
            key: const ValueKey('speed-options'),
            controls: _controls,
          ),
        ],
      ),
      ModemPageRow(
        icon: LucideIcons.info,
        title: 'Modem details',
        subtitle: 'All readings, addresses and restart',
        screen: _screen,
        live: _live,
        children: (_) => _details(_live.value ?? m, online),
      ),
    ]);
  }

  List<Widget> _towers(ModemMetrics m) => [
    ...valueRows('The tower', LucideIcons.radioTower, [
      ('Network', m['operator_name']),
      ('Tower (eNB)', m['enbid']),
      ('Cell ID', m['cid_dec']),
      ('Area (TAC)', m['tac_dec']),
      ('Roaming', m['roaming'] == '1' ? 'Yes' : null),
    ]),
    ...valueRows('Carriers', LucideIcons.chartColumnStacked, [
      for (final c in m.carriers)
        (c.label, '${c.band}\nPCI ${c.pci ?? '-'}  EARFCN ${c.earfcn ?? '-'}'),
    ]),
    LockControls(
      key: const ValueKey('lock-controls'),
      locks: _locks,
      nearby: FiveGBands.nearby(m.raw['neighbors']),
      towers: PreferredTowers(_bus, write: _queued),
      guard: CellGuard(_bus, write: _queued),
    ),
  ];

  List<Widget> _details(ModemMetrics m, Future<bool> Function() online) => [
    ...valueRows('Connection', LucideIcons.globe, [
      ('IPv4', m['ipaddr']),
      ('IPv6', m['ipaddr6']),
      ('APN', m['iface_apn']),
      ('Downloaded', m['rx']),
      ('Uploaded', m['tx']),
      ('Protocol', m['protocol']),
      (
        'MCC / MNC',
        m['operator_mcc'] == null
            ? null
            : '${m['operator_mcc']} / ${m['operator_mnc'] ?? '-'}',
      ),
    ]),
    ...valueRows('Other signal readings', LucideIcons.signal, [
      ('Power (RSSI)', _unit(m['rssi'], 'dBm')),
      ('Bars (CSQ)', m['csq']),
    ]),
    ...valueRows('Modem and SIM', LucideIcons.cpu, [
      ('Model', m['modem']),
      ('Firmware', m['firmware']),
      ('Temperature', m.temperature),
      ('SIM slot', m['simslot']),
      ('IMEI', m['imei']),
      ('IMSI', m['imsi']),
      ('ICCID', m['iccid']),
    ]),
    const SizedBox(height: 24),
    ModemActions(
      key: const ValueKey('modem-restart'),
      controls: _controls,
      online: online,
      parts: const {ModemPart.restart},
    ),
  ];

  Widget _summary(ModemMetrics m) {
    final ks = context.ks;
    final pct = m.stale ? null : m.signalPercent;
    final line = m.stale
        ? 'No reading for ${((m.age ?? 0) / 60).floor()} min. It may have lost '
              'its signal or need a restart.'
        : [
            switch (m.rsrpQuality) {
              SignalQuality.excellent => 'Excellent signal',
              SignalQuality.good => 'Good signal',
              SignalQuality.fair => 'Fair signal',
              SignalQuality.poor => 'Weak signal',
              SignalQuality.unknown => null,
            },
            m.connected ? connectedFor(m['conn_time_sec']) : 'not connected',
          ].nonNulls.join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            KsDot(m.connected ? ks.ok : ks.bad),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                m.stale
                    ? "The modem isn't answering"
                    : [
                        m['operator_name'] ?? 'Mobile network',
                        m['mode']?.split('|').first.trim() ?? 'No service',
                      ].join(' · '),
                style: KeystoneType.bodyStrong(ks.tx),
              ),
            ),
            if (pct != null)
              Text('$pct%', style: KeystoneType.secondary(ks.tx2)),
          ],
        ),
        if (pct != null) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: pct / 100,
              minHeight: 6,
              backgroundColor: ks.line,
              color: m.rsrpQuality.fill(ks),
            ),
          ),
        ],
        if (line.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(line, style: KeystoneType.secondary(ks.mu)),
        ],
      ],
    );
  }
}

String? _unit(String? v, String unit) => v == null ? null : '$v $unit';

class _Sections extends StatelessWidget {
  const _Sections(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(children: children);
}
