// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

class BanSheet extends StatefulWidget {
  const BanSheet({
    super.key,
    required this.macAddress,
    required this.clientName,
    this.ipAddress,
    this.ssid,
    this.iface,
    this.banned = false,
    required this.onBan,
    this.onUnban,
  });

  final String macAddress;
  final String clientName;
  final String? ipAddress;
  final String? ssid;
  final String? iface;
  final bool banned;
  final Future<void> Function(int banTimeSeconds) onBan;
  final Future<void> Function()? onUnban;

  @override
  State<BanSheet> createState() => _BlockSheetState();
}

const _lengths = <(Duration?, String)>[
  (Duration(minutes: 5), '5 min'),
  (Duration(minutes: 15), '15 min'),
  (Duration(hours: 1), '1 hour'),
  (Duration(days: 1), 'A day'),
  (null, 'Until…'),
];

class _BlockSheetState extends State<BanSheet> {
  Duration? _length = const Duration(minutes: 5);
  DateTime _until = DateTime.now().add(const Duration(minutes: 30));
  var _busy = false;
  var _mine = false;

  @override
  void initState() {
    super.initState();
    isThisPhone(mac: widget.macAddress, ip: widget.ipAddress).then((yes) {
      if (mounted) setState(() => _mine = yes);
    });
  }

  int get _seconds {
    final fixed = _length;
    if (fixed != null) return fixed.inSeconds;
    final left = _until.difference(DateTime.now()).inSeconds;
    return left > 0 ? left : 0;
  }

  String _untilText() {
    final at = TimeOfDay.fromDateTime(_until).format(context);
    if (DateUtils.isSameDay(_until, DateTime.now())) return 'Today at $at';
    final day = MaterialLocalizations.of(context).formatMediumDate(_until);
    return '$day at $at';
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final from = _until.isAfter(now)
        ? _until
        : now.add(const Duration(minutes: 30));
    final day = await showDatePicker(
      context: context,
      initialDate: from,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(from),
    );
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (at.isBefore(now.add(const Duration(seconds: 30)))) {
      ksSay(context, 'Pick a time later than now.');
      return;
    }
    setState(() {
      _until = at;
      _length = null;
    });
  }

  Future<void> _do(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final blocked = widget.banned;
    final name = widget.clientName;
    final unblock = widget.onUnban;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          blocked ? '$name is blocked' : 'Block $name',
          style: KeystoneType.sheetTitle(ks.tx),
        ),
        const SizedBox(height: 4),
        Text(
          blocked
              ? 'Change how long, or let it back on.'
              : 'It can\'t join your Wi-Fi until the time is up.',
          style: KeystoneType.secondary(ks.mu),
        ),
        if (_mine)
          const KsBanner(
            'This is your phone. Blocking it also cuts Keystone off from '
            'the router.',
            bad: true,
          ),
        const SizedBox(height: 16),
        KsChips<Duration?>(
          options: _lengths,
          selected: _length,
          onSelected: (d) => d == null ? _pick() : setState(() => _length = d),
        ),
        if (_length == null)
          KsRow(title: 'Until', subtitle: _untilText(), onTap: _pick),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy || _seconds < 30
              ? null
              : () => _do(() => widget.onBan(_seconds)),
          style: FilledButton.styleFrom(
            backgroundColor: ks.bad,
            foregroundColor: ks.bg,
          ),
          child: Text(blocked ? 'Change' : 'Block'),
        ),
        if (blocked && unblock != null)
          TextButton(
            onPressed: _busy ? null : () => _do(unblock),
            child: const Text('Let it back on'),
          ),
      ],
    );
  }
}
