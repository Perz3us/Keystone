// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const List<(String, String, Duration)> _presets = [
  ('agh_pause_15m_option', '15 minutes', Duration(minutes: 15)),
  ('agh_pause_30m_option', '30 minutes', Duration(minutes: 30)),
  ('agh_pause_1h_option', '1 hour', Duration(hours: 1)),
  ('agh_pause_24h_option', 'A day', Duration(hours: 24)),
];

class AdGuardPauseDialog extends StatelessWidget {
  const AdGuardPauseDialog({super.key});

  static Future<Duration?> show(BuildContext context) =>
      ksSheet<Duration>(context, (_) => const AdGuardPauseDialog());

  Future<void> _pickMoment(BuildContext context) async {
    final now = DateTime.now();
    final suggested = now.add(const Duration(hours: 1));
    final day = await showDatePicker(
      context: context,
      initialDate: suggested,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(suggested),
    );
    if (time == null || !context.mounted) return;
    final wait = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    ).difference(DateTime.now());
    if (wait <= Duration.zero) {
      ksSay(context, 'Pick a time later than now.');
    } else {
      Navigator.of(context).pop(wait);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Pause ad blocking', style: KeystoneType.sheetTitle(context.ks.tx)),
      const SizedBox(height: 8),
      for (final (key, label, length) in _presets)
        KsRow(
          key: Key(key),
          title: label,
          chevron: false,
          onTap: () => Navigator.of(context).pop(length),
        ),
      KsRow(
        key: const Key('agh_pause_custom_option'),
        title: 'Until…',
        onTap: () => _pickMoment(context),
      ),
      KsRow(
        key: const Key('agh_pause_off_option'),
        title: 'Until I turn it back on',
        chevron: false,
        onTap: () => Navigator.of(context).pop(Duration.zero),
      ),
    ],
  );
}
