// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/modules/firewall_security/firewall_checks.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';
import 'package:keystone/modules/firewall_security/firewall_writer.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

enum _Preset { plex, minecraft, web, custom }

const _protoOptions = [
  ('tcp', 'TCP'),
  ('udp', 'UDP'),
  ('tcp udp', 'TCP and UDP'),
];

String _protoLabel(String proto) => switch (proto) {
  'tcp' => 'TCP',
  'udp' => 'UDP',
  _ => 'TCP and UDP',
};

const _portHelp = 'Use a port like 8080, or a range like 8000-8010.';

class QuickForwardDialog extends ConsumerStatefulWidget {
  const QuickForwardDialog({super.key, required this.config});

  final FirewallConfig config;

  static Future<bool?> show(BuildContext context, FirewallConfig config) =>
      ksFormRoute<bool>(context, QuickForwardDialog(config: config));

  @override
  ConsumerState<QuickForwardDialog> createState() => _QuickForwardState();
}

class _QuickForwardState extends ConsumerState<QuickForwardDialog>
    with FirewallFormState<QuickForwardDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _port = TextEditingController();
  final _devicePort = TextEditingController();
  final _address = TextEditingController();
  _Preset _preset = _Preset.plex;
  String _proto = 'tcp';
  bool _typed = false;
  String? _picked;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _devicePort.dispose();
    _address.dispose();
    super.dispose();
  }

  (String, String, String) _info() {
    final t = firewallText(context);
    return switch (_preset) {
      _Preset.plex => (t?.presetPlex ?? 'Plex Media Server', '32400', 'tcp'),
      _Preset.minecraft => (
        t?.presetMinecraft ?? 'Minecraft server',
        '25565',
        'tcp udp',
      ),
      _Preset.web => (t?.presetWeb ?? 'Website (HTTP/HTTPS)', '80,443', 'tcp'),
      _Preset.custom => (
        t?.presetOther ?? 'Something else',
        _port.text.trim(),
        _proto,
      ),
    };
  }

  Future<void> _submit(List<DeviceChoice> devices) async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final t = firewallText(context);
    if (!canEdit) {
      return refuse(
        t?.readOnly ??
            'This router account can only view settings, not change them.',
      );
    }
    DeviceChoice? device;
    var ip = _address.text.trim();
    if (devices.isNotEmpty && !_typed) {
      device = devices.firstWhere(
        (d) => d.ip == _picked,
        orElse: () => devices.first,
      );
      ip = device.ip;
    }
    if (!isIpv4(ip)) {
      return refuse('Please select or enter a valid IPv4 address.');
    }
    final (label, port, proto) = _info();
    final custom = _preset == _Preset.custom;
    final name = custom ? _name.text.trim() : label;
    final devicePort = _devicePort.text.trim();
    final landing = custom && devicePort.isNotEmpty ? devicePort : port;
    final dest = widget.config.primaryLanZone ?? 'lan';
    final candidate = PortForward(
      src: 'wan',
      dest: dest,
      srcPort: port,
      proto: proto,
      destIp: ip,
    );
    if (conflictingForward(candidate, widget.config.forwards) != null) {
      return refuse(t?.portTaken ?? 'Another rule already uses this port.');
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
    final shown = device?.label ?? ip;
    await save(
      () => writer.addForward({
        'name': name,
        'src': 'wan',
        'dest': dest,
        'src_dport': port,
        'dest_ip': ip,
        'dest_port': landing,
        'proto': proto,
        'target': 'DNAT',
        'enabled': '1',
      }),
      done:
          t?.portOpened(port, name, shown) ??
          'Port $port now reaches $name on $shown.',
      failed: "Couldn't save the port forward.",
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = firewallText(context);
    final devices = watchDevices();
    final custom = _preset == _Preset.custom;
    final (_, ports, proto) = _info();
    final listed = devices.isNotEmpty && !_typed;
    return KsFormPage(
      title: 'Open a port',
      subtitle: 'Let something on the internet reach one of your devices',
      action: 'Open',
      busy: busy,
      formKey: _form,
      onAction: () => _submit(devices),
      children: [
        KsChoice<_Preset>(
          label: 'For',
          value: _preset,
          options: [
            (_Preset.plex, t?.presetPlex ?? 'Plex Media Server'),
            (_Preset.minecraft, t?.presetMinecraft ?? 'Minecraft server'),
            (_Preset.web, t?.presetWeb ?? 'Website (HTTP/HTTPS)'),
            (_Preset.custom, t?.presetOther ?? 'Something else'),
          ],
          onChanged: (v) => setState(() => _preset = v),
        ),
        if (!custom) ...[
          const SizedBox(height: 12),
          Text('Opens port $ports (${_protoLabel(proto)}).'),
          if (_preset == _Preset.web)
            const KsBanner(
              'Anyone on the internet will be able to reach this web server.',
            ),
        ] else ...[
          KsField(
            label: 'Name',
            controller: _name,
            hint: 'For example Camera',
            validator: (v) =>
                (v ?? '').trim().isEmpty ? 'Give it a name.' : null,
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: KsField(
                  label: 'Outside port',
                  controller: _port,
                  onChanged: (_) => setState(() {}),
                  validator: (v) {
                    final text = (v ?? '').trim();
                    if (text.isEmpty) return 'Enter a port.';
                    return validPorts(text) ? null : _portHelp;
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: KsField(
                  label: 'Device port',
                  controller: _devicePort,
                  hint: 'Same',
                  validator: (v) {
                    final text = (v ?? '').trim();
                    return text.isEmpty || validPorts(text) ? null : _portHelp;
                  },
                ),
              ),
            ],
          ),
          KsChoice<String>(
            label: 'Kind of traffic',
            value: _proto,
            options: _protoOptions,
            onChanged: (v) => setState(() => _proto = v),
          ),
        ],
        const KsSection('To which device'),
        if (devices.isNotEmpty)
          KsChips<bool>(
            options: const [
              (false, 'A device here'),
              (true, 'Type an address'),
            ],
            selected: _typed,
            onSelected: (v) => setState(() => _typed = v),
          ),
        if (listed)
          KsChoice<String>(
            label: 'Device',
            value: devices.any((d) => d.ip == _picked)
                ? _picked!
                : devices.first.ip,
            options: [for (final d in devices) (d.ip, '${d.label} · ${d.ip}')],
            onChanged: (v) => setState(() => _picked = v),
          )
        else
          KsField(
            label: 'Device address',
            controller: _address,
            hint: '192.168.1.100',
            validator: (v) {
              final text = (v ?? '').trim();
              if (text.isEmpty) return 'Enter the device address.';
              return isIpv4(text) ? null : 'Use an address like 192.168.1.100.';
            },
          ),
        if (banner != null) KsBanner(banner!, bad: true),
      ],
    );
  }
}
