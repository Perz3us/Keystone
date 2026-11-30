// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/adguard_profile.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_credentials_dialog.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

typedef _Address = ({String host, int? port, bool? https});

_Address _clean(String input) {
  var text = input.trim();
  bool? https;
  if (text.startsWith('https://')) {
    https = true;
    text = text.substring(8);
  } else if (text.startsWith('http://')) {
    https = false;
    text = text.substring(7);
  }
  final slash = text.indexOf('/');
  if (slash != -1) text = text.substring(0, slash);
  text = text.trim();
  int? portIn(String digits) {
    final number = int.tryParse(digits);
    return number != null && number >= 1 && number <= 65535 ? number : null;
  }

  final close = text.indexOf(']');
  if (text.startsWith('[') && close != -1) {
    final rest = text.substring(close + 1);
    return (
      host: text.substring(1, close).trim(),
      port: rest.startsWith(':') ? portIn(rest.substring(1)) : null,
      https: https,
    );
  }
  final colon = text.indexOf(':');
  final port = ':'.allMatches(text).length == 1
      ? portIn(text.substring(colon + 1))
      : null;
  return (
    host: (port == null ? text : text.substring(0, colon)).trim(),
    port: port,
    https: https,
  );
}

bool _validHost(String host) {
  if (host.isEmpty) return false;
  if (RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(host)) {
    return host.split('.').every((part) => int.parse(part) <= 255);
  }
  final bare = host.replaceAll('[', '').replaceAll(']', '');
  if (bare.contains(':')) return RegExp(r'^[0-9a-fA-F:]+$').hasMatch(bare);
  return RegExp(
    r'^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)*[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$',
  ).hasMatch(host);
}

class AdGuardProfileDialog extends ConsumerStatefulWidget {
  const AdGuardProfileDialog({super.key, this.profile});

  final AghServer? profile;

  static Future<AghServer?> show(BuildContext context, {AghServer? profile}) =>
      ksFormRoute<AghServer>(context, AdGuardProfileDialog(profile: profile));

  @override
  ConsumerState<AdGuardProfileDialog> createState() => _ProfileFormState();
}

class _ProfileFormState extends ConsumerState<AdGuardProfileDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.profile?.label);
  late final _host = TextEditingController(text: widget.profile?.address);
  late final _port = TextEditingController(
    text: '${widget.profile?.port ?? 3000}',
  );
  final _user = TextEditingController();
  final _pass = TextEditingController();
  late bool _https = widget.profile?.secure ?? false;
  bool _hidden = true;
  bool _checking = false;
  bool _saving = false;
  AghCheck? _result;
  bool _typedSignIn = false;

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  AghCreds? get _creds {
    final user = _user.text.trim();
    return user.isEmpty && _pass.text.isEmpty
        ? null
        : AghCreds(user, _pass.text);
  }

  bool _prepare() {
    final address = _clean(_host.text);
    _host.text = address.host;
    if (address.port != null) _port.text = '${address.port}';
    if (address.https != null) setState(() => _https = address.https!);
    return _form.currentState!.validate();
  }

  AghServer get _profile => AghServer.remote(
    id: widget.profile?.id,
    label: _name.text.trim(),
    address: _host.text.trim(),
    port: int.parse(_port.text.trim()),
    secure: _https,
  );

  Future<void> _check() async {
    if (!_prepare()) return;
    final creds = _creds;
    setState(() {
      _checking = true;
      _result = null;
    });
    AghCheck result;
    try {
      result = await ref
          .read(aghProfilesProvider(ref.read(activeRouterIdProvider)).notifier)
          .testConnection(_profile, creds: creds);
    } catch (_) {
      result = AghCheck.failed;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _result = result;
      _typedSignIn = creds != null;
    });
  }

  Future<void> _save() async {
    if (!_prepare()) return;
    setState(() => _saving = true);
    final profile = _profile;
    try {
      await ref
          .read(aghProfilesProvider(ref.read(activeRouterIdProvider)).notifier)
          .save(profile, creds: _creds);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ksSay(context, "Couldn't save it. Try again.");
      return;
    }
    if (mounted) Navigator.of(context).pop(profile);
  }

  String _said(AghCheck result) => switch (result) {
    AghCheck.works => 'It answers, and the sign-in works.',
    AghCheck.auth =>
      _typedSignIn
          ? 'The sign-in was refused. Check the username and password.'
          : 'It needs a name and password.',
    AghCheck.unreachable =>
      'No answer. Check the address, the port and that the device is on.',
    AghCheck.notAdGuard =>
      "Something answers there, but it isn't AdGuard Home.",
    AghCheck.failed => "The check didn't work. Try again.",
  };

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final result = _result;
    final works = result == AghCheck.works;
    return KsFormPage(
      title: widget.profile == null
          ? 'AdGuard Home on another device'
          : 'Edit this AdGuard Home',
      subtitle: 'For one that runs on a Raspberry Pi, a NAS or a computer',
      action: 'Save',
      actionKey: const Key('agh_save_profile_button'),
      busy: _saving,
      onAction: _checking ? null : _save,
      formKey: _form,
      children: [
        KsField(
          key: const Key('agh_profile_name_field'),
          label: 'Name',
          controller: _name,
          hint: 'Raspberry Pi',
          validator: (v) =>
              v == null || v.trim().isEmpty ? 'Please enter a name' : null,
        ),
        KsField(
          key: const Key('agh_profile_host_field'),
          label: 'Address',
          controller: _host,
          hint: '192.168.1.129',
          keyboardType: TextInputType.url,
          validator: (v) {
            final host = v?.trim() ?? '';
            if (host.isEmpty) return 'Host is required';
            return _validHost(host)
                ? null
                : 'Enter a valid IP address or hostname';
          },
        ),
        KsField(
          key: const Key('agh_profile_port_field'),
          label: 'Port',
          controller: _port,
          hint: '3000',
          keyboardType: TextInputType.number,
          validator: (v) {
            final port = int.tryParse(v?.trim() ?? '');
            return port == null || port < 1 || port > 65535
                ? 'A number from 1 to 65535'
                : null;
          },
        ),
        const SizedBox(height: 8),
        KsSwitchRow(
          key: const Key('agh_profile_https_switch'),
          title: 'Use HTTPS',
          value: _https,
          onChanged: (on) => setState(() => _https = on),
        ),
        const KsSection('Sign-in, if it has one'),
        KsField(
          key: const Key('agh_profile_username_field'),
          label: 'Name',
          controller: _user,
        ),
        KsField(
          key: const Key('agh_profile_password_field'),
          label: 'Password',
          controller: _pass,
          obscure: _hidden,
          suffix: PasswordToggle(
            hidden: _hidden,
            onTap: () => setState(() => _hidden = !_hidden),
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          key: const Key('agh_test_connection_button'),
          onPressed: _checking ? null : _check,
          child: Text(_checking ? 'Checking…' : 'Check it works'),
        ),
        if (result != null)
          Padding(
            key: const Key('agh_test_status_indicator'),
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                KsDot(works ? ks.ok : (_typedSignIn ? ks.bad : ks.warn)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _said(result),
                    style: KeystoneType.secondary(works ? ks.tx2 : ks.warnTx),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
