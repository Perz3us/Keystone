// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/speed/speed_test.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/widgets/keystone/speed_chart.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const List<String> _months = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _n(double value) =>
    value >= 100 ? value.round().toString() : value.toStringAsFixed(1);

String _ms(double value) => '${value.round()} ms';

String _stamp(DateTime at) =>
    '${at.day} ${_months[at.month - 1]} '
    '${at.hour.toString().padLeft(2, '0')}:'
    '${at.minute.toString().padLeft(2, '0')}';

double _fill(double mbps) =>
    (math.log(1 + math.max(0, mbps)) / math.ln10 / 3.00043).clamp(0.0, 1.0);

class SpeedView extends StatelessWidget {
  const SpeedView({
    super.key,
    required this.progress,
    required this.available,
    required this.mobileData,
    required this.history,
    required this.onStart,
    required this.onCancel,
  });

  final SpeedTestProgress? progress;
  final bool available;
  final bool mobileData;
  final List<SpeedResult> history;
  final VoidCallback onStart;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final run = progress;
    final failed = run?.phase == SpeedPhase.failed;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      children: [
        const KsTitle(
          'Speed test',
          subtitle:
              "Run from your router, so it measures your internet, not this phone's Wi-Fi.",
        ),
        if (!available)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              "This router doesn't have a speed test installed.",
              style: KeystoneType.body(ks.tx2),
            ),
          )
        else ...[
          const SizedBox(height: 12),
          Center(child: _Gauge(progress: run)),
          const SizedBox(height: 12),
          _tiles(ks, run),
          if (run != null && run.downSamples.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: SizedBox(
                height: 64,
                child: SpeedChart(down: run.downSamples, up: run.upSamples),
              ),
            ),
          if (run != null && !failed) _details(ks, run),
          if (failed) _failure(ks, run!),
          const SizedBox(height: 20),
          _button(run),
          if (mobileData)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'A test uses a few hundred MB of mobile data.',
                textAlign: TextAlign.center,
                style: KeystoneType.secondary(ks.warnTx),
              ),
            ),
          if (history.isNotEmpty) ..._past(ks),
        ],
      ],
    );
  }

  Widget _button(SpeedTestProgress? run) {
    final running = run?.running ?? false;
    final label = running
        ? 'Cancel'
        : run?.phase == SpeedPhase.failed
        ? 'Try again'
        : run?.phase == SpeedPhase.done
        ? 'Test again'
        : 'Start test';
    const style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.fromHeight(50)),
    );
    return SizedBox(
      width: double.infinity,
      child: running
          ? FilledButton.tonal(
              style: style,
              onPressed: onCancel,
              child: Text(label),
            )
          : FilledButton(style: style, onPressed: onStart, child: Text(label)),
    );
  }

  Widget _failure(KeystoneColors ks, SpeedTestProgress run) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      children: [
        Text("The test didn't finish.", style: KeystoneType.bodyStrong(ks.tx)),
        if (run.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              run.error!,
              textAlign: TextAlign.center,
              style: KeystoneType.secondary(ks.bad),
            ),
          ),
      ],
    ),
  );

  Widget _tiles(KeystoneColors ks, SpeedTestProgress? run) {
    final phase = run?.phase;
    final down = run?.downMbps;
    final up = run?.upMbps;
    final ping = run?.pingMs;
    final jitter = run?.jitterMs;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _Tile(
            label: 'Download',
            value: down == null ? '—' : _n(down),
            unit: 'Mbps',
            active: phase == SpeedPhase.download,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _Tile(
            label: 'Upload',
            value: up == null ? '—' : _n(up),
            unit: 'Mbps',
            active: phase == SpeedPhase.upload,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _Tile(
            label: 'Ping',
            value: ping == null ? '—' : _ms(ping),
            unit: jitter == null ? ' ' : 'Jitter ${_ms(jitter)}',
            active: phase == SpeedPhase.ping,
          ),
        ),
      ],
    );
  }

  Widget _details(KeystoneColors ks, SpeedTestProgress run) {
    final busy = <String>[
      if (run.downLoadedPingMs != null) '${_ms(run.downLoadedPingMs!)} down',
      if (run.upLoadedPingMs != null) '${_ms(run.upLoadedPingMs!)} up',
    ];
    final loss = run.packetLoss;
    final rows = <(String, String)>[
      if (run.server != null) ('Server', run.server!),
      if (run.isp != null) ('Provider', run.isp!),
      if (run.externalIp != null) ('Your IP', run.externalIp!),
      if (busy.isNotEmpty) ('Ping when busy', busy.join(' · ')),
      if (loss != null)
        (
          'Packet loss',
          '${loss == loss.roundToDouble() ? loss.round() : loss.toStringAsFixed(1)}%',
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ks.node,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ks.line),
      ),
      child: Column(
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: KeystoneType.secondary(ks.tx2)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: KeystoneType.secondary(ks.tx),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _past(KeystoneColors ks) => [
    const KsSection('Earlier tests'),
    for (final entry in history)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_n(entry.downMbps)} down · ${_n(entry.upMbps)} up'
                    '${entry.pingMs == null ? '' : ' · ${entry.pingMs!.round()} ms'}',
                    style: KeystoneType.body(ks.tx),
                  ),
                  if (entry.server != null)
                    Text(entry.server!, style: KeystoneType.caption(ks.mu)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(_stamp(entry.at), style: KeystoneType.caption(ks.mu)),
          ],
        ),
      ),
  ];
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.value,
    required this.unit,
    required this.active,
  });

  final String label;
  final String value;
  final String unit;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: active ? ks.acSoft : ks.node,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: active ? ks.ac : ks.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: KeystoneType.caption(ks.tx2)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: KeystoneType.title(ks.tx).copyWith(
                fontSize: 22,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Text(unit, style: KeystoneType.caption(ks.mu)),
        ],
      ),
    );
  }
}

class _Gauge extends StatelessWidget {
  const _Gauge({required this.progress});

  final SpeedTestProgress? progress;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final run = progress;
    final still = MediaQuery.disableAnimationsOf(context);
    final failed = run?.phase == SpeedPhase.failed;
    final uploading = run?.phase == SpeedPhase.upload;
    final shown = switch (run?.phase) {
      SpeedPhase.download || SpeedPhase.upload => run!.liveMbps,
      SpeedPhase.done => run!.downMbps,
      _ => null,
    };
    final phaseProgress = run != null && run.running ? run.progress : null;
    final caption = switch (run?.phase) {
      SpeedPhase.starting => 'Finding a server',
      SpeedPhase.ping => 'Checking ping',
      SpeedPhase.download => 'Testing download',
      SpeedPhase.upload => 'Testing upload',
      SpeedPhase.done => 'Download',
      _ => null,
    };
    return SizedBox(
      width: 280,
      height: 232,
      child: Stack(
        alignment: Alignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: shown == null ? 0 : _fill(shown)),
            duration: still ? Duration.zero : const Duration(milliseconds: 900),
            builder: (context, fill, _) => TweenAnimationBuilder<double>(
              tween: Tween<double>(end: phaseProgress ?? 0),
              duration: still
                  ? Duration.zero
                  : const Duration(milliseconds: 900),
              builder: (context, inner, _) => CustomPaint(
                size: const Size(280, 232),
                painter: _GaugePainter(
                  fill: fill,
                  inner: inner,
                  track: ks.line,
                  color: uploading ? ks.ok : ks.ac,
                  label: ks.mu,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (failed)
                  Icon(LucideIcons.circleAlert, size: 52, color: ks.bad)
                else ...[
                  Text(
                    shown == null ? '—' : _n(shown),
                    style: KeystoneType.headline(ks.tx).copyWith(
                      fontSize: 52,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text('Mbps', style: KeystoneType.secondary(ks.tx2)),
                  if (caption != null)
                    Text(caption, style: KeystoneType.caption(ks.mu)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  const _GaugePainter({
    required this.fill,
    required this.inner,
    required this.track,
    required this.color,
    required this.label,
  });

  final double fill;
  final double inner;
  final Color track;
  final Color color;
  final Color label;

  static const double _start = 5 * math.pi / 6;
  static const double _sweep = 4 * math.pi / 3;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, 116);
    const radius = 96.0;
    final ring = Rect.fromCircle(center: center, radius: radius);
    Paint stroke(Color c, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width
      ..color = c;
    canvas.drawArc(ring, _start, _sweep, false, stroke(track, 14));
    if (fill > 0) {
      canvas.drawArc(ring, _start, _sweep * fill, false, stroke(color, 14));
    }
    final thin = Rect.fromCircle(center: center, radius: 78);
    canvas.drawArc(thin, _start, _sweep, false, stroke(track, 3));
    if (inner > 0) {
      canvas.drawArc(thin, _start, _sweep * inner, false, stroke(color, 3));
    }
    for (final mark in const [0.0, 10.0, 100.0, 1000.0]) {
      final angle = _start + _sweep * _fill(mark);
      final at = center + Offset.fromDirection(angle, radius + 18);
      final text = TextPainter(
        text: TextSpan(
          text: mark.round().toString(),
          style: TextStyle(color: label, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, at - Offset(text.width / 2, text.height / 2));
    }
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      old.fill != fill ||
      old.inner != inner ||
      old.color != color ||
      old.track != track;
}
