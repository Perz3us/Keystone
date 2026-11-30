// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/firewall_security/firewall_checks.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';
import 'package:keystone/modules/firewall_security/firewall_writer.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

enum _Kind { address, port, service }

const _services = [
  ('Telnet (Insecure Shell)', '23', 'tcp'),
  ('SMB / Windows Sharing', '445', 'tcp'),
  ('NetBIOS', '137-139', 'tcp udp'),
  ('RDP (Remote Desktop)', '3389', 'tcp'),
];

const _protoOptions = [
  ('tcp', 'TCP'),
  ('udp', 'UDP'),
  ('tcp udp', 'TCP and UDP'),
];

class IncomingBlockDialog extends ConsumerStatefulWidget {
  const IncomingBlockDialog({super.key, required this.config});

  final FirewallConfig config;

  static Future<bool?> show(BuildContext context, FirewallConfig config) =>
      ksFormRoute<bool>(context, IncomingBlockDialog(config: config));

  @override
  ConsumerState<IncomingBlockDialog> createState() => _IncomingBlockState();
}

class _IncomingBlockState extends ConsumerState<IncomingBlockDialog>
    with FirewallFormState<IncomingBlockDialog> {
  final _form = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _port = TextEditingController();
  _Kind _kind = _Kind.address;
  String _proto = 'tcp';
  int _service = 0;

  @override
  void dispose() {
    _address.dispose();
    _port.dispose();
    super.dispose();
  }

  BlockCheck? _check() {
    switch (_kind) {
      case _Kind.address:
        final text = _address.text.trim();
        if (!isIpOrCidr(text)) return null;
        return blockPreflight(widget.config, source: text);
      case _Kind.port:
        final text = _port.text.trim();
        if (text.isEmpty || !validPorts(text)) return null;
        return blockPreflight(widget.config, port: text, proto: _proto);
      case _Kind.service:
        final (_, port, proto) = _services[_service];
        return blockPreflight(widget.config, port: port, proto: proto);
    }
  }

  Future<void> _submit(BlockCheck? check) async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final t = firewallText(context);
    if (!canEdit) {
      return refuse(
        t?.readOnly ??
            'This router account can only view settings, not change them.',
      );
    }
    final zone = check?.zone ?? widget.config.primaryLanZone;
    if (zone == null) {
      return refuse(
        t?.blockUnknown ?? "Couldn't tell which zone to block safely.",
      );
    }
    final values = <String, Object?>{
      'src': 'wan',
      'dest': zone,
      'target': 'DROP',
      'enabled': '1',
    };
    final String label;
    switch (_kind) {
      case _Kind.address:
        final ip = _address.text.trim();
        final ok = await confirmNotThisPhone(context, ip: ip);
        if (!ok || !mounted) return;
        label = ip;
        values['src_ip'] = ip;
      case _Kind.port:
        label = 'Port_${_port.text.trim()}';
        values['dest_port'] = _port.text.trim();
        values['proto'] = _proto;
      case _Kind.service:
        final (name, port, proto) = _services[_service];
        label = name;
        values['dest_port'] = port;
        values['proto'] = proto;
    }
    final name = 'Block_Incoming_$label'.replaceAll(
      RegExp(r'[^A-Za-z0-9]'),
      '_',
    );
    values['name'] = name;
    await save(
      () => writer.addRule(values),
      done: 'Incoming connection block rule created for "$name".',
      failed: "Couldn't save the block rule.",
    );
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final check = _check();
    final state = check?.state;
    return KsFormPage(
      title: 'Block something',
      subtitle: 'Stop a connection coming in from the internet',
      action: state == BlockState.blocked ? 'Add a rule anyway' : 'Block',
      busy: busy,
      formKey: _form,
      onAction: state == BlockState.unknown ? null : () => _submit(check),
      children: [
        KsChips<_Kind>(
          options: const [
            (_Kind.address, 'An address'),
            (_Kind.port, 'A port'),
            (_Kind.service, 'A risky service'),
          ],
          selected: _kind,
          onSelected: (v) => setState(() => _kind = v),
        ),
        if (_kind == _Kind.address)
          KsField(
            label: 'Internet address',
            controller: _address,
            hint: '198.51.100.25 or 198.51.100.0/24',
            help: 'One address, or a whole range',
            onChanged: (_) => setState(() {}),
            validator: (v) {
              final text = (v ?? '').trim();
              if (text.isEmpty) return 'Enter an address.';
              return isIpOrCidr(text)
                  ? null
                  : 'Use an address like 198.51.100.25.';
            },
          ),
        if (_kind == _Kind.port) ...[
          KsField(
            label: 'Port',
            controller: _port,
            hint: '8080 or 8000-8080',
            onChanged: (_) => setState(() {}),
            validator: (v) {
              final text = (v ?? '').trim();
              if (text.isEmpty) return 'Enter a port.';
              return validPorts(text) ? null : 'Use a port like 8080.';
            },
          ),
          KsChoice<String>(
            label: 'Kind of traffic',
            value: _proto,
            options: _protoOptions,
            onChanged: (v) => setState(() => _proto = v),
          ),
        ],
        if (_kind == _Kind.service)
          KsChoice<int>(
            label: 'Service',
            value: _service,
            help: 'Old services that attackers often look for',
            options: [
              for (final (i, (name, port, _)) in _services.indexed)
                (i, '$name · port $port'),
            ],
            onChanged: (v) => setState(() => _service = v),
          ),
        if (state == BlockState.blocked)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: KsDot(ks.ok),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    "Already blocked. The firewall turns this away by "
                    "default, so there's nothing to add.",
                    style: KeystoneType.secondary(ks.tx2),
                  ),
                ),
              ],
            ),
          ),
        if (state == BlockState.allowed)
          KsBanner(
            'This is let in right now'
            '${(check!.by ?? '').isEmpty ? '' : ' by "${check.by}"'}. '
            'Blocking it overrides that.',
          ),
        if (state == BlockState.unknown)
          const KsBanner(
            "Keystone can't tell whether this is let in, so it won't add a "
            'rule that might clash. Check the firewall rules first.',
            bad: true,
          ),
        if (banner != null) KsBanner(banner!, bad: true),
      ],
    );
  }
}
