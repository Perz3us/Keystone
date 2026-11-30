// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class PasswordToggle extends StatelessWidget {
  const PasswordToggle({super.key, required this.hidden, required this.onTap});

  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: hidden ? 'Show password' : 'Hide password',
    icon: Icon(
      hidden ? LucideIcons.eye : LucideIcons.eyeOff,
      color: context.ks.mu,
    ),
    onPressed: onTap,
  );
}

class AdGuardCredentialsDialog extends ConsumerStatefulWidget {
  const AdGuardCredentialsDialog({super.key});

  static Future<bool?> show(BuildContext context) =>
      ksSheet<bool>(context, (_) => const AdGuardCredentialsDialog());

  @override
  ConsumerState<AdGuardCredentialsDialog> createState() => _CredentialsState();
}

class _CredentialsState extends ConsumerState<AdGuardCredentialsDialog> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _hidden = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _username.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter the name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final actions = ref.read(
      aghActionsProvider(ref.read(activeRouterIdProvider)).notifier,
    );
    String? failure;
    try {
      failure = await actions.signIn(AghCreds(name, _password.text));
    } catch (e) {
      failure = '$e';
    }
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Sign in to AdGuard Home', style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 4),
        Text(
          "The name and password you set in AdGuard Home, not the router's.",
          style: KeystoneType.secondary(ks.mu),
        ),
        KsField(
          key: const Key('agh_credentials_username_field'),
          label: 'Name',
          controller: _username,
          enabled: !_busy,
        ),
        KsField(
          key: const Key('agh_credentials_password_field'),
          label: 'Password',
          controller: _password,
          obscure: _hidden,
          enabled: !_busy,
          suffix: PasswordToggle(
            hidden: _hidden,
            onTap: () => setState(() => _hidden = !_hidden),
          ),
        ),
        if (_error != null) KsBanner(_error!, bad: true),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('agh_credentials_submit_button'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Signing in…' : 'Sign in'),
        ),
      ],
    );
  }
}
