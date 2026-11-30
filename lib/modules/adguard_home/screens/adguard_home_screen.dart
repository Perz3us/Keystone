// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/adguard_profile.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_demo.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';
import 'package:keystone/modules/adguard_home/data/router_dns.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_credentials_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_custom_rules_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_filter_lists_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_pause_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_profile_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_top_lists_bottom_sheet.dart';
import 'package:keystone/modules/adguard_home/widgets/configure_router_dns_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/revert_router_dns_dialog.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const List<(AghPeriod, String, String)> _periods = [
  (AghPeriod.day, 'Last 24 hours', '24 hours'),
  (AghPeriod.week, 'Last 7 days', '7 days'),
  (AghPeriod.month, 'Last 30 days', '30 days'),
  (AghPeriod.all, 'Everything kept', 'All'),
];

enum _Rate {
  s5('Every 5 seconds', Duration(seconds: 5)),
  s10('Every 10 seconds', Duration(seconds: 10)),
  s30('Every 30 seconds', Duration(seconds: 30)),
  manual('Only when I pull down', Duration.zero);

  const _Rate(this.label, this.every);

  final String label;
  final Duration every;
}

String _count(int n) => n >= 10000
    ? '${(n / 1000).round()}k'
    : NumberFormat('#,##0', 'en_US').format(n);

String _stateLine(AghOverview? data, {required bool failed}) {
  if (failed) return "Keystone can't reach AdGuard Home.";
  final status = data?.status;
  if (status == null) return 'Checking AdGuard Home…';
  if (!status.running) {
    return 'AdGuard Home is stopped, so nothing is blocked.';
  }
  switch (status.protection) {
    case AghProtection.paused:
      final left = status.pausedUntil!.difference(DateTime.now());
      return 'Paused. Blocking starts again in '
          '${math.max(1, (left.inSeconds / 60).ceil())} min.';
    case AghProtection.disabled:
      return 'Ad blocking is off.';
    case AghProtection.enabled:
      final stats = data!.stats;
      if (stats == null || stats.queries == 0) {
        return 'Blocking ads and trackers on every device.';
      }
      return 'Blocking ads and trackers. '
          '${stats.blockRate.toStringAsFixed(0)}% of lookups were blocked.';
  }
}

String? _errorText(Object? error, AghOverview? data) {
  if (error is AghError) {
    return switch (error.kind) {
      AghErrorKind.auth => null,
      AghErrorKind.notAdGuard =>
        'Something else answers on that port, not AdGuard Home.',
      AghErrorKind.unreachable || AghErrorKind.timeout || AghErrorKind.busy =>
        "AdGuard Home isn't answering. Pull down to try again.",
      AghErrorKind.bad => error.message,
      AghErrorKind.http => 'Unexpected refresh failure: ${error.message}',
    };
  }
  if (error != null) return 'Unexpected refresh failure: $error';
  if (data?.statsError != null || data?.filterError != null) {
    return "Some numbers couldn't be read this time.";
  }
  return null;
}

class AdGuardHomeScreen extends ConsumerStatefulWidget {
  const AdGuardHomeScreen({super.key});

  @override
  ConsumerState<AdGuardHomeScreen> createState() => _AdGuardHomeState();
}

class _AdGuardHomeState extends ConsumerState<AdGuardHomeScreen> {
  _Rate _rate = _Rate.s10;
  AsyncValue<Reply<AghOverview>>? _shown;
  String? _shownFor;
  Timer? _minute;
  DateTime? _until;

  String? get _id => ref.read(activeRouterIdProvider);

  AghActionsNotifier get _act => ref.read(aghActionsProvider(_id).notifier);

  @override
  void dispose() {
    _minute?.cancel();
    super.dispose();
  }

  void _countdown(bool run) {
    if (!run) {
      _minute?.cancel();
      _minute = null;
      return;
    }
    _minute ??= ref.read(pollTimerProvider)(const Duration(minutes: 1), () {
      _minute = null;
      if (!mounted) return;
      if (_until!.isAfter(DateTime.now())) {
        setState(() {});
      } else {
        unawaited(_refresh());
      }
    });
  }

  Future<void> _refresh() async {
    final id = _id;
    ref.invalidate(aghDetectProvider(id));
    final query = ref.read(aghQueryProvider(id)).valueOrNull;
    if (query != null) {
      await ref.read(aghOverviewProvider((id, query)).notifier).refresh();
    }
    if (ref.read(aghProfilesProvider(id)).valueOrNull?.active.onThisRouter ??
        false) {
      await ref.read(aghRouterProvider((id, null)).notifier).refresh();
    }
  }

  Future<void> _protect(bool on) async {
    if (on) {
      await _act.setProtection(true);
      return;
    }
    final pause = await AdGuardPauseDialog.show(context);
    if (pause != null) await _act.setProtection(false, pause: pause);
  }

  Future<void> _openWeb(AghStatus? status, AghDetect? detect) async {
    final instance = await ref.read(aghInstanceProvider(_id).future);
    if (!mounted) return;
    if (instance.api is AghDemo) {
      ksSay(context, 'The demo has no AdGuard Home page to open.');
      return;
    }
    final profile = instance.profile;
    final host = profile.address.trim();
    final url = Uri(
      scheme: instance.api.https ? 'https' : 'http',
      host: host.isEmpty ? '127.0.0.1' : host,
      port: profile.onThisRouter
          ? status?.httpPort ?? detect?.webPort ?? 3000
          : profile.port,
    );
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _pickInstance(AghProfiles profiles) async {
    final ks = context.ks;
    final store = ref.read(aghProfilesProvider(_id).notifier);
    final active = profiles.active;
    final action = await ksSheet<VoidCallback>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Which AdGuard Home', style: KeystoneType.sheetTitle(ks.tx)),
          const SizedBox(height: 8),
          for (final p in profiles.all)
            KsRow(
              key: Key('agh_profile_item_${p.id}'),
              title: p.label,
              subtitle: p.onThisRouter
                  ? 'On this router'
                  : '${p.address}:${p.port}',
              trailing: p == active
                  ? Icon(LucideIcons.check, color: ks.ac)
                  : null,
              chevron: false,
              onTap: () => Navigator.pop(sheet, () => store.select(p.id)),
            ),
          KsRow(
            key: const Key('agh_add_external_profile_button'),
            title: 'Add one on another device',
            onTap: () =>
                Navigator.pop(sheet, () => AdGuardProfileDialog.show(context)),
          ),
          if (!active.onThisRouter) ...[
            KsRow(
              key: const Key('agh_edit_active_profile_button'),
              title: 'Edit ${active.label}',
              onTap: () => Navigator.pop(
                sheet,
                () => AdGuardProfileDialog.show(context, profile: active),
              ),
            ),
            KsRow(
              key: const Key('agh_delete_active_profile_button'),
              title: 'Remove ${active.label}',
              danger: true,
              chevron: false,
              onTap: () => Navigator.pop(sheet, () => _remove(active)),
            ),
          ],
        ],
      ),
    );
    action?.call();
  }

  Future<void> _remove(AghServer profile) async {
    final go = await ksConfirm(
      context,
      title: 'Remove ${profile.label}?',
      body: 'Keystone forgets this AdGuard Home and its password.',
      action: 'Remove',
      danger: true,
    );
    if (!go) return;
    try {
      await ref.read(aghProfilesProvider(_id).notifier).remove(profile.id);
    } catch (_) {
      if (mounted) ksSay(context, "Couldn't remove it. Try again.");
    }
  }

  Future<void> _pickPeriod(AghPeriod current) async {
    final ks = context.ks;
    final picked = await ksSheet<AghPeriod>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (period, label, _) in _periods)
            KsRow(
              title: label,
              chevron: false,
              trailing: period == current
                  ? Icon(LucideIcons.check, color: ks.ac)
                  : null,
              onTap: () => Navigator.pop(sheet, period),
            ),
        ],
      ),
    );
    if (picked != null) {
      ref.read(aghViewProvider(_id).notifier).setPeriod(picked);
    }
  }

  List<Widget> _serviceRows(
    AghActions actions,
    RouterFacts? facts, {
    required bool running,
  }) {
    final service = facts?.service;
    if (service != null && !service.manageable) return const [];
    final busy = actions.serviceBusy;
    VoidCallback? run(String action) =>
        busy ? null : () => _act.serviceAction(action);
    return [
      KsSwitchRow(
        title: 'Start with the router',
        value: service?.enabled ?? false,
        onChanged: busy
            ? null
            : (on) => _act.serviceAction(on ? 'enable' : 'disable'),
      ),
      if (running) ...[
        KsRow(title: 'Restart', chevron: false, onTap: run('restart')),
        KsRow(
          key: const Key('agh_service_stop_button'),
          title: 'Stop',
          danger: true,
          chevron: false,
          onTap: run('stop'),
        ),
      ] else
        KsRow(title: 'Start', chevron: false, onTap: run('start')),
      if (actions.serviceError != null)
        KsBanner(
          actions.serviceError!,
          bad: true,
          key: const Key('agh_service_error_banner'),
        ),
    ];
  }

  List<Widget> _unreachable(
    AghActions actions,
    RouterFacts? facts, {
    required bool local,
    required AghDetect? detect,
  }) {
    final ks = context.ks;
    final lead = detect?.missing ?? false
        ? "AdGuard Home isn't installed on this router.\n\n"
        : detect?.stopped ?? false
        ? 'AdGuard Home is installed but not running.\n\n'
        : '';
    return [
      Text(
        lead +
            (local
                ? 'Keystone works with AdGuard Home that is already set up '
                      'on the router. Make sure its service is running, or '
                      'add one that runs on another device.'
                : 'Check the address and that the other device is on.'),
        key: const Key('agh_discovery_error_view'),
        style: KeystoneType.body(ks.tx2),
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('agh_error_retry_button'),
        onPressed: _refresh,
        child: const Text('Try again'),
      ),
      if (local)
        TextButton(
          key: const Key('agh_configure_external_button'),
          onPressed: () => AdGuardProfileDialog.show(context),
          child: const Text('Add one on another device'),
        ),
      if (detect?.stopped ?? false) ...[
        const KsSection('Service'),
        ..._serviceRows(actions, facts, running: false),
      ],
    ];
  }

  List<Widget> _lookups(AghStats stats, AghPeriod period) {
    final ks = context.ks;
    String firstTwo(List<AghTop> tops) =>
        tops.take(2).map((t) => t.name).join(', ');
    return [
      KsSection(
        'Lookups',
        trailing: TextButton(
          key: const Key('agh_stats_period_button'),
          onPressed: () => _pickPeriod(period),
          child: Text(_periods.firstWhere((p) => p.$1 == period).$3),
        ),
      ),
      Text(
        '${_count(stats.queries)} lookups, ${_count(stats.blocked)} blocked, '
        '${stats.avgMs.toStringAsFixed(0)} ms each',
        style: KeystoneType.body(
          ks.tx,
        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
      if (stats.topBlocked.isNotEmpty)
        KsRow(
          key: const Key('agh_top_blocked_view_all_button'),
          title: 'Most blocked',
          subtitle: firstTwo(stats.topBlocked),
          onTap: () => AdGuardTopListsBottomSheet.show(context, stats),
        ),
      if (stats.topClients.isNotEmpty)
        KsRow(
          title: 'Busiest devices',
          subtitle: firstTwo(stats.topClients),
          onTap: () => AdGuardTopListsBottomSheet.show(context, stats, tab: 2),
        ),
    ];
  }

  List<Widget> _routerRows({
    required AghOverview data,
    required AghDetect? detect,
    required RouterFacts? facts,
  }) {
    final dnsmasq = dnsmasqSection(detect?.dhcp ?? const []);
    final servers = serversOf(dnsmasq);
    final stats = data.stats;
    final forwarded = routing(
      local: true,
      running: data.status.running,
      dnsPort: data.status.dnsPort,
      dnsmasqPort: dnsmasqPort(dnsmasq),
      servers: servers,
      dnat: facts?.dnat ?? false,
      lookups: stats?.queries ?? 0,
      clientsSeen: stats?.topClients.any((t) => t.count > 0) ?? false,
    ).forwarded;
    return [
      const KsSection('Router'),
      KsRow(
        key: const Key('agh_configure_router_dns_btn'),
        title: forwarded ? 'Every device uses it' : 'Point the router at it',
        subtitle: forwarded
            ? 'The router sends all lookups to AdGuard Home'
            : 'Some devices may skip AdGuard Home',
        onTap: () => ConfigureRouterDnsDialog.show(context),
      ),
      if (forwarded || servers.isNotEmpty)
        KsRow(
          key: const Key('agh_revert_router_dns_btn'),
          title: 'Stop sending lookups to it',
          danger: true,
          chevron: false,
          onTap: () => RevertRouterDnsDialog.show(context),
        ),
    ];
  }

  List<Widget> _content({
    required AghOverview? data,
    required Object? error,
    required AghProfiles profiles,
    required AghDetect? detect,
    required RouterFacts? facts,
    required AghActions actions,
    required AghView view,
  }) {
    final ks = context.ks;
    final local = profiles.active.onThisRouter;
    final status = data?.status;
    final stats = data?.stats;
    final filtering = data?.filtering;
    final auth = error is AghError && error.kind == AghErrorKind.auth;
    final problem = _errorText(error, data);
    final protectionText = actions.protectionError ?? actions.protectionNote;
    return [
      if (auth)
        KsNote(
          'AdGuard Home needs its own sign-in to show numbers and change '
          'settings.',
          key: const Key('agh_auth_required_banner'),
          action: 'Sign in',
          onAction: () => AdGuardCredentialsDialog.show(context),
        )
      else if (problem != null)
        KsBanner(
          problem,
          bad: true,
          key: const Key('agh_general_error_banner'),
        ),
      if (!local)
        const KsNote(
          'This AdGuard Home runs on another device. Devices only use it if '
          'the router or the devices point to it.',
          key: Key('agh_external_topology_disclaimer'),
        ),
      if (status != null && status.running)
        KsSwitchRow(
          key: const Key('agh_protection_toggle_switch'),
          title: 'Block ads and trackers',
          subtitle: status.enabled ? 'Turn off to pause it' : null,
          value: status.enabled,
          busy: actions.protectionBusy,
          onChanged: actions.protectionBusy ? null : _protect,
        ),
      if (protectionText != null)
        KsBanner(
          protectionText,
          bad: actions.protectionError != null,
          key: const Key('agh_protection_error_banner'),
        ),
      if (stats != null)
        ..._lookups(stats, view.period)
      else if (data?.statsError != null)
        KsBanner(data!.statsError!),
      const KsSection('What it blocks'),
      KsRow(
        key: const Key('agh_filtering_card'),
        title: 'Block lists',
        subtitle: filtering == null
            ? data?.filterError ?? 'Reading…'
            : '${filtering.enabledBlocklists} on, '
                  '${_count(filtering.totalRules)} rules',
        onTap: () => AdGuardFilterListsDialog.show(context),
      ),
      KsRow(
        key: const Key('agh_manage_user_rules_button'),
        title: 'Your own rules',
        subtitle: filtering == null || filtering.customRules.isEmpty
            ? 'Block or allow single sites'
            : '${filtering.customRules.length} rules',
        onTap: () => AdGuardCustomRulesDialog.show(
          context,
          filtering?.customRules ?? const [],
        ),
      ),
      if (local && data != null)
        ..._routerRows(data: data, detect: detect, facts: facts),
      if (local && status != null) ...[
        const KsSection('Service'),
        Text(
          [
            status.running ? 'Running' : 'Stopped',
            if (status.version.isNotEmpty) status.version,
            if (facts?.memoryMb != null)
              '${facts!.memoryMb!.toStringAsFixed(0)} MB memory',
          ].join(', '),
          style: KeystoneType.secondary(ks.mu),
        ),
      ],
      if (local)
        ..._serviceRows(actions, facts, running: status?.running ?? false),
      const KsSection('More'),
      KsRow(
        key: const Key('agh_appbar_web_ui_button'),
        title: 'Open AdGuard Home in the browser',
        onTap: () => _openWeb(status, detect),
      ),
      KsChoice<_Rate>(
        label: 'Update the numbers',
        value: _rate,
        options: [for (final rate in _Rate.values) (rate, rate.label)],
        onChanged: (rate) {
          setState(() => _rate = rate);
          ref.read(aghViewProvider(_id).notifier).setEvery(rate.every);
        },
      ),
      if (profiles.all.length <= 1 && local)
        KsRow(
          key: const Key('agh_add_external_profile_button'),
          title: 'Use one on another device',
          onTap: () => AdGuardProfileDialog.show(context),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    if (_shownFor != id) {
      _shown = null;
      _shownFor = id;
    }
    final profiles = ref.watch(aghProfilesProvider(id)).valueOrNull;
    final local = profiles?.active.onThisRouter ?? true;
    final detect = local ? ref.watch(aghDetectProvider(id)).valueOrNull : null;
    final queryState = ref.watch(aghQueryProvider(id));
    final query = queryState.valueOrNull;
    if (query != null) {
      final live = ref.watch(aghOverviewProvider((id, query)));
      if (live.hasValue || live.hasError) _shown = live;
    }
    final idle = detect?.idle ?? false;
    final data = idle ? null : _shown?.valueOrNull?.data;
    final error =
        _shown?.error ?? (queryState.hasError ? queryState.error : null);
    final auth = error is AghError && error.kind == AghErrorKind.auth;
    final failed = idle || (data == null && error != null && !auth);
    final loading = !idle && data == null && error == null;
    final facts = local && !idle
        ? ref.watch(aghRouterProvider((id, null))).valueOrNull?.data
        : null;
    final actions = ref.watch(aghActionsProvider(id));
    final view = ref.watch(aghViewProvider(id));
    final visible = ref.watch(visibleProvider).contains(aghScreen);
    _until = data?.status.protection == AghProtection.paused
        ? data!.status.pausedUntil
        : null;
    _countdown(visible && _until != null);

    final List<Widget> children;
    if (loading || profiles == null) {
      children = const [
        Padding(
          key: Key('agh_initial_loading_view'),
          padding: EdgeInsets.symmetric(vertical: 24),
          child: LinearProgressIndicator(),
        ),
      ];
    } else if (failed) {
      children = _unreachable(actions, facts, local: local, detect: detect);
    } else {
      children = _content(
        data: data,
        error: error,
        profiles: profiles,
        detect: detect,
        facts: facts,
        actions: actions,
        view: view,
      );
    }
    return VisibleWhile(
      screen: aghScreen,
      child: KsPage(
        title: 'Ad blocking',
        subtitle: loading
            ? 'Checking AdGuard Home…'
            : _stateLine(data, failed: failed),
        onRefresh: _refresh,
        actions: [
          if (profiles != null &&
              (profiles.all.length > 1 || !profiles.active.onThisRouter))
            TextButton(
              key: const Key('agh_profile_selector_button'),
              onPressed: () => _pickInstance(profiles),
              child: Text(
                profiles.active.label,
                style: KeystoneType.body(ks.mu),
              ),
            ),
        ],
        children: children,
      ),
    );
  }
}
