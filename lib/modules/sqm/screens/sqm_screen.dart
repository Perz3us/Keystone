// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/sqm/sqm_models.dart';
import 'package:keystone/modules/sqm/sqm_provider.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const sqmPresetWords = {
  'cake_fiber': 'Fibre, cable, mobile or Ethernet',
  'layer_cake': 'Same, but calls and games always go first',
  'vdsl_pppoe': 'VDSL, or fibre that signs in with PPPoE',
  'docsis_cable': 'Cable modem',
  'adsl_atm': 'ADSL over the phone line',
  'low_cpu': 'Lighter on the router, a little less smooth',
};

String sqmMbps(int kbit) {
  if (kbit <= 0) return '';
  final m = kbit / 1000;
  return m == m.roundToDouble() ? m.toStringAsFixed(0) : m.toStringAsFixed(1);
}

String? sqmHealthLine(SqmReading? t) {
  if (t == null || !t.shaping) return null;
  final waiting = t.waiting;
  final dropped = t.dropped;
  return [
    waiting == 0 ? 'Nothing waiting' : '$waiting packets waiting',
    if (dropped > 0) '$dropped dropped to keep things moving',
  ].join(' · ');
}

class SqmView extends StatelessWidget {
  const SqmView({
    super.key,
    required this.on,
    required this.busy,
    required this.down,
    required this.up,
    required this.presetId,
    required this.interface,
    required this.interfaces,
    required this.onToggle,
    required this.onPreset,
    required this.onInterface,
    required this.onSave,
    this.changed = false,
    this.health,
    this.offloading = false,
    this.onOffloading,
    this.otherQueues = 0,
  });

  final bool on;
  final bool busy;
  final TextEditingController down;
  final TextEditingController up;

  final String? presetId;
  final String interface;
  final List<String> interfaces;
  final ValueChanged<bool> onToggle;
  final ValueChanged<String> onPreset;
  final ValueChanged<String> onInterface;
  final VoidCallback onSave;
  final bool changed;
  final String? health;

  final bool offloading;
  final VoidCallback? onOffloading;
  final int otherQueues;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final noSpeeds = down.text.trim().isEmpty && up.text.trim().isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KsSwitchRow(
          leading: const Icon(LucideIcons.waves),
          title: 'Smoothing',
          subtitle: on
              ? (health ?? 'On')
              : noSpeeds
              ? 'Enter your speeds below first'
              : 'Off',
          value: on,
          busy: busy,
          onChanged: (busy || (!on && noSpeeds)) ? null : onToggle,
        ),
        if (offloading)
          KsNote(
            'Fast path is on, so most traffic skips smoothing. Turning it off '
            'costs a little speed.',
            action: onOffloading == null ? null : 'Turn it off',
            onAction: onOffloading,
          ),
        const KsSection('Your speeds'),
        Text(
          'Use about 90% of what a speed test shows. Lower is smoother, '
          'higher is faster.',
          style: KeystoneType.secondary(ks.mu),
        ),
        const SizedBox(height: 12),
        Row(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, controller) in [
              ('Download (Mbps)', down),
              ('Upload (Mbps)', up),
            ])
              Expanded(
                child: KsField(
                  label: label,
                  controller: controller,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
          ],
        ),
        const KsSection('Your connection'),
        KsChoice<String>(
          label: 'Type',
          value: presetId ?? 'custom',
          options: [
            for (final p in SqmPreset.presets)
              (p.id, sqmPresetWords[p.id] ?? p.id),
            if (presetId == null) ('custom', 'Set up by hand on the router'),
          ],
          onChanged: (v) {
            if (v != 'custom') onPreset(v);
          },
        ),
        if (interfaces.length > 1)
          KsChoice<String>(
            label: 'Smooth this connection',
            value: interface,
            help: 'The one that goes to the internet',
            options: [for (final i in interfaces) (i, i)],
            onChanged: onInterface,
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: (changed && !busy) ? onSave : null,
          child: const Text('Save'),
        ),
        if (otherQueues > 0)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              'This router has $otherQueues more queue'
              '${otherQueues == 1 ? '' : 's'} set up. Keystone leaves '
              '${otherQueues == 1 ? 'it' : 'them'} as they are.',
              style: KeystoneType.caption(ks.mu),
            ),
          ),
      ],
    );
  }
}

class SqmScreen extends ConsumerStatefulWidget {
  final String? routerId;
  const SqmScreen({super.key, this.routerId});

  @override
  ConsumerState<SqmScreen> createState() => _SqmScreenState();
}

class _SqmScreenState extends ConsumerState<SqmScreen> {
  late final String? _routerId =
      widget.routerId ?? ref.read(activeRouterIdProvider);
  final _down = TextEditingController();
  final _up = TextEditingController();
  String? _presetId;
  String? _startPreset;
  String? _interface;
  SqmQueue? _shown;
  bool _filled = false;

  SqmNotifier get _model => ref.read(sqmProvider(_routerId).notifier);

  @override
  void initState() {
    super.initState();
    _down.addListener(_edited);
    _up.addListener(_edited);
  }

  @override
  void dispose() {
    _down.dispose();
    _up.dispose();
    super.dispose();
  }

  void _edited() => setState(() {});

  void _fill(SqmState s) {
    final q = s.shown;
    _filled = true;
    _shown = q;
    _down.text = sqmMbps(q?.download ?? 0);
    _up.text = sqmMbps(q?.upload ?? 0);
    _presetId = _startPreset = q == null
        ? SqmPreset.presets.first.id
        : SqmPreset.forQueue(q)?.id;
    _interface = q?.device ?? s.primary ?? 'wan';
  }

  int _kbit(String t) => ((double.tryParse(t.trim()) ?? 0) * 1000).round();

  bool get _changed {
    final q = _shown;
    if (q == null) return _kbit(_down.text) > 0 || _kbit(_up.text) > 0;
    return _kbit(_down.text) != q.download ||
        _kbit(_up.text) != q.upload ||
        _interface != q.device ||
        _presetId != _startPreset;
  }

  Future<void> _run(Future<String?> Function() work) async {
    final problem = await work();
    if (!mounted) return;
    if (problem == null) {
      setState(() => _filled = false);
    } else {
      ksSay(context, problem);
    }
  }

  Future<void> _save({bool? enabled}) => _run(
    () => _model.save(
      queue: _shown,
      device: _interface ?? 'wan',
      download: _kbit(_down.text),
      upload: _kbit(_up.text),
      preset: _shown == null || _presetId != _startPreset
          ? SqmPreset.byId(_presetId)
          : null,
      enabled: enabled,
    ),
  );

  Future<void> _install() async {
    final problem = await _model.install();
    if (mounted && problem != null) ksSay(context, problem);
  }

  Future<void> _offloadingOff() async {
    final ok = await ksConfirm(
      context,
      title: 'Turn off fast path?',
      body:
          'Smoothing then works on all traffic. Very fast connections may '
          'lose a little top speed.',
      action: 'Turn off',
    );
    if (!ok || !mounted) return;
    await _run(_model.offloadingOff);
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final s = ref.watch(sqmProvider(_routerId));
    final moved = _filled && !_changed && s.shown?.name != _shown?.name;
    if ((!_filled || moved) && s.installed && !s.loading && !s.busy) _fill(s);

    final List<Widget> children;
    if (s.loading) {
      children = const [
        Padding(
          padding: EdgeInsets.only(top: 48),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    } else if (s.failed) {
      children = [
        KsNote(
          "Keystone couldn't read the smoothing settings from the router.",
          action: 'Try again',
          onAction: _model.refresh,
        ),
      ];
    } else if (!s.installed) {
      final cannot = s.pkg == PkgEngine.none;
      children = [
        Text(
          'When someone downloads or streams, calls and games on the same '
          'connection start to lag. Smoothing keeps a little room free '
          'so they stay quick.',
          style: KeystoneType.body(ks.tx2),
        ),
        const SizedBox(height: 8),
        Text(
          cannot
              ? sqmNoAdding
              : 'It needs a small add-on on the router (sqm-scripts, under '
                    '1 MB).',
          style: KeystoneType.secondary(ks.mu),
        ),
        if (!cannot) ...[
          const SizedBox(height: 20),
          FilledButton(
            onPressed: s.installing ? null : _install,
            child: Text(s.installing ? 'Installing…' : 'Install it'),
          ),
        ],
      ];
    } else {
      children = [
        SqmView(
          on: s.on,
          busy: s.busy,
          down: _down,
          up: _up,
          presetId: _presetId,
          interface: _interface ?? 'wan',
          interfaces: {
            ...s.interfaces,
            ?_interface,
          }.where((i) => i.isNotEmpty).toList(),
          changed: _changed,
          health: s.on ? sqmHealthLine(s.tc) : null,
          offloading: s.offloading,
          onOffloading: s.defaultsName == null ? null : _offloadingOff,
          otherQueues: s.queues.length > 1 ? s.queues.length - 1 : 0,
          onToggle: (v) => _save(enabled: v),
          onPreset: (v) => setState(() => _presetId = v),
          onInterface: (v) => setState(() => _interface = v),
          onSave: _save,
        ),
      ];
    }
    return VisibleWhile(
      screen: sqmScreenKey,
      child: KsPage(
        title: 'Smooth connection',
        subtitle: 'Keeps calls and games smooth while others download',
        onRefresh: () async {
          await _model.refresh();
          if (mounted) setState(() => _filled = false);
        },
        children: children,
      ),
    );
  }
}
