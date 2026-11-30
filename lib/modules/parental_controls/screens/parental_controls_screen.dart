// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import '../parental_models.dart';
import '../parental_provider.dart';
import 'parental_edit_screen.dart';
import 'parental_person_screen.dart';
import 'parental_words.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

bool parentalSay(BuildContext context, String? problem) {
  if (problem != null) ksSay(context, problem);
  return problem == null;
}

ParentalNotifier parentalOf(WidgetRef ref) =>
    ref.read(parentalProvider(ref.read(activeRouterIdProvider)).notifier);

class ParentalTicker {
  ParentalTicker(this.screen, this.tick);

  final String screen;
  final VoidCallback tick;
  Timer? _timer;

  void start(WidgetRef ref) {
    _timer ??= Timer.periodic(const Duration(seconds: 60), (_) {
      if (ref.read(visibleProvider).contains(screen)) tick();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

Future<void> pausePerson(
  BuildContext context,
  WidgetRef ref,
  KidProfile p,
) async {
  final d = await ksSheet<PauseDuration>(context, (c) {
    final ks = c.ks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Pause ${p.name}', style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 4),
        Text(
          'Their devices stay on Wi-Fi but get no internet.',
          style: KeystoneType.secondary(ks.mu),
        ),
        const SizedBox(height: 8),
        for (final d in PauseDuration.values)
          KsRow(
            title: pauseWords(d),
            chevron: false,
            onTap: () => Navigator.pop(c, d),
          ),
      ],
    );
  });
  if (d == null || !context.mounted) return;
  for (final mac in p.macs) {
    final safe = await confirmNotThisPhone(context, mac: mac);
    if (!context.mounted) return;
    if (!safe) {
      ksSay(context, "That's this phone, so it wasn't paused.");
      return;
    }
  }
  final r = await parentalOf(ref).pause(p, d);
  if (context.mounted) parentalSay(context, r);
}

Future<void> resumePerson(
  BuildContext context,
  WidgetRef ref,
  KidProfile p,
) async {
  final r = await parentalOf(ref).resume(p);
  if (context.mounted) parentalSay(context, r);
}

class ParentalListView extends StatelessWidget {
  const ParentalListView({
    super.key,
    required this.people,
    required this.statusOf,
    required this.onOpen,
    required this.onPause,
    required this.onResume,
    required this.onAdd,
    this.pending = const {},
    this.onActivity,
  });

  final List<KidProfile> people;
  final String Function(KidProfile) statusOf;
  final ValueChanged<KidProfile> onOpen;
  final ValueChanged<KidProfile> onPause;
  final ValueChanged<KidProfile> onResume;
  final VoidCallback onAdd;
  final Set<String> pending;
  final VoidCallback? onActivity;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    if (people.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Text(
            'Add someone, pick their devices, then pause their internet '
            'with one tap, give them a bedtime or a daily limit, and filter '
            'adult sites.',
            style: KeystoneType.body(ks.tx2),
          ),
          const SizedBox(height: 20),
          FilledButton(onPressed: onAdd, child: const Text('Add a person')),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const KsSection('People'),
        for (final p in people)
          KsRow(
            leading: const Icon(LucideIcons.user),
            title: p.name,
            subtitle: statusOf(p),
            onTap: () => onOpen(p),
            chevron: false,
            trailing: pending.contains(p.id)
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : !p.active || !p.hasDevices
                ? Icon(LucideIcons.chevronRight, color: ks.mu)
                : TextButton(
                    onPressed: () => isPausedNow(p) ? onResume(p) : onPause(p),
                    child: Text(isPausedNow(p) ? 'Resume' : 'Pause'),
                  ),
          ),
        KsRow(
          title: 'Add a person',
          leading: Icon(LucideIcons.plus, color: ks.mu),
          onTap: onAdd,
        ),
        if (onActivity != null)
          KsRow(
            leading: const Icon(LucideIcons.history),
            title: 'Activity',
            subtitle: 'Pauses, bedtimes and changes',
            onTap: onActivity,
          ),
      ],
    );
  }
}

class ParentalControlsScreen extends ConsumerStatefulWidget {
  const ParentalControlsScreen({super.key});

  @override
  ConsumerState<ParentalControlsScreen> createState() =>
      _ParentalControlsScreenState();
}

class _ParentalControlsScreenState
    extends ConsumerState<ParentalControlsScreen> {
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

  void _push(Widget page, {bool dialog = false}) => Navigator.of(context).push(
    MaterialPageRoute<void>(fullscreenDialog: dialog, builder: (_) => page),
  );

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    final s = ref.watch(parentalProvider(id));
    final people = s.people;
    return VisibleWhile(
      screen: 'module:parental',
      child: KsPage(
        title: 'Parental Controls',
        subtitle: 'Bedtimes, daily limits and site filters per person',
        onRefresh: ref.read(parentalProvider(id).notifier).refresh,
        children: [
          if (s.loading)
            const Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            ParentalListView(
              people: people,
              statusOf: (p) => personStatus(p, used: s.usedBy(p)),
              pending: s.pending,
              onOpen: (p) => _push(ParentalPersonScreen(id: p.id)),
              onPause: (p) => pausePerson(context, ref, p),
              onResume: (p) => resumePerson(context, ref, p),
              onAdd: () => _push(const ParentalEditScreen(), dialog: true),
              onActivity: s.activity.isEmpty
                  ? null
                  : () => _push(const ParentalActivityScreen()),
            ),
        ],
      ),
    );
  }
}

class ParentalActivityScreen extends ConsumerWidget {
  const ParentalActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ks = context.ks;
    final log = ref
        .watch(parentalProvider(ref.watch(activeRouterIdProvider)))
        .activity;
    String when(DateTime t) {
      final l = t.toLocal();
      final now = DateTime.now();
      final day = l.year == now.year && l.month == now.month && l.day == now.day
          ? 'Today'
          : '${l.day}/${l.month}';
      return '$day ${hhmm(l.hour, l.minute)}';
    }

    return KsPage(
      title: 'Activity',
      actions: [
        if (log.isNotEmpty)
          TextButton(
            onPressed: () async {
              final ok = await ksConfirm(
                context,
                title: 'Clear the activity?',
                body: 'The rules stay as they are.',
                action: 'Clear',
                danger: true,
              );
              if (!ok || !context.mounted) return;
              final r = await parentalOf(ref).clearActivity();
              if (!context.mounted) return;
              if (parentalSay(context, r)) Navigator.pop(context);
            },
            child: Text('Clear', style: KeystoneType.body(ks.mu)),
          ),
      ],
      children: [
        if (log.isEmpty)
          Text('Nothing yet.', style: KeystoneType.body(ks.mu))
        else
          for (final e in log)
            KsRow(
              title: '${e.ownerName}: ${eventWords(e.kind)}',
              subtitle: when(e.at),
              chevron: false,
            ),
      ],
    );
  }
}
