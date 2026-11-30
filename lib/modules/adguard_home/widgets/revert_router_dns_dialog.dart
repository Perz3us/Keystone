// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/router_dns.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';
import 'package:keystone/modules/adguard_home/widgets/configure_router_dns_dialog.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

class RevertRouterDnsDialog extends ConsumerStatefulWidget {
  const RevertRouterDnsDialog({super.key});

  static Future<bool?> show(BuildContext context) =>
      ksSheet<bool>(context, (_) => const RevertRouterDnsDialog());

  @override
  ConsumerState<RevertRouterDnsDialog> createState() => _RevertState();
}

class _RevertState extends ConsumerState<RevertRouterDnsDialog> {
  RevertPreflight? _plan;
  DnsResult? _result;
  bool _checking = true;
  bool _applying = false;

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
    RevertPreflight? plan;
    try {
      plan = await _actions.revertPreflight();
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
    final result = await _actions.revertDns(_plan!.matched.first);
    if (mounted) {
      setState(() {
        _applying = false;
        _result = result;
      });
    }
  }

  List<Widget> _blocked(BuildContext context, RevertPreflight plan) {
    final (message, key) = plan.state == RevertState.missing
        ? (
            "The router isn't sending lookups to this AdGuard Home.",
            'agh_revert_dns_missing_error',
          )
        : (
            'The router has more than one rule for AdGuard Home. Check it in LuCI.',
            'agh_revert_dns_ambiguous_error',
          );
    return [
      KsBanner(message, bad: true, key: Key(key)),
      if (plan.current.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Lookups go to ${plan.current.join(', ')}',
            style: KeystoneType.secondary(context.ks.mu),
          ),
        ),
    ];
  }

  List<Widget> _summary(BuildContext context, RevertPreflight plan) {
    final ks = context.ks;
    return [
      Text(
        'The router goes back to its own DNS, so ads are no longer blocked '
        'for devices that use the router.',
        style: KeystoneType.body(ks.tx2),
      ),
      const SizedBox(height: 12),
      Text('Taken off', style: KeystoneType.secondary(ks.mu)),
      Text(
        plan.matched.first,
        key: const Key('agh_revert_dns_target_text'),
        style: KeystoneType.address(ks.tx),
      ),
      const SizedBox(height: 8),
      Text('Lookups go to', style: KeystoneType.secondary(ks.mu)),
      Text(
        plan.remaining.isEmpty
            ? "The router's internet provider"
            : plan.remaining.join(', '),
        key: const Key('agh_revert_dns_remaining_text'),
        style: KeystoneType.address(ks.tx),
      ),
      if (plan.remaining.isEmpty)
        const KsBanner(
          'No other DNS servers are set, so the router uses the ones its '
          'internet provider gives it.',
          key: Key('agh_revert_dns_no_remaining_warning'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final plan = _plan;
    final result = _result;
    final done = result?.outcome == DnsOutcome.success;
    final List<Widget> body;
    if (_checking) {
      body = const [DnsWorking('Checking the router…')];
    } else if (_applying) {
      body = const [DnsWorking('Changing the router…')];
    } else if (result != null) {
      body = [
        DnsOutcomeRow(
          titleKey: const Key('agh_revert_dns_result_title'),
          result: result,
          title: outcomeTitle(
            result,
            'Done. The router no longer sends lookups to AdGuard Home.',
            "The router didn't change.",
          ),
          servers: done && result.servers.isNotEmpty
              ? 'Lookups now go to ${result.servers.join(', ')}'
              : null,
        ),
      ];
    } else if (plan == null) {
      body = const [KsBanner("Keystone couldn't check the router.", bad: true)];
    } else if (!plan.canProceed) {
      body = _blocked(context, plan);
    } else {
      body = _summary(context, plan);
    }
    final List<Widget> actions;
    if (_applying) {
      actions = const [];
    } else if (result != null) {
      actions = [
        FilledButton(
          key: const Key('agh_revert_dns_done_btn'),
          onPressed: () => Navigator.of(context).pop(done),
          child: const Text('Done'),
        ),
        if (!done)
          TextButton(
            key: const Key('agh_revert_dns_retry_btn'),
            onPressed: _check,
            child: const Text('Try again'),
          ),
      ];
    } else if (plan != null && !plan.canProceed) {
      actions = [
        FilledButton(
          key: const Key('agh_cancel_revert_dns_btn'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Close'),
        ),
      ];
    } else {
      actions = [
        FilledButton(
          key: const Key('agh_confirm_revert_dns_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: ks.bad,
            foregroundColor: ks.bg,
          ),
          onPressed: plan?.canProceed == true ? _apply : null,
          child: const Text('Stop sending lookups'),
        ),
        TextButton(
          key: const Key('agh_cancel_revert_dns_btn'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
      ];
    }
    return DnsSheet(
      key: const Key('agh_revert_dns_dialog'),
      title: 'Stop sending lookups to AdGuard Home',
      body: body,
      actions: actions,
    );
  }
}
