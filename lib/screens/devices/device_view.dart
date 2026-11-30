import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:keystone/widgets/keystone/speed_chart.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum ControlState { idle, failed, applying }

class QuietNote extends StatelessWidget {
  const QuietNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext ctx) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(text, style: KeystoneType.caption(ctx.ks.mu)),
  );
}

class UnreachableBlock extends StatelessWidget {
  const UnreachableBlock({super.key, required this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext ctx) {
    final pal = ctx.ks;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("Couldn't reach the router.", style: KeystoneType.body(pal.mu)),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
            ),
            child: Text('Try again', style: KeystoneType.body(pal.ac)),
          ),
        ],
      ),
    );
  }
}

class DeviceView extends StatelessWidget {
  const DeviceView({
    super.key,
    required this.name,
    required this.line,
    required this.weak,
    required this.wifi,
    required this.mbps,
    this.usedBytes,
    required this.samples,
    required this.paused,
    this.limitLine,
    required this.ip,
    required this.mac,
    required this.onPause,
    required this.onLimit,
    required this.onSchedule,
    this.onBlock,
    this.onWhy,
    this.pauseState = ControlState.idle,
    this.limitState = ControlState.idle,
    this.onRetryPause,
    this.onRetryLimit,
    this.blocked = false,
    this.extraDetails = const [],
    this.onForgetAddress,
    this.notice,
  });

  final String name, line, ip, mac;
  final bool weak, wifi, paused, blocked;
  final double mbps;
  final int? usedBytes;
  final List<double> samples;
  final String? limitLine, notice;
  final ValueChanged<bool> onPause, onLimit;
  final VoidCallback onSchedule;
  final VoidCallback? onBlock, onWhy, onRetryPause, onRetryLimit;
  final VoidCallback? onForgetAddress;
  final ControlState pauseState, limitState;
  final List<(String, String)> extraDetails;

  @override
  Widget build(BuildContext ctx) {
    final pal = ctx.ks;
    final used = usedBytes ?? 0;
    final speedNote = ['right now', if (used > 0) '${sizeWords(used)} used'];
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        Text(name, style: KeystoneType.title(pal.tx)),
        const SizedBox(height: 4),
        _lineRow(pal),
        if (notice != null) QuietNote(notice!),
        const SizedBox(height: 12),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 6,
          children: [
            Text(
              '${mbps.toStringAsFixed(1)} Mbps',
              style: KeystoneType.sheetTitle(pal.tx),
            ),
            Text(speedNote.join(' · '), style: KeystoneType.secondary(pal.mu)),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutQuart,
          child: samples.length >= 3
              ? Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SizedBox(height: 48, child: SpeedChart(down: samples)),
                )
              : const SizedBox(width: double.infinity),
        ),
        const SizedBox(height: 16),
        _Control(
          icon: LucideIcons.circlePause,
          title: 'Pause internet',
          sub: 'Stays on the network, no internet',
          on: paused,
          onChanged: onPause,
          state: pauseState,
        ),
        if (pauseState == ControlState.failed)
          _Failed("Couldn't pause it", onRetry: onRetryPause),
        _Control(
          icon: LucideIcons.gauge,
          title: 'Limit speed',
          sub: limitLine ?? 'Off',
          on: limitLine != null,
          onChanged: onLimit,
          state: limitState,
        ),
        if (limitState == ControlState.failed)
          _Failed("Couldn't change the limit", onRetry: onRetryLimit),
        _Row(
          icon: LucideIcons.clock,
          title: 'Schedule',
          sub: 'Pause for a while',
          onTap: onSchedule,
          end: Icon(LucideIcons.chevronRight, color: pal.mu),
        ),
        const SizedBox(height: 20),
        Text(
          'Details',
          style: KeystoneType.caption(
            pal.mu,
          ).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        _Fact('Address', ip),
        _Fact('MAC', mac),
        for (final (label, value) in extraDetails) _Fact(label, value),
        if (onForgetAddress != null) _forget(pal),
        if (wifi && onBlock != null) _blockButton(pal),
      ],
    );
  }

  Widget _lineRow(KeystoneColors pal) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(line, style: KeystoneType.secondary(weak ? pal.warnTx : pal.mu)),
      if (onWhy != null && weak)
        TextButton(
          onPressed: onWhy,
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: Text('Why?', style: KeystoneType.secondary(pal.ac)),
        ),
    ],
  );

  Widget _forget(KeystoneColors pal) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      onPressed: onForgetAddress,
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
      ),
      child: Text(
        'Forget its fixed address',
        style: KeystoneType.secondary(pal.ac),
      ),
    ),
  );

  Widget _blockButton(KeystoneColors pal) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: SizedBox(
      width: double.infinity,
      child: TextButton(
        onPressed: onBlock,
        style: TextButton.styleFrom(
          backgroundColor: pal.node,
          foregroundColor: pal.bad,
          minimumSize: const Size(44, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Text(
          blocked ? 'Unblock this device…' : 'Block this device…',
          style: KeystoneType.body(
            pal.bad,
          ).copyWith(fontWeight: FontWeight.w500),
        ),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.sub,
    required this.end,
    this.onTap,
    this.accent = false,
  });

  final IconData icon;
  final String title, sub;
  final Widget end;
  final VoidCallback? onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final pal = context.ks;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: pal.line)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: pal.tx2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: KeystoneType.body(pal.tx).copyWith(fontSize: 17),
                  ),
                  Text(
                    sub,
                    style: KeystoneType.secondary(accent ? pal.ac : pal.mu),
                  ),
                ],
              ),
            ),
            end,
          ],
        ),
      ),
    );
  }
}

class _Control extends StatelessWidget {
  const _Control({
    required this.icon,
    required this.title,
    required this.sub,
    required this.on,
    required this.onChanged,
    required this.state,
  });

  final IconData icon;
  final String title, sub;
  final bool on;
  final ValueChanged<bool> onChanged;
  final ControlState state;

  @override
  Widget build(BuildContext context) {
    final pal = context.ks;
    final busy = state == ControlState.applying;
    return _Row(
      icon: icon,
      title: title,
      sub: busy ? 'Applying on the router…' : sub,
      accent: busy,
      onTap: busy ? null : () => onChanged(!on),
      end: busy
          ? Padding(
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: pal.ac),
              ),
            )
          : Switch(value: on, onChanged: onChanged, activeTrackColor: pal.ac),
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed(this.title, {this.onRetry});

  final String title;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final pal = context.ks;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: pal.node,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pal.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(LucideIcons.circleAlert, size: 18, color: pal.bad),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: KeystoneType.bodyStrong(pal.tx)),
                Text(
                  "The router didn't answer. Nothing was changed.",
                  style: KeystoneType.caption(pal.mu),
                ),
              ],
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                backgroundColor: pal.tx,
                minimumSize: const Size(44, 44),
                shape: const StadiumBorder(),
              ),
              child: Text(
                'Try again',
                style: KeystoneType.secondary(
                  pal.bg,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);

  final String label, value;

  @override
  Widget build(BuildContext context) {
    final pal = context.ks;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 116,
            child: Text(label, style: KeystoneType.secondary(pal.mu)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(value, style: KeystoneType.address(pal.tx2)),
          ),
        ],
      ),
    );
  }
}
