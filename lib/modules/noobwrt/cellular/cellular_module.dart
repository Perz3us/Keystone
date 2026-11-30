// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import '../noob_polls.dart';
import '../noob_rpc.dart';
import '../noob_widgets.dart';
import 'cell_guard.dart';
import 'cellular_data.dart';
import '../history/helper_sheet.dart';
import '../modem/modem_actions.dart';
import '../modem/modem_pages.dart';
import '../modem/modem_settings.dart';
import 'lock_controls.dart';
import 'preferred_towers.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _screen = 'module:noobwrt_cellular';

Future<Map<String, dynamic>> qmodemViaScript(
  Ubus bus,
  String cfg,
  String action, [
  Object? params,
]) async {
  final r = await noobCall(bus, 'file', 'exec', {
    'command': '/bin/sh',
    'params': [
      '/usr/share/qmodem/modem_ctrl.sh',
      action,
      cfg,
      if (params != null) jsonEncode(params),
    ],
  });
  try {
    final data = jsonDecode('${r['stdout'] ?? ''}');
    if (data is Map) return Map<String, dynamic>.from(data);
  } on FormatException catch (_) {}
  throw const NoobRpcError("QModem didn't answer");
}

class QmodemSession {
  QmodemSession(this.bus);
  final Ubus bus;
  String? modem;
  bool _viaScript = false;

  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> extra = const {},
  ]) => _viaScript
      ? qmodemViaScript(bus, modem!, method, extra['params'])
      : noobCall(bus, 'qmodem', method, {'config_section': modem, ...extra});

  Future<void> _open() async {
    final sections = await noobUciSections(bus, 'qmodem');
    modem = sections
        .where((s) => s['.type'] == 'modem-device')
        .firstOrNull?['.name']
        ?.toString();
    if (modem == null) throw const NoobRpcError('No modem set up');
    _viaScript = false;
    try {
      await call('cell_info');
    } catch (_) {
      _viaScript = true;
      try {
        await call('cell_info');
      } catch (_) {
        _viaScript = false;
        modem = null;
        rethrow;
      }
    }
  }

  Future<QmodemReading> read() async {
    if (modem == null) await _open();
    final r = await Future.wait([
      call('cell_info'),
      call('get_current_band').catchError((_) => <String, dynamic>{}),
    ]);
    return QmodemReading({'cell': r[0], 'band': r[1]});
  }
}

String _modeName(String? m) => switch (m) {
  'EN-DC' => '4G + 5G (NSA)',
  'NR5G-SA' => '5G SA',
  'LTE' => '4G',
  'WCDMA' => '3G',
  null => 'No service',
  _ => m,
};

class CellularScreen extends ConsumerStatefulWidget {
  const CellularScreen({super.key});

  @override
  ConsumerState<CellularScreen> createState() => _CellularScreenState();
}

class _CellularScreenState extends ConsumerState<CellularScreen> {
  List<CellEntry> _info = const [];
  String? _mode;
  List<Carrier> _carriers = const [];
  bool _loading = true;
  final _live = ValueNotifier<int>(0);
  String? _error;
  late final PollArg<Object?> _arg = (ref.read(activeRouterIdProvider), null);
  late final _poll = ref.read(qmodemProvider(_arg).notifier);
  late final _controls = QmodemControls(_q, write: _queued);

  @override
  void initState() {
    super.initState();
    ref.listenManual(qmodemProvider(_arg), _onReply);
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  Future<T> _queued<T>(Future<T> Function() job) =>
      ref.read(writeQueueProvider).run(job);

  String? get _modem => _poll.session?.modem;

  Future<Map<String, dynamic>> _q(
    String method, [
    Map<String, dynamic> extra = const {},
  ]) => _poll.session!.call(method, extra);

  void _onReply(
    AsyncValue<Reply<QmodemReading>>? _,
    AsyncValue<Reply<QmodemReading>> next,
  ) {
    if (next.isLoading) return;
    final reading = next.valueOrNull?.data;
    setState(() {
      if (reading != null && !next.hasError) {
        _info = reading.info;
        _mode = reading.mode;
        _carriers = reading.carriers;
      }
      _error = next.hasError ? next.error.toString() : null;
      _loading = false;
    });
    if (reading != null) _live.value++;
  }

  Future<void> _load() => _poll.refresh();

  @override
  Widget build(BuildContext context) =>
      VisibleWhile(screen: _screen, child: _content(context));

  Widget _content(BuildContext context) {
    if (_loading) {
      return const NoobPage(
        title: 'Mobile network',
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_info.isEmpty && _error != null) {
      return NoobPage(
        title: 'Mobile network',
        body: NoobProblem(
          title: 'No modem data',
          detail:
              "QModem didn't answer. Check the modem shows under Modem > "
              'QModem in LuCI.',
          error: _error,
          onRetry: () {
            setState(() => _loading = true);
            _poll.retry();
          },
        ),
      );
    }
    final ks = context.ks;
    final bus = noobBus(ref);
    return NoobPage(
      title: 'Mobile network',
      subtitle: _mode != null
          ? _modeName(_mode)
          : _info
                .where((e) => e.key.toLowerCase() == 'network_mode')
                .firstOrNull
                ?.value
                .replaceFirst(RegExp(r'\s*Mode$'), ''),
      onRefresh: _load,
      children: [
        if (_modem != null)
          ModemActions(
            key: const ValueKey('modem-network'),
            controls: _controls,
            online: () => routerOnline(bus),
            parts: const {ModemPart.network},
          ),
        NoobSection(
          title: 'Signal',
          icon: LucideIcons.signal,
          children: [
            for (final e in _info)
              if (e.isHeading)
                KsSection(e.key)
              else if (e.isMain)
                _reading(e, ks),
          ],
        ),
        const SizedBox(height: 16),
        const HistoryRow(),
        if (_modem != null)
          ModemActions(
            key: const ValueKey('modem-fix'),
            controls: _controls,
            online: () => routerOnline(bus),
            parts: const {ModemPart.fix},
          ),
        const SizedBox(height: 16),
        if (_modem != null) ...[
          ModemPageRow(
            icon: LucideIcons.radioTower,
            title: 'Towers and bands',
            subtitle: _carriers.isEmpty
                ? 'Carriers, bands and cell lock'
                : _carriers.map((c) => c.band).join(' + '),
            screen: _screen,
            live: _live,
            children: (_) => [
              ...valueRows('Carriers', LucideIcons.chartColumnStacked, [
                for (final c in _carriers) (c.label, c.detail),
              ]),
              LockControls(
                key: const ValueKey('lock-controls'),
                locks: QmodemLocks(_q, write: _queued),
                nrBand: _carriers.where((c) => c.rat == 'NR').firstOrNull?.band,
                towers: PreferredTowers(bus, write: _queued),
                guard: CellGuard(bus, write: _queued),
              ),
            ],
          ),
          ModemPageRow(
            icon: LucideIcons.cardSim,
            title: 'SIM and APN',
            subtitle: 'SIM, APN and roaming',
            screen: _screen,
            live: _live,
            children: (_) => [
              SimSettings(
                key: const ValueKey('sim-settings'),
                controls: _controls,
              ),
            ],
          ),
        ],
        ModemPageRow(
          icon: LucideIcons.info,
          title: 'Modem details',
          subtitle: 'All readings and restart',
          screen: _screen,
          live: _live,
          children: (c) => [
            for (final e in _info)
              if (e.isHeading) KsSection(e.key) else _reading(e, c.ks),
            const SizedBox(height: 24),
            if (_modem != null)
              ModemActions(
                key: const ValueKey('modem-restart'),
                controls: _controls,
                online: () => routerOnline(bus),
                parts: const {ModemPart.restart},
              ),
          ],
        ),
      ],
    );
  }

  Widget _reading(CellEntry e, KeystoneColors ks) => NoobRow(
    e.key,
    e.unit == null ? e.value : '${e.value} ${e.unit}',
    color: switch (e.fill) {
      null => null,
      >= 0.6 => ks.ok,
      >= 0.35 => ks.warnTx,
      _ => ks.bad,
    },
  );
}
