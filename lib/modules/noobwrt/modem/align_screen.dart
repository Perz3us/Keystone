// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import '../noob_polls.dart';
import 'modem_metrics.dart';

double alignPitch(double rsrp) =>
    300 + (rsrp.clamp(-120.0, -70.0) + 120) / 50 * 900;

const _channel = MethodChannel('com.perz3us.keystone/app_lifecycle');

void _defaultTone(double hz) {
  if (defaultTargetPlatform == TargetPlatform.android) {
    _channel.invokeMethod('tone', {'hz': hz, 'ms': 150}).ignore();
  } else {
    HapticFeedback.selectionClick();
  }
}

class AlignScreen extends ConsumerStatefulWidget {
  const AlignScreen({super.key, required this.file, this.tone});

  final String file;
  final void Function(double hz)? tone;

  @override
  ConsumerState<AlignScreen> createState() => _AlignScreenState();
}

class _AlignScreenState extends ConsumerState<AlignScreen> {
  ModemMetrics? _m;
  double? _rsrp;
  double? _best;
  bool _tone = true;

  @override
  void initState() {
    super.initState();
    final arg = (ref.read(activeRouterIdProvider), widget.file);
    ref.listenManual(alignProvider(arg), _onReply);
  }

  void _onReply(
    AsyncValue<Reply<ModemMetrics>>? _,
    AsyncValue<Reply<ModemMetrics>> next,
  ) {
    if (next.isLoading) return;
    final m = next.hasError ? null : next.valueOrNull?.data;
    final r = double.tryParse(m?['rsrp'] ?? '');
    setState(() {
      _m = m;
      _rsrp = r;
      if (r != null && (_best == null || r > _best!)) _best = r;
    });
    if (r != null && _tone) (widget.tone ?? _defaultTone)(alignPitch(r));
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final m = _m;
    return VisibleWhile(
      screen: 'module:noobwrt_align',
      child: KsPage(
        title: 'Aim the antenna',
        subtitle: 'Turn it slowly. A higher pitch means a better signal.',
        children: [
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                m?['rsrp'] != null && _rsrp != null ? m!['rsrp']! : '–',
                style: KeystoneType.bodyStrong(
                  m?.rsrpQuality.tone(ks) ?? ks.mu,
                ).copyWith(fontSize: 72, height: 1),
              ),
              const SizedBox(width: 8),
              Text('dBm', style: KeystoneType.body(ks.mu)),
            ],
          ),
          const SizedBox(height: 16),
          _row('SINR (dB)', m?['sinr']),
          _row('RSRQ (dB)', m?['rsrq']),
          KsRow(
            title: 'Best so far',
            subtitle: _best == null ? '–' : '${_fmt(_best!)} dBm',
            trailing: TextButton(
              onPressed: () => setState(() => _best = _rsrp),
              child: const Text('Reset'),
            ),
          ),
          KsSwitchRow(
            title: 'Tone',
            value: _tone,
            onChanged: (v) => setState(() => _tone = v),
          ),
        ],
      ),
    );
  }

  Widget _row(String title, String? v) => KsRow(
    title: title,
    trailing: Text(v ?? '–', style: KeystoneType.bodyStrong(context.ks.tx)),
  );

  String _fmt(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';
}
