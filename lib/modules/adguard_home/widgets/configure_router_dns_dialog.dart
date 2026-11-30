// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/router_dns.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

class DnsSheet extends StatelessWidget {
  const DnsSheet({
    super.key,
    required this.title,
    required this.body,
    required this.actions,
  });

  final String title;
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.of(context).size.height * 0.85,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: KeystoneType.sheetTitle(context.ks.tx)),
          const SizedBox(height: 8),
          ...body,
          const SizedBox(height: 20),
          ...actions,
        ],
      ),
    ),
  );
}

class DnsWorking extends StatelessWidget {
  const DnsWorking(this.text, {super.key, this.note});

  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            children: [
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Text(text, style: KeystoneType.body(ks.tx2)),
            ],
          ),
        ),
        if (note != null) Text(note!, style: KeystoneType.secondary(ks.mu)),
      ],
    );
  }
}

class DnsOutcomeRow extends StatelessWidget {
  const DnsOutcomeRow({
    super.key,
    required this.titleKey,
    required this.result,
    required this.title,
    this.servers,
  });

  final Key titleKey;
  final DnsResult result;
  final String title;
  final String? servers;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final ok = result.outcome == DnsOutcome.success;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            KsDot(ok ? ks.ok : ks.warn, size: 10),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                key: titleKey,
                style: KeystoneType.bodyStrong(ks.tx),
              ),
            ),
          ],
        ),
        if (servers != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(servers!, style: KeystoneType.secondary(ks.mu)),
          ),
        if (result.unprotected)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              "Saved. This router can't undo changes by itself, so there was no safety net.",
              style: KeystoneType.secondary(ks.mu),
            ),
          ),
      ],
    );
  }
}

String outcomeTitle(DnsResult result, String done, [String failed = '']) =>
    switch (result.outcome) {
      DnsOutcome.success => done,
      DnsOutcome.rolledBack =>
        'The router stopped answering, so it put the old settings back.',
      DnsOutcome.ambiguous =>
        "Keystone can't tell if it worked. Check the router.",
      DnsOutcome.failed => result.message.isEmpty ? failed : result.message,
    };

class _Advisory extends StatelessWidget {
  const _Advisory({
    required this.cardKey,
    required this.textKey,
    required this.notes,
  });

  final Key cardKey;
  final Key textKey;
  final List<String> notes;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Container(
      key: cardKey,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ks.warn.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final note in notes)
            Text(note, key: textKey, style: KeystoneType.secondary(ks.warnTx)),
        ],
      ),
    );
  }
}

class ConfigureRouterDnsDialog extends ConsumerStatefulWidget {
  const ConfigureRouterDnsDialog({super.key});

  static Future<bool?> show(BuildContext context) =>
      ksSheet<bool>(context, (_) => const ConfigureRouterDnsDialog());

  @override
  ConsumerState<ConfigureRouterDnsDialog> createState() => _ConfigureState();
}

class _ConfigureState extends ConsumerState<ConfigureRouterDnsDialog> {
  ConfigurePreflight? _plan;
  DnsResult? _result;
  bool _checking = true;
  bool _applying = false;
  bool _keepOld = false;

  AghActionsNotifier get _actions =>
      ref.read(aghActionsProvider(ref.read(activeRouterIdProvider)).notifier);

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _result = null;
    });
    ConfigurePreflight? plan;
    try {
      plan = await _actions.configurePreflight();
    } catch (_) {
      plan = null;
    }
    if (mounted) {
      setState(() {
        _plan = plan;
        _checking = false;
      });
    }
  }

  Future<void> _apply() async {
    setState(() => _applying = true);
    final result = await _actions.configureDns(_plan!, keepOld: _keepOld);
    if (mounted) {
      setState(() {
        _applying = false;
        _result = result;
      });
    }
  }

  List<Widget> _summary(BuildContext context, ConfigurePreflight plan) {
    final ks = context.ks;
    final blocked = plan.loop != null || plan.conflict != null;
    return [
      Text(
        'The router sends every lookup to AdGuard Home, so ads are blocked '
        'on every device without setting each one up.',
        style: KeystoneType.body(ks.tx2),
      ),
      const SizedBox(height: 12),
      Text('AdGuard Home on this router', style: KeystoneType.secondary(ks.mu)),
      Text(
        plan.forwarder,
        key: const Key('agh_dns_target_forwarder_text'),
        style: KeystoneType.address(ks.tx),
      ),
      if (plan.loop != null)
        KsBanner(
          plan.loop!,
          bad: true,
          key: const Key('agh_dns_loop_error_text'),
        ),
      if (plan.conflict != null)
        KsBanner(
          plan.conflict!,
          bad: true,
          key: const Key('agh_dns_conflict_error_text'),
        ),
      if (plan.hostname != null)
        const KsBanner(
          'The address is a name, not a number. A fixed IP address is more '
          'reliable here.',
        ),
      if (!blocked && plan.notes.isNotEmpty)
        _Advisory(
          cardKey: const Key('agh_dns_advisory_warning_card'),
          textKey: const Key('agh_dns_advisory_warning_text'),
          notes: plan.notes,
        ),
      if (plan.canProceed) ...[
        const KsSection('If AdGuard Home stops'),
        KsChoice<bool>(
          label: 'What the router does',
          value: _keepOld,
          options: const [
            (false, "Nothing works until it's back"),
            (true, 'Use the old servers instead'),
          ],
          help: _keepOld
              ? 'Some lookups may skip AdGuard Home.'
              : 'Every lookup goes through AdGuard Home.',
          onChanged: (keep) => setState(() => _keepOld = keep),
        ),
      ],
    ];
  }

  List<Widget> _outcome(DnsResult result) => [
    DnsOutcomeRow(
      titleKey: const Key('agh_dns_config_result_title'),
      result: result,
      title: outcomeTitle(result, 'Done. Every device now uses AdGuard Home.'),
      servers: result.servers.isEmpty
          ? null
          : 'Lookups go to ${result.servers.join(', ')}',
    ),
    if (result.outcome == DnsOutcome.success && _plan!.notes.isNotEmpty)
      _Advisory(
        cardKey: const Key('agh_dns_result_advisory_card'),
        textKey: const Key('agh_dns_result_advisory_warning_text'),
        notes: _plan!.notes,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final result = _result;
    final List<Widget> body;
    if (_checking) {
      body = const [DnsWorking('Checking the router…')];
    } else if (_applying) {
      body = const [
        DnsWorking(
          'Changing the router…',
          note:
              'If the router stops answering, it puts the old settings back '
              'by itself within 30 seconds.',
        ),
      ];
    } else if (result != null) {
      body = _outcome(result);
    } else if (plan == null) {
      body = const [KsBanner("Keystone couldn't check the router.", bad: true)];
    } else {
      body = _summary(context, plan);
    }
    final List<Widget> actions;
    if (_applying) {
      actions = const [];
    } else if (result != null) {
      actions = [
        FilledButton(
          key: const Key('agh_dns_config_done_btn'),
          onPressed: () =>
              Navigator.of(context).pop(result.outcome == DnsOutcome.success),
          child: const Text('Done'),
        ),
        if (result.outcome != DnsOutcome.success)
          TextButton(onPressed: _check, child: const Text('Try again')),
      ];
    } else {
      actions = [
        FilledButton(
          key: const Key('agh_apply_dns_btn'),
          onPressed: plan?.canProceed == true ? _apply : null,
          child: const Text('Point the router at it'),
        ),
        TextButton(
          key: const Key('agh_cancel_dns_btn'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
      ];
    }
    return DnsSheet(
      title: 'Point the router at AdGuard Home',
      body: body,
      actions: actions,
    );
  }
}
