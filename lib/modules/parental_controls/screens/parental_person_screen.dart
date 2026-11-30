// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import '../parental_provider.dart';
import 'parental_controls_screen.dart';
import 'parental_edit_screen.dart';
import 'parental_words.dart';

class ParentalPersonScreen extends ConsumerStatefulWidget {
  const ParentalPersonScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<ParentalPersonScreen> createState() =>
      _ParentalPersonScreenState();
}

class _ParentalPersonScreenState extends ConsumerState<ParentalPersonScreen> {
  late final _ticker = ParentalTicker('module:parental', () {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _ticker.start(ref);
  }

  @override
  void dispose() {
    _ticker.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    final s = ref.watch(parentalProvider(id));
    final names = deviceNames(ref.watch(devicesProvider(id)).valueOrNull?.data);
    final p = s.byId(widget.id);
    if (p == null) {
      return const KsPage(title: 'Removed', children: [SizedBox.shrink()]);
    }
    final busy = s.pending.contains(p.id);
    final paused = isPausedNow(p);
    void edit() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ParentalEditScreen(existing: p),
      ),
    );

    return VisibleWhile(
      screen: 'module:parental',
      child: KsPage(
        title: p.name,
        subtitle: personStatus(p, used: s.usedBy(p)),
        actions: [
          TextButton(
            onPressed: edit,
            child: Text('Edit', style: KeystoneType.body(ks.mu)),
          ),
        ],
        children: [
          const SizedBox(height: 8),
          if (p.active && p.hasDevices)
            FilledButton(
              onPressed: busy
                  ? null
                  : () => paused
                        ? resumePerson(context, ref, p)
                        : pausePerson(context, ref, p),
              child: Text(paused ? 'Resume internet' : 'Pause internet'),
            ),
          const KsSection('Devices'),
          if (!p.hasDevices)
            KsNote(
              'No devices yet. Rules only work on the devices you pick.',
              action: 'Pick devices',
              onAction: edit,
            )
          else
            for (final m in p.macs)
              KsRow(
                leading: const Icon(LucideIcons.monitorSmartphone),
                title: names[parseMac(m)] ?? m,
                subtitle: m,
                chevron: false,
              ),
          const KsSection('Rules'),
          KsRow(
            leading: const Icon(LucideIcons.moon),
            title: 'Bedtime',
            subtitle: p.hasSchedule ? bedtimeWords(p.schedule!) : 'None',
            onTap: edit,
          ),
          KsRow(
            leading: const Icon(LucideIcons.hourglass),
            title: 'Daily limit',
            subtitle: p.hasLimit
                ? '${limitWords(p.dailyMinutes!)} a day'
                : 'None',
            onTap: edit,
          ),
          KsRow(
            leading: const Icon(LucideIcons.shieldCheck),
            title: 'Site filter',
            subtitle: filterWords(p.contentFilter),
            onTap: edit,
          ),
          KsSwitchRow(
            leading: const Icon(LucideIcons.power),
            title: 'Rules on',
            subtitle: 'Turn off for free access without losing the rules',
            value: p.active,
            busy: busy,
            onChanged: (_) async {
              final r = await parentalOf(ref).setEnabled(p, !p.active);
              if (context.mounted) parentalSay(context, r);
            },
          ),
          const SizedBox(height: 16),
          KsRow(
            leading: Icon(LucideIcons.userX, color: context.ks.bad),
            title: 'Remove ${p.name}',
            danger: true,
            chevron: false,
            onTap: () async {
              final ok = await ksConfirm(
                context,
                title: 'Remove ${p.name}?',
                body: 'Their devices get normal internet again.',
                action: 'Remove',
                danger: true,
              );
              if (!ok || !context.mounted) return;
              final r = await parentalOf(ref).remove(p);
              if (context.mounted && parentalSay(context, r)) {
                Navigator.pop(context);
              }
            },
          ),
        ],
      ),
    );
  }
}
