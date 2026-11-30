// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/utils/internet_link.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import '../services_models.dart';
import '../services_writer.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

List<Map<String, Object?>> linksOf(NetworkData? net) => [
  for (final i in net?.interfaces ?? const <NetInterface>[])
    if (i.name != null)
      {
        'interface': i.name,
        'device': ?i.device,
        if (i.wan == true)
          'route': [
            {'target': '0.0.0.0', 'mask': 0},
          ],
      },
];

enum _Field {
  lookupHost,
  domain,
  username,
  password,
  updateUrl,
  ipUrl,
  checkInterval,
}

class DdnsEditDialog extends StatefulWidget {
  final DdnsName? editing;
  final String newName;
  final List<Object?> links;
  final Future<String?> Function()? readPassword;
  final Future<bool> Function(DdnsName name, bool keepPassword) onSave;
  final Future<DdnsTest> Function(DdnsName name) onTest;

  const DdnsEditDialog({
    super.key,
    this.editing,
    this.newName = 'myddns_ipv4',
    this.links = const [],
    this.readPassword,
    required this.onSave,
    required this.onTest,
  });

  @override
  State<DdnsEditDialog> createState() => DdnsEditDialogState();
}

class DdnsEditDialogState extends State<DdnsEditDialog> {
  final _form = GlobalKey<FormState>();
  final _text = {for (final f in _Field.values) f: TextEditingController()};

  late String _serviceId;
  late String _interface;
  late String _ipSource;
  late String _checkUnit;
  late bool _enabled;
  late bool _useHttps;
  String _readPassword = '';
  bool _typedPassword = false;
  bool _hidePassword = true;
  bool _saving = false;
  bool _testing = false;
  DdnsTest? _testOutcome;

  TextEditingController _c(_Field f) => _text[f]!;

  String _value(_Field f) => _c(f).text.trim();

  static Map<_Field, String> _savedText(DdnsName? n) => {
    _Field.lookupHost: n?.lookupHost ?? '',
    _Field.domain: n?.domain ?? '',
    _Field.username: n?.username ?? '',
    _Field.updateUrl: n?.updateUrl ?? '',
    _Field.ipUrl: n?.ipUrl ?? '',
    _Field.checkInterval: '${n?.checkInterval ?? 10}',
  };

  (String, String, String, String, bool, bool) get _choices =>
      (_serviceId, _interface, _ipSource, _checkUnit, _enabled, _useHttps);

  @override
  void initState() {
    super.initState();
    final current = widget.editing;
    _savedText(current).forEach((f, v) => _c(f).text = v);
    if (_c(_Field.ipUrl).text.isEmpty) {
      _c(_Field.ipUrl).text = 'https://ipv4.icanhazip.com';
    }
    _serviceId = current?.service ?? ddnsServices.first.id;

    final names = _links.map((l) => '${l['interface']}').toSet();
    final saved = current?.interface;
    _interface = saved != null && (names.isEmpty || names.contains(saved))
        ? saved
        : internetInterface(_links)?['interface']?.toString() ?? saved ?? 'wan';
    _ipSource = current?.ipSource ?? 'web';
    _checkUnit = current?.checkUnit ?? 'minutes';
    _enabled = current?.enabled ?? true;
    _useHttps = current?.https ?? true;
    final read = widget.readPassword;
    if (read != null) unawaited(_loadPassword(read));
  }

  Future<void> _loadPassword(Future<String?> Function() read) async {
    String? value;
    try {
      value = await read();
    } catch (_) {}
    if (!mounted || value == null || value == '__set__') return;
    setState(() {
      _readPassword = value!;
      if (!_typedPassword) _c(_Field.password).text = value;
    });
  }

  bool get _keepPassword => _value(_Field.password) == _readPassword;

  bool get _isDirty {
    final current = widget.editing;
    if (current == null || !_keepPassword) return true;
    final saved = _savedText(current);
    if (saved.keys.any((f) => _value(f) != saved[f])) return true;
    return _choices !=
        (
          current.service,
          current.interface,
          current.ipSource,
          current.checkUnit,
          current.enabled,
          current.https,
        );
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Iterable<Map> get _links => widget.links.whereType<Map>().where(
    (l) => l['interface'] != null && l['interface'] != 'loopback',
  );

  String _linkLabel(String name) {
    if (name == internetInterface(_links)?['interface']) return 'Internet';
    return switch (name) {
      'wan' => 'Internet',
      'wan6' => 'Internet (IPv6)',
      'lan' => 'Home network',
      _ => name,
    };
  }

  DdnsService get _service => ddnsServices.firstWhere(
    (p) => p.id == _serviceId,
    orElse: () => ddnsServices.last,
  );

  DdnsName _draft() {
    final old = widget.editing;
    return DdnsName(
      name: old?.name ?? widget.newName,
      enabled: _enabled,
      service: _serviceId,
      lookupHost: _value(_Field.lookupHost),
      domain: _value(_Field.domain),
      username: _value(_Field.username),
      password: _value(_Field.password),
      interface: _interface,
      ipSource: _ipSource,
      ipNetwork: _ipSource == 'network'
          ? _interface
          : old?.ipNetwork ?? _interface,
      ipInterface:
          _links
              .where((l) => l['interface'] == _interface)
              .map(linkDevice)
              .nonNulls
              .firstOrNull ??
          old?.ipInterface ??
          '',
      ipUrl: _value(_Field.ipUrl),
      updateUrl: _value(_Field.updateUrl),
      updateScript: old?.updateScript ?? '',
      https: _useHttps,
      checkInterval: int.tryParse(_c(_Field.checkInterval).text) ?? 10,
      checkUnit: _checkUnit,
      forceInterval: old?.forceInterval ?? 24,
      forceUnit: old?.forceUnit ?? 'hours',
    );
  }

  Future<void> _testConnection() async {
    setState(() {
      _testing = true;
      _testOutcome = null;
    });
    final outcome = await widget.onTest(_draft());
    if (mounted) {
      setState(() {
        _testing = false;
        _testOutcome = outcome;
      });
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final keep = widget.editing != null && _keepPassword;
    final ok = await widget.onSave(_draft(), keep);
    if (mounted) {
      setState(() => _saving = false);
      if (ok) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final preset = _service;
    final isEdit = widget.editing != null;
    final busy = _saving || _testing;
    final test = _testOutcome;
    const urls = [
      ('https://ipv4.icanhazip.com', 'icanhazip'),
      ('https://api.ipify.org', 'ipify'),
      ('http://checkip.dyndns.com', 'DynDNS'),
      ('http://checkipv6.dyndns.com', 'DynDNS IPv6'),
    ];

    return KsFormPage(
      title: isEdit ? 'Change the name' : 'Add a name',
      subtitle: 'A web address that follows this router',
      action: 'Save',
      busy: _saving,
      formKey: _form,
      onAction: busy || (isEdit && !_isDirty) ? null : _save,
      children: [
        KsChoice<String>(
          label: 'Name service',
          value: _serviceId,
          options: [
            for (final p in ddnsServices) (p.id, p.label),
            if (!ddnsServices.any((p) => p.id == _serviceId))
              (_serviceId, _serviceId),
          ],
          onChanged: (v) => setState(() => _serviceId = v),
        ),
        KsField(
          label: 'Your web address',
          controller: _c(_Field.lookupHost),
          hint: preset.host,
          onChanged: (_) => setState(() {}),
          validator: (v) => (v ?? '').trim().isEmpty
              ? 'Enter the address to keep up to date.'
              : null,
        ),
        KsField(
          label: 'Domain at the service',
          controller: _c(_Field.domain),
          hint: preset.domain,
          onChanged: (_) => setState(() {}),
        ),
        KsField(
          label: 'User name or ID',
          controller: _c(_Field.username),
          hint: preset.user,
          onChanged: (_) => setState(() {}),
        ),
        KsField(
          label: 'Password or token',
          controller: _c(_Field.password),
          hint: preset.password,
          obscure: _hidePassword,
          onChanged: (_) => setState(() => _typedPassword = true),
          suffix: IconButton(
            tooltip: _hidePassword ? 'Show' : 'Hide',
            icon: Icon(
              _hidePassword ? LucideIcons.eye : LucideIcons.eyeOff,
              color: ks.mu,
            ),
            onPressed: () => setState(() => _hidePassword = !_hidePassword),
          ),
        ),
        if (preset.custom)
          KsField(
            label: 'Update link',
            controller: _c(_Field.updateUrl),
            hint: 'https://…/update?host=[DOMAIN]&ip=[IP]',
            help: '[USERNAME], [PASSWORD], [DOMAIN] and [IP] are filled in',
            onChanged: (_) => setState(() {}),
          ),
        KsSwitchRow(
          title: 'On',
          subtitle: 'Keep this name up to date',
          value: _enabled,
          onChanged: (v) => setState(() => _enabled = v),
        ),
        const KsSection('How it finds your address'),
        KsChoice<String>(
          label: 'Look it up',
          value: _ipSource,
          options: const [
            ('web', 'Ask a website (works behind the mobile network)'),
            ('network', 'From a router connection'),
            ('interface', 'From a network device'),
          ],
          onChanged: (v) => setState(() => _ipSource = v),
        ),
        if (_ipSource == 'web') ...[
          KsField(
            label: 'Website that tells it',
            controller: _c(_Field.ipUrl),
            hint: 'https://ipv4.icanhazip.com',
            onChanged: (_) => setState(() {}),
            validator: (v) => _ipSource == 'web' && (v ?? '').trim().isEmpty
                ? 'Enter a website.'
                : null,
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (u, l) in urls)
                ChoiceChip(
                  label: Text(l),
                  selected: _value(_Field.ipUrl) == u,
                  onSelected: (_) => setState(() => _c(_Field.ipUrl).text = u),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ] else
          KsChoice<String>(
            label: 'Connection',
            value: _interface,
            options: [
              for (final n in {
                ...(_links.isEmpty
                    ? const ['wan', 'wan6', 'lan']
                    : _links.map((l) => '${l['interface']}')),
                _interface,
              })
                (n, _linkLabel(n)),
            ],
            onChanged: (v) => setState(() => _interface = v),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: KsField(
                label: 'Check every',
                controller: _c(_Field.checkInterval),
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: KsChoice<String>(
                label: ' ',
                value: _checkUnit,
                options: const [
                  ('minutes', 'minutes'),
                  ('hours', 'hours'),
                  ('days', 'days'),
                ],
                onChanged: (v) => setState(() => _checkUnit = v),
              ),
            ),
          ],
        ),
        KsSwitchRow(
          title: 'Send it securely (HTTPS)',
          value: _useHttps,
          onChanged: (v) => setState(() => _useHttps = v),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: busy ? null : _testConnection,
          child: Text(_testing ? 'Trying it…' : 'Try it now'),
        ),
        if (test != null) ...[
          const SizedBox(height: 12),
          KsBanner(test.words, bad: !test.good),
          if (test.output.trim().isNotEmpty)
            SelectableText(
              test.output.trim(),
              style: KeystoneType.address(ks.tx2),
            ),
        ],
      ],
    );
  }
}
