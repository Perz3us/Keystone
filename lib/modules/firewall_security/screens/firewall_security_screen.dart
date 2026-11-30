// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';
import 'package:keystone/modules/firewall_security/firewall_writer.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import '../widgets/add_port_forward_dialog.dart';
import '../widgets/advanced_custom_rule_dialog.dart';
import '../widgets/advanced_port_forward_dialog.dart';
import '../widgets/block_incoming_traffic_dialog.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

export 'package:keystone/modules/firewall_security/firewall_config.dart'
    show zoneName;

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

bool _blocks(String policy) {
  final p = policy.toUpperCase();
  return p == 'REJECT' || p == 'DROP';
}

bool isProtected(FirewallConfig o) {
  final wan = o.zone('wan');
  return wan == null ? _blocks(o.defaults.input) : _blocks(wan.input);
}

String forwardLine(PortForward f) {
  final proto = f.proto.isEmpty ? '' : ' (${f.proto.toUpperCase()})';
  final to = f.destPort.isEmpty || f.destPort == f.srcPort
      ? f.destIp
      : '${f.destIp} port ${f.destPort}';
  return 'Port ${f.srcPort}$proto goes to $to';
}

String ruleLine(FirewallRule r) {
  final verb = switch (r.target.toUpperCase()) {
    'ACCEPT' => 'Allows',
    'REJECT' || 'DROP' => 'Blocks',
    _ => r.target,
  };
  final what = r.destPort.isEmpty ? 'everything' : 'port ${r.destPort}';
  final p = r.proto;
  final proto = p.isEmpty || p == 'all' || p == 'any'
      ? ''
      : ' (${p.toUpperCase()})';
  final from = [
    'from ${zoneName(r.src)}',
    if (r.srcIp.isNotEmpty) 'address ${r.srcIp}',
    if (r.srcMac.isNotEmpty) r.srcMac.join(', '),
  ].join(' ');
  return '$verb $what$proto $from';
}

String zoneLine(FirewallZone z) {
  String w(String p) => _blocks(p) ? 'blocked' : 'allowed';
  return [
    'Incoming ${w(z.input)}',
    'passing through ${w(z.forward)}',
    if (z.masq) 'shares one address',
  ].join(' · ');
}

bool hasHardwareOffload(String? target) =>
    target != null &&
    (target.startsWith('mediatek/') || target == 'ramips/mt7621');

class FirewallView extends StatelessWidget {
  const FirewallView({
    super.key,
    required this.config,
    required this.canEdit,
    required this.onOpenPort,
    required this.onBlock,
    required this.onForward,
    required this.onDeleteForward,
    required this.onRule,
    required this.onToggleRule,
    required this.onDeleteRule,
    required this.onMoveRule,
    required this.onNewRule,
    required this.onNewForward,
    required this.onOffload,
    this.hardwareOffload = false,
    this.pending = const {},
  });

  final FirewallConfig config;
  final bool canEdit;
  final VoidCallback onOpenPort;
  final VoidCallback onBlock;
  final ValueChanged<PortForward> onForward;
  final ValueChanged<PortForward> onDeleteForward;
  final ValueChanged<FirewallRule> onRule;
  final void Function(FirewallRule, bool) onToggleRule;
  final ValueChanged<FirewallRule> onDeleteRule;
  final void Function(int index, int delta) onMoveRule;
  final VoidCallback onNewRule;
  final VoidCallback onNewForward;
  final bool hardwareOffload;

  final void Function(bool software, bool hardware) onOffload;
  final Set<String> pending;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final o = config;
    final safe = isProtected(o);
    final rules = o.rules;
    final d = o.defaults;

    Widget menu(List<(String, VoidCallback)> items) => PopupMenuButton<int>(
      tooltip: 'More',
      icon: Icon(LucideIcons.ellipsisVertical, color: ks.mu),
      color: ks.sheet,
      onSelected: (i) => items[i].$2(),
      itemBuilder: (_) => [
        for (final (i, (label, _)) in items.indexed)
          PopupMenuItem(
            value: i,
            child: Text(
              label,
              style: KeystoneType.body(label == 'Remove' ? ks.bad : ks.tx),
            ),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            KsDot(safe ? ks.ok : ks.bad, size: 10),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                safe
                    ? "Protected. Nothing from the internet gets in unless "
                          "you open it."
                    : 'The internet can reach this router directly.',
                style: KeystoneType.bodyStrong(ks.tx),
              ),
            ),
          ],
        ),
        KsSection(
          'Open to the internet',
          trailing: canEdit
              ? TextButton(
                  onPressed: onOpenPort,
                  child: const Text('Open a port'),
                )
              : null,
        ),
        if (o.forwards.isEmpty)
          Text(
            'Nothing. Open a port only for something like a game server or '
            'camera that must be reached from outside.',
            style: KeystoneType.secondary(ks.mu),
          ),
        for (final f in o.forwards)
          KsRow(
            leading: const Icon(LucideIcons.doorOpen),
            title: f.name.isEmpty ? 'Port ${f.srcPort}' : f.name,
            subtitle: [forwardLine(f), if (!f.enabled) 'off'].join(' · '),
            chevron: false,
            onTap: canEdit ? () => onForward(f) : null,
            trailing: canEdit
                ? menu([
                    ('Change', () => onForward(f)),
                    ('Remove', () => onDeleteForward(f)),
                  ])
                : null,
          ),
        if (canEdit)
          KsRow(
            title: 'Open a port by hand',
            subtitle: 'Any zone, address, port and protocol',
            leading: Icon(LucideIcons.plus, color: ks.mu),
            onTap: onNewForward,
          ),
        KsSection(
          'Rules',
          trailing: canEdit
              ? TextButton(
                  onPressed: onBlock,
                  child: const Text('Block something'),
                )
              : null,
        ),
        if (rules.isEmpty)
          Text(
            'No rules of your own. The defaults below already block the '
            'internet from coming in.',
            style: KeystoneType.secondary(ks.mu),
          ),
        for (final (i, r) in rules.indexed)
          KsRow(
            leading: const Icon(LucideIcons.shield),
            title: r.name.isEmpty ? 'Rule ${i + 1}' : r.name,
            subtitle: ruleLine(r),
            chevron: false,
            onTap: canEdit ? () => onRule(r) : null,
            trailing: pending.contains(r.section)
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        value: r.enabled,
                        onChanged: canEdit ? (v) => onToggleRule(r, v) : null,
                      ),
                      if (canEdit)
                        menu([
                          ('Change', () => onRule(r)),
                          if (i > 0) ('Move up', () => onMoveRule(i, -1)),
                          if (i < rules.length - 1)
                            ('Move down', () => onMoveRule(i, 1)),
                          ('Remove', () => onDeleteRule(r)),
                        ]),
                    ],
                  ),
          ),
        if (canEdit)
          KsRow(
            title: 'Write a rule by hand',
            subtitle: 'Any zone, address, port and action',
            leading: Icon(LucideIcons.plus, color: ks.mu),
            onTap: onNewRule,
          ),
        const KsSection('Speed'),
        KsSwitchRow(
          leading: const Icon(LucideIcons.zap),
          title: 'Fast path (software offloading)',
          subtitle:
              'Less work for the router. Smooth connection only works with '
              'this off.',
          value: d.flowOffloading,
          busy: pending.contains('offload'),
          onChanged: canEdit
              ? (v) => onOffload(v, v && d.flowOffloadingHw)
              : null,
        ),
        if (d.flowOffloading && (hardwareOffload || d.flowOffloadingHw))
          KsSwitchRow(
            leading: const Icon(LucideIcons.cpu),
            title: 'Hardware fast path',
            subtitle: 'Needs a router chip that supports it',
            value: d.flowOffloadingHw,
            busy: pending.contains('offload'),
            onChanged: canEdit ? (v) => onOffload(true, v) : null,
          ),
        const KsSection('Zones'),
        for (final z in o.zones)
          KsRow(
            leading: const Icon(LucideIcons.layers),
            title: _cap(zoneName(z.name)),
            subtitle: zoneLine(z),
            chevron: false,
          ),
        if (o.forwardings.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            [
              for (final f in o.forwardings)
                _cap('${zoneName(f.src)} can reach ${zoneName(f.dest)}'),
            ].join('\n'),
            style: KeystoneType.secondary(ks.mu),
          ),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            'Flood protection is ${d.synFlood ? 'on' : 'off'}.',
            style: KeystoneType.caption(ks.mu),
          ),
        ),
      ],
    );
  }
}

class FirewallSecurityScreen extends ConsumerStatefulWidget {
  const FirewallSecurityScreen({super.key});

  @override
  ConsumerState<FirewallSecurityScreen> createState() => _FirewallScreenState();
}

class _FirewallScreenState extends ConsumerState<FirewallSecurityScreen> {
  final _pending = <String>{};

  Future<void> _reload() async {
    try {
      await ref
          .read(firewallProvider(ref.read(activeRouterIdProvider)).notifier)
          .refresh();
    } catch (_) {}
  }

  Future<void> _run(String key, Future<ApplyResult> Function() work) async {
    setState(() => _pending.add(key));
    ApplyResult? result;
    try {
      result = await work();
    } catch (_) {}
    await _reload();
    if (!mounted) return;
    setState(() => _pending.remove(key));
    final text = result == null
        ? "The router didn't take that. Nothing was changed."
        : applyText(result);
    if (text != null) ksSay(context, text);
  }

  Future<void> _remove(String what, Future<ApplyResult> Function() work) async {
    final ok = await ksConfirm(
      context,
      title: 'Remove $what?',
      body:
          'The firewall reloads; connections through it may drop for a '
          'moment.',
      action: 'Remove',
      danger: true,
    );
    if (ok && mounted) await _run(what, work);
  }

  String? _problem(Object? error) => switch (error) {
    CoreError(kind: CoreErrorKind.denied) => "This sign-in can't read them.",
    CoreError(kind: CoreErrorKind.notFound) =>
      'This router has no firewall settings.',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    final shown = ref.watch(firewallProvider(id));
    final reply = shown.valueOrNull;
    final data = reply?.data;
    final o = data == null
        ? null
        : FirewallConfig.from(data, errors: reply!.errors);
    final canEdit =
        ref.watch(accessProvider).valueOrNull?.canWriteFirewall ?? true;
    final writer = FirewallWriter.of(ref);

    final Widget body;
    if (o == null && shown.isLoading) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (o == null || !o.readable) {
      final detail = o?.detail ?? _problem(shown.error);
      body = KsNote(
        "Keystone couldn't read the firewall settings."
        '${detail == null ? '' : ' $detail'}',
        action: 'Try again',
        onAction: _reload,
      );
    } else {
      body = FirewallView(
        config: o,
        canEdit: canEdit,
        pending: _pending,
        onOpenPort: () => QuickForwardDialog.show(context, o),
        onBlock: () => IncomingBlockDialog.show(context, o),
        onForward: (f) => PortForwardEditor.show(context, o, editing: f),
        onDeleteForward: (f) => _remove(
          f.name.isEmpty ? 'port ${f.srcPort}' : f.name,
          () => writer.removeSection(f.section),
        ),
        onRule: (r) => CustomRuleEditor.show(context, o, initialRule: r),
        onNewRule: () => CustomRuleEditor.show(context, o),
        onNewForward: () => PortForwardEditor.show(context, o),
        hardwareOffload: hasHardwareOffload(
          ref.watch(capsProvider).valueOrNull?.info.data?.release?.target,
        ),
        onToggleRule: (r, on) =>
            _run(r.section, () => writer.setRuleOn(r.section, on)),
        onDeleteRule: (r) => _remove(
          r.name.isEmpty ? 'this rule' : r.name,
          () => writer.removeSection(r.section),
        ),
        onMoveRule: (i, delta) => _run(
          'move',
          () => writer.moveRule(
            o.rules[i].section,
            o.rules[i + delta].section,
            [for (final r in o.rules) r.section],
          ),
        ),
        onOffload: (sw, hw) async {
          if (hw && !o.defaults.flowOffloadingHw) {
            final ok = await ksConfirm(
              context,
              title: 'Turn on hardware fast path?',
              body:
                  'Some routers and custom firmware lose internet with it on, '
                  'and it skips Smoothing and some proxies. If the internet '
                  'stops, turn it off again or restart the router.',
              action: 'Turn on',
              danger: true,
            );
            if (!ok || !mounted) return;
          }
          await _run(
            'offload',
            () => writer.setOffload(o.defaults.section ?? '', sw, hw),
          );
        },
      );
    }

    return VisibleWhile(
      screen: 'module:firewall',
      child: KsPage(
        title: 'Firewall',
        subtitle: 'What may come in from the internet',
        onRefresh: _reload,
        children: [
          body,
          if (!canEdit)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                "This sign-in can't change the firewall.",
                style: KeystoneType.caption(ks.mu),
              ),
            ),
        ],
      ),
    );
  }
}
