// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';
import 'package:keystone/modules/noobwrt/slow/slow_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/modules/diagnostics/dns_speed.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_provider.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(activeRouterIdProvider);
    final check = ref.watch(troubleshootProvider(id));
    final checker = ref.read(troubleshootProvider(id).notifier);
    void push(Widget w) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
    return KsPage(
      title: 'Troubleshoot',
      subtitle: 'Find out why the internet is slow or down',
      children: [
        CheckView(
          running: check.running,
          progress: check.progress,
          step: check.step,
          report: check.report,
          error: check.error,
          onRun: checker.runCheck,
          onCancel: checker.cancel,
        ),
        const KsSection('Tools'),
        KsRow(
          leading: const Icon(LucideIcons.gauge),
          title: 'Why is it slow?',
          subtitle: 'Signal, line, Wi-Fi and busy devices in one go',
          onTap: () => push(
            SlowScreen(
              checks: () => routerSlowChecks(
                noobBus(ref),
                ref
                    .read(devicesProvider(ref.read(activeRouterIdProvider)))
                    .valueOrNull
                    ?.data,
              ),
            ),
          ),
        ),
        KsRow(
          leading: const Icon(LucideIcons.radar),
          title: 'Ping',
          subtitle: 'See if an address answers, and how fast',
          onTap: () => ksSheet<void>(context, (_) => const _PingSheet()),
        ),
        KsRow(
          leading: const Icon(LucideIcons.route),
          title: 'Trace the route',
          subtitle: 'Every stop on the way to an address',
          onTap: () => ksSheet<void>(context, (_) => const _TraceSheet()),
        ),
        KsRow(
          leading: const Icon(LucideIcons.search),
          title: 'Look up a name',
          subtitle: 'What address a website name points to',
          onTap: () => ksSheet<void>(context, (_) => const _LookupSheet()),
        ),
        KsRow(
          leading: const Icon(LucideIcons.zap),
          title: 'Fastest DNS',
          subtitle: 'Compare name lookup services',
          onTap: () => push(const DnsSpeedScreen()),
        ),
        KsRow(
          leading: const Icon(LucideIcons.network),
          title: 'Routes and connections',
          subtitle: 'Where traffic goes, and who the router can see',
          onTap: () => push(const NetworkTablesScreen()),
        ),
        KsRow(
          leading: const Icon(LucideIcons.brushCleaning),
          title: 'Clear the name cache',
          subtitle: 'When a website moved and still opens the old place',
          onTap: () async {
            if (!await ksConfirm(
              context,
              title: 'Clear the name cache?',
              body:
                  'The router forgets the names it remembered and looks '
                  'them up again. Nothing else changes.',
              action: 'Clear',
            )) {
              return;
            }
            final r = await checker.clearCache();
            if (context.mounted) {
              ksSay(
                context,
                r == null
                    ? "That didn't work."
                    : r.ok
                    ? 'Cleared.'
                    : "That didn't work: ${r.message}",
              );
            }
          },
        ),
        KsRow(
          leading: const Icon(LucideIcons.copy),
          title: 'Copy a report',
          subtitle:
              "For whoever helps you. It includes the router's log, so read "
              'it before you send it.',
          onTap: () async {
            final r = await checker.report();
            if (r == null) {
              if (context.mounted) ksSay(context, "Couldn't make a report.");
              return;
            }
            await Clipboard.setData(ClipboardData(text: r));
            if (context.mounted) ksSay(context, 'Report copied.');
          },
        ),
      ],
    );
  }
}

String statusWord(CheckStatus s) => switch (s) {
  CheckStatus.healthy => 'Fine',
  CheckStatus.degraded => 'Slow',
  CheckStatus.failureConfirmed => 'Broken',
  CheckStatus.suspected => 'Maybe a problem',
  CheckStatus.inconclusive => 'Not sure',
  CheckStatus.notTested => 'Not checked',
  CheckStatus.unsupported => "Can't check here",
  CheckStatus.notApplicable => 'Not needed',
};

Color statusColor(KeystoneColors ks, CheckStatus s) => switch (s) {
  CheckStatus.healthy => ks.ok,
  CheckStatus.failureConfirmed => ks.bad,
  CheckStatus.degraded || CheckStatus.suspected => ks.warn,
  _ => ks.line,
};

const _plain = <String, (String, String)>{
  'router_management_api': (
    'Keystone can reach the router',
    'Signed in and answering.',
  ),
  'wan_interface_state': ("The router's internet connection", 'Connected.'),
  'default_route_verification': (
    'A way out to the internet',
    'The router knows where to send traffic.',
  ),
  'gateway_reachability': ("Your provider's equipment", 'It answers.'),
  'dns_resolution': ('Website names', 'Names turn into addresses.'),
  'ipv4_external_reachability': ('Reaching the internet', 'Websites load.'),
  'ipv6_external_reachability': ('Reaching the internet over IPv6', 'Works.'),
  'client_forwarding_policy': (
    'Devices can get out',
    'The firewall lets them through.',
  ),
  'path_mtu_check': ('Packet size', "Big downloads aren't being broken up."),
};

(String, String) plainCheck(String id, CheckStatus s, String engineLine) {
  final p = _plain[id];
  if (p == null) return (id, engineLine);
  final line = switch (s) {
    CheckStatus.healthy => p.$2,
    CheckStatus.notApplicable when id == 'ipv6_external_reachability' =>
      "This network doesn't use IPv6.",
    CheckStatus.suspected when id == 'gateway_reachability' =>
      "It didn't answer a ping. Many providers block that, so the internet "
          'can still be fine.',
    _ => engineLine,
  };
  return (p.$1, line);
}

class CheckView extends StatelessWidget {
  const CheckView({
    super.key,
    required this.running,
    this.progress = 0,
    this.step,
    this.report,
    this.error,
    this.onRun,
    this.onCancel,
  });

  final bool running;
  final double progress;
  final String? step;
  final CheckReport? report;
  final String? error;
  final VoidCallback? onRun;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    if (running) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: progress <= 0 ? null : progress.clamp(0, 1).toDouble(),
              minHeight: 6,
              backgroundColor: ks.line,
              color: ks.ac,
            ),
          ),
          const SizedBox(height: 10),
          Text(step ?? 'Checking…', style: KeystoneType.secondary(ks.tx2)),
          TextButton(onPressed: onCancel, child: const Text('Stop')),
        ],
      );
    }
    final r = report;
    if (r == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Keystone checks the cable or SIM, the router, names and the '
            'internet, and tells you what is wrong. It takes about half a '
            'minute and changes nothing.',
            style: KeystoneType.body(ks.tx2),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error!, style: KeystoneType.secondary(ks.bad)),
          ],
          const SizedBox(height: 14),
          FilledButton(onPressed: onRun, child: const Text('Check everything')),
        ],
      );
    }
    final problems = r.findings.where((f) => f.status.isProblem).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 10),
              child: KsDot(statusColor(ks, r.verdict), size: 10),
            ),
            Expanded(
              child: Text(
                r.verdict == CheckStatus.healthy
                    ? "Everything's working."
                    : r.headline,
                style: KeystoneType.bodyStrong(ks.tx),
              ),
            ),
          ],
        ),
        for (final f in problems) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ks.node,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ks.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.title, style: KeystoneType.bodyStrong(ks.tx)),
                const SizedBox(height: 4),
                Text(f.description, style: KeystoneType.secondary(ks.tx2)),
                for (final (i, s) in f.steps.indexed)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '${i + 1}. $s',
                      style: KeystoneType.secondary(ks.tx),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const KsSection('What was checked'),
        for (final t in r.checks)
          for (final (title, line) in [
            plainCheck(t.id, t.status, t.explanation),
          ])
            KsRow(
              leading: KsDot(statusColor(ks, t.status)),
              title: title,
              subtitle: line,
              trailing: Text(
                statusWord(t.status),
                style: KeystoneType.caption(ks.mu),
              ),
            ),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: onRun, child: const Text('Check again')),
      ],
    );
  }
}

class _ToolSheet extends StatefulWidget {
  const _ToolSheet({
    required this.title,
    required this.hint,
    required this.action,
    required this.busy,
    required this.onRun,
    required this.result,
  });

  final String title;
  final String hint;
  final String action;
  final bool busy;
  final ValueChanged<String> onRun;
  final Widget? result;

  @override
  State<_ToolSheet> createState() => _ToolSheetState();
}

class _ToolSheetState extends State<_ToolSheet> {
  final _c = TextEditingController(text: '1.1.1.1');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    void run() {
      final v = _c.text.trim();
      if (v.isNotEmpty && !widget.busy) widget.onRun(v);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 12),
        TextField(
          controller: _c,
          autocorrect: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => run(),
          style: KeystoneType.body(ks.tx),
          decoration: ksInput(context, hint: widget.hint),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: widget.busy ? null : run,
          child: Text(widget.busy ? 'Working…' : widget.action),
        ),
        if (widget.result != null) ...[
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.4,
            ),
            child: SingleChildScrollView(child: widget.result),
          ),
        ],
      ],
    );
  }
}

String _ms(double? v) => v == null ? '–' : '${v.round()} ms';

String pingLine(PingResult p) {
  if (p.received == 0) {
    return p.error?.isNotEmpty == true
        ? "${p.target} didn't answer: ${p.error}"
        : "${p.target} didn't answer.";
  }
  return '${p.received} of ${p.sent} answered · '
      '${_ms(p.avg)} on average'
      '${p.max == null ? '' : ', slowest ${_ms(p.max)}'}';
}

class _PingSheet extends ConsumerWidget {
  const _PingSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(activeRouterIdProvider);
    final s = ref.watch(troubleshootProvider(id));
    final p = s.ping;
    return _ToolSheet(
      title: 'Ping',
      hint: 'An address or website',
      action: 'Ping',
      busy: s.pinging,
      onRun: (v) => ref.read(troubleshootProvider(id).notifier).ping(v),
      result: p == null
          ? null
          : Text(pingLine(p), style: KeystoneType.body(context.ks.tx)),
    );
  }
}

class _TraceSheet extends ConsumerWidget {
  const _TraceSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    final s = ref.watch(troubleshootProvider(id));
    final r = s.trace;
    return _ToolSheet(
      title: 'Trace the route',
      hint: 'An address or website',
      action: 'Trace',
      busy: s.tracing,
      onRun: (v) => ref.read(troubleshootProvider(id).notifier).trace(v),
      result: r == null
          ? null
          : r.hops.isEmpty
          ? Text(
              "Couldn't trace it${r.error == null ? '' : ': ${r.error}'}",
              style: KeystoneType.body(ks.mu),
            )
          : Column(children: [for (final h in r.hops) _hop(ks, h)]),
    );
  }

  Widget _hop(KeystoneColors ks, TraceHop h) => KsRow(
    leading: SizedBox(
      width: 22,
      child: Text('${h.number}', style: KeystoneType.caption(ks.mu)),
    ),
    title: h.timeout ? 'No answer' : h.ip ?? h.host ?? '*',
    subtitle: h.host != null && h.host != h.ip ? h.host : null,
    trailing: Text(
      h.times.isEmpty ? '' : _ms(h.times.reduce((a, b) => a < b ? a : b)),
      style: KeystoneType.caption(ks.mu),
    ),
  );
}

class _LookupSheet extends ConsumerWidget {
  const _LookupSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    final s = ref.watch(troubleshootProvider(id));
    final r = s.lookup;
    return _ToolSheet(
      title: 'Look up a name',
      hint: 'A website, like example.com',
      action: 'Look up',
      busy: s.lookingUp,
      onRun: (v) => ref.read(troubleshootProvider(id).notifier).lookup(v),
      result: r == null
          ? null
          : r.addresses.isEmpty
          ? Text(
              "${r.query} doesn't point anywhere"
              "${r.error == null ? '.' : ': ${r.error}'}",
              style: KeystoneType.body(ks.mu),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final a in r.addresses)
                  KsRow(
                    leading: const Icon(LucideIcons.mapPin),
                    title: a,
                    chevron: false,
                  ),
                if (r.aliases.isNotEmpty)
                  KsRow(
                    leading: const Icon(LucideIcons.tag),
                    title: 'Also called',
                    subtitle: r.aliases.join(', '),
                  ),
                if (r.server != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Answered by ${r.server}',
                      style: KeystoneType.caption(ks.mu),
                    ),
                  ),
              ],
            ),
    );
  }
}

class DnsSpeedScreen extends ConsumerWidget {
  const DnsSpeedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    final s = ref.watch(dnsSpeedProvider(id));
    final c = ref.read(dnsSpeedProvider(id).notifier);
    final results = [...s.shown]
      ..sort(
        (a, b) => (a.median ?? double.infinity).compareTo(
          b.median ?? double.infinity,
        ),
      );
    return KsPage(
      title: 'Fastest DNS',
      subtitle: 'Lower is faster. Your router\'s own service is marked.',
      children: [
        KsChips<DnsVantage>(
          options: const [
            (DnsVantage.phone, 'From this phone'),
            (DnsVantage.router, 'From the router'),
          ],
          selected: s.vantage,
          onSelected: s.running ? (_) {} : c.setVantage,
        ),
        const SizedBox(height: 14),
        s.running
            ? OutlinedButton(onPressed: c.cancel, child: const Text('Stop'))
            : FilledButton(
                onPressed: () => c.start(),
                child: Text(results.isEmpty ? 'Test' : 'Test again'),
              ),
        if (results.isNotEmpty) const KsSection('Results'),
        for (final r in results)
          KsRow(
            title: r.router ? 'Your router · ${r.name}' : r.name,
            subtitle: r.server,
            leading: KsDot(identical(r, s.fastest) ? ks.ok : ks.line),
            trailing: Text(switch (r.status) {
              DnsStatus.testing => 'Testing…',
              DnsStatus.untested => '',
              _ when r.median != null => _ms(r.median),
              _ => 'No answer',
            }, style: KeystoneType.secondary(ks.tx2)),
          ),
      ],
    );
  }
}

class NetworkTablesScreen extends ConsumerWidget {
  const NetworkTablesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    final tables = ref.watch(tablesProvider(id));
    final s = tables.valueOrNull ?? const NetTables();
    final ct = s.conntrack;
    final max = ct?.max;
    return KsPage(
      title: 'Routes and connections',
      onRefresh: () => ref.refresh(tablesProvider(id).future),
      children: [
        if (tables.isLoading && s.routes.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (ct != null && max != null && max > 0) ...[
          const KsSection('Connections'),
          Text(
            '${ct.count} of $max the router can keep track of',
            style: KeystoneType.secondary(ks.tx2),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: (ct.count / max).clamp(0, 1).toDouble(),
              minHeight: 6,
              backgroundColor: ks.line,
              color: ct.count * 100 / max >= 90 ? ks.bad : ks.ac,
            ),
          ),
        ] else if (ct != null) ...[
          const KsSection('Connections'),
          Text(
            '${ct.count} connections right now',
            style: KeystoneType.secondary(ks.tx2),
          ),
        ],
        if (s.routes.isNotEmpty) const KsSection('Routes'),
        for (final r in s.routes)
          KsRow(
            leading: Icon(r.isDefault ? LucideIcons.globe : LucideIcons.route),
            title: r.isDefault ? 'Internet' : r.destination,
            subtitle: [
              if (r.gateway != null) 'through ${r.gateway}',
              if (r.iface != null) 'on ${r.iface}',
            ].join(' '),
          ),
        if (s.neighbours.isNotEmpty) const KsSection('Seen nearby'),
        for (final n in s.neighbours)
          KsRow(
            leading: const Icon(LucideIcons.monitorSmartphone),
            title: n.ip,
            subtitle: [?n.mac, ?n.iface].join(' · '),
            trailing: Text(
              n.state.toLowerCase(),
              style: KeystoneType.caption(ks.mu),
            ),
          ),
        if (!tables.isLoading && s.routes.isEmpty && ct == null)
          const KsNote("The router didn't share its tables."),
      ],
    );
  }
}
