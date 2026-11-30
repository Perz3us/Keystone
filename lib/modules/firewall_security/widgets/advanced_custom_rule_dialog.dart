// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/modules/firewall_security/firewall_checks.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';
import 'package:keystone/modules/firewall_security/firewall_writer.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const _targets = [
  ('ACCEPT', 'Let it through'),
  ('REJECT', 'Block it and say so'),
  ('DROP', 'Block it silently'),
];

const _protoOptions = [
  ('any', 'Any'),
  ('tcp', 'TCP'),
  ('udp', 'UDP'),
  ('tcp udp', 'TCP and UDP'),
  ('icmp', 'Ping (ICMP)'),
];

final _mac = RegExp(r'^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$');

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

List<String> _macs(String text) => [
  for (final m in text.split(RegExp(r'[\s,]+')))
    if (m.isNotEmpty) m,
];

class CustomRuleEditor extends ConsumerStatefulWidget {
  const CustomRuleEditor({super.key, required this.config, this.initialRule});

  final FirewallConfig config;
  final FirewallRule? initialRule;

  static Future<bool?> show(
    BuildContext context,
    FirewallConfig config, {
    FirewallRule? initialRule,
  }) => ksFormRoute<bool>(
    context,
    CustomRuleEditor(config: config, initialRule: initialRule),
  );

  @override
  ConsumerState<CustomRuleEditor> createState() => _CustomRuleEditorState();
}

class _CustomRuleEditorState extends ConsumerState<CustomRuleEditor>
    with FirewallFormState<CustomRuleEditor> {
  final _form = GlobalKey<FormState>();
  late final FirewallRule? _old = widget.initialRule;
  late final _name = TextEditingController(text: _old?.name ?? '');
  late final _srcIp = TextEditingController(text: _old?.srcIp ?? '');
  late final _srcMac = TextEditingController(text: _old?.srcMac.join(', '));
  late final _destIp = TextEditingController(text: _old?.destIp ?? '');
  late final _destPort = TextEditingController(text: _old?.destPort ?? '');
  late String _src;
  late String _dest;
  late String _target = _targets.any((t) => t.$1 == _old?.target)
      ? _old!.target
      : 'DROP';
  late String _proto = _old == null ? 'any' : protoChoice(_old.proto);
  late String _family = _old?.family ?? 'any';
  late bool _enabled = _old?.enabled ?? true;

  List<String> get _zones => [for (final z in widget.config.zones) z.name];

  @override
  void initState() {
    super.initState();
    final names = _zones;
    final old = _old;
    var src = old?.src.toLowerCase() == 'any' ? '*' : old?.src ?? '';
    if (src.isEmpty) src = names.contains('wan') ? 'wan' : _first(names, '*');
    var dest = old?.dest.toLowerCase() == 'any' ? '*' : old?.dest ?? '';
    if (dest.isEmpty && old == null) {
      dest = names.contains('lan') ? 'lan' : _first(names, '*');
    }
    _src = src;
    _dest = dest;
  }

  String _first(List<String> names, String fallback) =>
      names.isEmpty ? fallback : names.first;

  @override
  void dispose() {
    _name.dispose();
    _srcIp.dispose();
    _srcMac.dispose();
    _destIp.dispose();
    _destPort.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final t = firewallText(context);
    if (!canEdit) {
      return refuse(
        t?.readOnly ??
            'This router account can only view settings, not change them.',
      );
    }
    final macs = [
      for (final m in _macs(_srcMac.text)) m.toUpperCase().replaceAll('-', ':'),
    ];
    final srcIp = _srcIp.text.trim();
    final destIp = _destIp.text.trim();
    final destPort = _destPort.text.trim();
    if (await wouldLockOutAdmin(
      target: _target,
      srcZone: _src,
      destZone: _dest,
      srcMac: macs,
      srcIp: srcIp,
      destPort: destPort,
      proto: _proto,
      managementPorts: await writer.managementPorts(),
      routerId: writer.routerId,
    )) {
      return refuse(
        'Safety guard blocked rule: This DROP/REJECT rule affects the '
        'managing device or router management path and would cause network '
        'lockout.',
      );
    }
    if (!mounted) return;
    final name = _name.text.trim();
    final values = <String, Object?>{
      'name': name,
      'src': _src,
      'dest': ?(_dest.isEmpty ? null : _dest),
      'target': _target,
      'enabled': _enabled ? '1' : '0',
      'proto': ?(_proto == 'any' ? null : _proto),
      'src_mac': ?(macs.isEmpty
          ? null
          : (macs.length == 1 ? macs.first : macs)),
      'src_ip': ?(srcIp.isEmpty ? null : srcIp),
      'dest_ip': ?(destIp.isEmpty ? null : destIp),
      'dest_port': ?(destPort.isEmpty ? null : destPort),
      'family': ?(_family == 'any' ? null : _family),
    };
    final old = _old;
    await save(
      () => old == null
          ? writer.addRule(values)
          : writer.saveRule(old.section, values, [
              for (final key in const [
                'proto',
                'src_mac',
                'src_ip',
                'dest_ip',
                'dest_port',
                'family',
              ])
                if (!values.containsKey(key) && old.options.containsKey(key))
                  key,
            ]),
      done: old == null
          ? 'Security rule "$name" created.'
          : 'Security rule "$name" updated.',
      failed: "Couldn't save the rule.",
    );
  }

  @override
  Widget build(BuildContext context) {
    final supportsV6 = ref.watch(reviewerProvider);
    final from = ['*', ..._zones];
    if (!from.contains(_src)) from.add(_src);
    final to = ['*', ..._zones];
    if (!to.contains(_dest)) to.add(_dest);
    return KsFormPage(
      title: _old == null ? 'Write a rule' : 'Change the rule',
      subtitle: 'What to do with traffic that matches',
      action: _old == null ? 'Add' : 'Save',
      busy: busy,
      formKey: _form,
      onAction: _submit,
      children: [
        KsField(
          label: 'Name',
          controller: _name,
          hint: 'For example Block old camera',
          validator: (v) => (v ?? '').trim().isEmpty ? 'Give it a name.' : null,
        ),
        KsChoice<String>(
          label: 'Do this',
          value: _target,
          options: _targets,
          onChanged: (v) => setState(() => _target = v),
        ),
        const KsSection('When it comes from'),
        KsChoice<String>(
          label: 'Zone',
          value: _src,
          options: [for (final z in from) (z, _cap(zoneName(z)))],
          onChanged: (v) => setState(() => _src = v),
        ),
        KsField(
          label: 'Address (optional)',
          controller: _srcIp,
          hint: '203.0.113.50 or 203.0.113.0/24',
          validator: (v) {
            final text = (v ?? '').trim();
            return text.isEmpty || isIpOrCidr(text)
                ? null
                : 'Use an address like 203.0.113.50.';
          },
        ),
        KsField(
          label: 'Device addresses (optional)',
          controller: _srcMac,
          hint: 'AA:BB:CC:DD:EE:FF',
          help: 'Separate several with commas',
          validator: (v) {
            for (final m in _macs(v ?? '')) {
              if (!_mac.hasMatch(m)) return '"$m" isn\'t a device address.';
            }
            return null;
          },
        ),
        const KsSection('And goes to'),
        KsChoice<String>(
          label: 'Zone',
          value: _dest,
          options: [
            for (final z in to)
              (z, z.isEmpty ? 'The router itself' : _cap(zoneName(z))),
          ],
          onChanged: (v) => setState(() => _dest = v),
        ),
        KsField(
          label: 'Address (optional)',
          controller: _destIp,
          hint: '192.168.1.100 or 192.168.1.0/24',
          validator: (v) {
            final text = (v ?? '').trim();
            return text.isEmpty || isIpOrCidr(text)
                ? null
                : 'Use an address like 192.168.1.100.';
          },
        ),
        KsField(
          label: 'Port (optional)',
          controller: _destPort,
          hint: '80, 443 or 8000-8080',
          validator: (v) {
            final text = (v ?? '').trim();
            return text.isEmpty || validPorts(text)
                ? null
                : 'Use ports from 1 to 65535.';
          },
        ),
        const KsSection('Details'),
        KsChoice<String>(
          label: 'Kind of traffic',
          value: _proto,
          options: _protoOptions,
          onChanged: (v) => setState(() => _proto = v),
        ),
        KsChoice<String>(
          label: 'Address type',
          value: _family,
          help: supportsV6 || _family == 'ipv6'
              ? null
              : "This router's firewall can't do IPv6",
          options: [
            ('any', 'IPv4 and IPv6'),
            ('ipv4', 'IPv4 only'),
            if (supportsV6 || _family == 'ipv6') ('ipv6', 'IPv6 only'),
          ],
          onChanged: (v) => setState(() => _family = v),
        ),
        KsSwitchRow(
          title: 'On',
          value: _enabled,
          onChanged: (v) => setState(() => _enabled = v),
        ),
        if (banner != null) KsBanner(banner!, bad: true),
      ],
    );
  }
}
