// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/firewall_security/firewall_checks.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';
import 'package:keystone/modules/firewall_security/firewall_writer.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _protoOptions = [
  ('tcp', 'TCP'),
  ('udp', 'UDP'),
  ('tcp udp', 'TCP and UDP'),
  ('any', 'Any'),
];

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class PortForwardEditor extends ConsumerStatefulWidget {
  const PortForwardEditor({super.key, required this.config, this.editing});

  final FirewallConfig config;
  final PortForward? editing;

  static Future<bool?> show(
    BuildContext context,
    FirewallConfig config, {
    PortForward? editing,
  }) => ksFormRoute<bool>(
    context,
    PortForwardEditor(config: config, editing: editing),
  );

  @override
  ConsumerState<PortForwardEditor> createState() => _PortForwardEditorState();
}

class _PortForwardEditorState extends ConsumerState<PortForwardEditor>
    with FirewallFormState<PortForwardEditor> {
  final _form = GlobalKey<FormState>();
  late final PortForward? _old = widget.editing;
  late final _name = TextEditingController(text: _old?.name ?? '');
  late final _port = TextEditingController(text: _old?.srcPort ?? '');
  late final _from = TextEditingController(text: _old?.srcIp ?? '');
  late final _ip = TextEditingController(text: _old?.destIp ?? '');
  late final _devicePort = TextEditingController(
    text: _old == null || _old.destPort == _old.srcPort ? '' : _old.destPort,
  );
  late String _src;
  late String _dest;
  late String _proto = _old == null ? 'tcp' : protoChoice(_old.proto);
  late String _family = _old?.family ?? 'any';
  late bool _reflect = _old?.reflection ?? true;
  late bool _enabled = _old?.enabled ?? true;

  List<String> get _zones {
    final names = [for (final z in widget.config.zones) z.name];
    return names.isEmpty ? const ['wan', 'lan'] : names;
  }

  String _pick(String? wanted, List<String> fallbacks) {
    final names = _zones;
    for (final w in [wanted, ...fallbacks]) {
      if (w != null && names.contains(w)) return w;
    }
    return names.first;
  }

  @override
  void initState() {
    super.initState();
    final old = _old;
    _src = old == null ? _pick(null, ['wan']) : _pick(old.src, ['wan']);
    _dest = old == null
        ? _pick(widget.config.primaryLanZone, ['lan'])
        : _pick(old.dest, [?widget.config.primaryLanZone, 'lan']);
  }

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _from.dispose();
    _ip.dispose();
    _devicePort.dispose();
    super.dispose();
  }

  Future<void> _pickDevice(List<DeviceChoice> devices) async {
    final ks = context.ks;
    final ip = await ksSheet<String>(
      context,
      (c) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Pick a device', style: KeystoneType.sheetTitle(ks.tx)),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final d in devices)
                  KsRow(
                    title: d.label,
                    subtitle: d.ip,
                    chevron: false,
                    onTap: () => Navigator.pop(c, d.ip),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (ip != null) setState(() => _ip.text = ip);
  }

  Future<void> _submit(String? reason) async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final t = firewallText(context);
    if (!canEdit) {
      return refuse(
        t?.readOnly ??
            'This router account can only view settings, not change them.',
      );
    }
    final port = _port.text.trim();
    final ip = _ip.text.trim();
    final landing = _devicePort.text.trim().isEmpty
        ? port
        : _devicePort.text.trim();
    final source = _from.text.trim();
    final candidate = PortForward(
      section: _old?.section ?? '',
      name: _name.text.trim(),
      src: _src,
      srcPort: port,
      dest: _dest,
      destIp: ip,
      destPort: landing,
      proto: _proto,
      srcIp: source,
      family: _family,
    );
    final clash = conflictingForward(candidate, widget.config.forwards);
    if (clash != null) {
      return refuse(t?.portTaken ?? conflictReason(candidate, clash));
    }
    if (exposesManagement(
      devicePorts: landing,
      destIp: ip,
      managementPorts: await writer.managementPorts(),
      routerHost: writer.routerHost,
    )) {
      return refuse(
        t?.portAdmin ??
            "The router uses this port for its own settings page, so it can't be opened to the internet.",
      );
    }
    final reflect = reason == null && _reflect;
    final values = <String, Object?>{
      'name': candidate.name,
      'src': _src,
      'dest': _dest,
      'proto': _proto == 'any' ? 'all' : _proto,
      'target': 'DNAT',
      'enabled': _enabled ? '1' : '0',
      'src_dport': port,
      'dest_port': landing,
      'dest_ip': ip,
      'src_ip': ?(source.isEmpty ? null : source),
      'reflection': ?(reflect ? null : '0'),
      'family': ?(_family == 'any' ? null : _family),
    };
    final old = _old;
    final dropped = <String>[
      if (source.isEmpty) 'src_ip',
      if (reflect) 'reflection',
      if (_family == 'any') 'family',
    ];
    final name = candidate.name;
    await save(
      () => old == null
          ? writer.addForward(values)
          : writer.saveForward(old.section, values, [
              for (final key in dropped)
                if (old.options.containsKey(key)) key,
            ]),
      done: old == null
          ? 'Port forward "$name" created.'
          : 'Port forward "$name" updated.',
      failed: "Couldn't save the port forward.",
    );
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final devices = watchDevices();
    final id = ref.watch(activeRouterIdProvider);
    final network = ref.watch(networkProvider(id)).valueOrNull?.data;
    final supportsV6 = ref.watch(reviewerProvider);
    final reason = reflectionReason(
      config: widget.config,
      editable: canEdit,
      family: _family,
      src: _src,
      dest: _dest,
      destIp: _ip.text,
      subnets: zoneSubnets(widget.config, _dest, network),
    );
    List<(String, String)> zoneOptions(String current) => [
      for (final z in {..._zones, current}) (z, _cap(zoneName(z))),
    ];
    return KsFormPage(
      title: _old == null ? 'Open a port by hand' : 'Change the open port',
      subtitle: 'Every detail of one port forward',
      action: _old == null ? 'Add' : 'Save',
      busy: busy,
      formKey: _form,
      onAction: () => _submit(reason),
      children: [
        KsField(
          label: 'Name',
          controller: _name,
          validator: (v) => (v ?? '').trim().isEmpty ? 'Give it a name.' : null,
        ),
        const KsSection('From'),
        KsChoice<String>(
          label: 'Comes in from',
          value: _src,
          options: zoneOptions(_src),
          onChanged: (v) => setState(() => _src = v),
        ),
        KsField(
          label: 'Outside port',
          controller: _port,
          hint: '80, or 80,443, or 8000-8010',
          validator: (v) {
            final text = (v ?? '').trim();
            if (text.isEmpty) return 'Enter a port.';
            return validPorts(text) ? null : 'Use ports from 1 to 65535.';
          },
        ),
        KsField(
          label: 'Only from this address (optional)',
          controller: _from,
          hint: '203.0.113.50 or 203.0.113.0/24',
          help: 'Empty lets in anyone on the internet',
          validator: (v) {
            final text = (v ?? '').trim();
            return text.isEmpty || isIpOrCidr(text)
                ? null
                : 'Use an address like 203.0.113.50.';
          },
        ),
        const KsSection('To'),
        KsChoice<String>(
          label: 'Goes to',
          value: _dest,
          options: zoneOptions(_dest),
          onChanged: (v) => setState(() => _dest = v),
        ),
        KsField(
          label: 'Device address',
          controller: _ip,
          hint: '192.168.1.100',
          onChanged: (_) => setState(() {}),
          suffix: devices.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Pick a device',
                  icon: Icon(LucideIcons.monitorSmartphone, color: ks.mu),
                  onPressed: () => _pickDevice(devices),
                ),
          validator: (v) {
            final text = (v ?? '').trim();
            if (text.isEmpty) return 'Enter the device address.';
            if (!isIpv4(text) && !isIpv6(text)) {
              return 'Use an address like 192.168.1.100.';
            }
            if (_family == 'ipv4' && !isIpv4(text)) {
              return 'This needs an IPv4 address.';
            }
            if (_family == 'ipv6' && !isIpv6(text)) {
              return 'This needs an IPv6 address.';
            }
            return null;
          },
        ),
        KsField(
          label: 'Device port (optional)',
          controller: _devicePort,
          hint: 'Same as outside',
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
          title: 'Reach it from home by the outside address',
          subtitle:
              reason ??
              'Devices at home can use the same address as '
                  'outsiders',
          value: reason == null && _reflect,
          onChanged: reason == null
              ? (v) => setState(() => _reflect = v)
              : null,
        ),
        KsSwitchRow(
          title: 'On',
          subtitle: 'Turn off to keep it without using it',
          value: _enabled,
          onChanged: (v) => setState(() => _enabled = v),
        ),
        if (banner != null) KsBanner(banner!, bad: true),
      ],
    );
  }
}
