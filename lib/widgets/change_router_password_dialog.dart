// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/router_password.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/widgets/password_strength_meter.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class ChangeRouterPasswordDialog extends StatefulWidget {
  const ChangeRouterPasswordDialog({super.key, this.updater});

  final PasswordUpdater? updater;

  static Future<bool?> show(BuildContext context) =>
      Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const ChangeRouterPasswordDialog(),
        ),
      );

  @override
  State<ChangeRouterPasswordDialog> createState() => _PasswordPageState();
}

class _PasswordPageState extends State<ChangeRouterPasswordDialog> {
  final _now = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();
  var _visible = false;
  var _shortOk = false;
  var _step = PasswordStep.idle;
  String? _error;
  var _retrying = false;

  late final PasswordUpdater _updater =
      widget.updater ?? PasswordUpdater(ProviderScope.containerOf(context));

  List<TextEditingController> get _boxes => [_now, _next, _again];

  @override
  void initState() {
    super.initState();
    for (final b in _boxes) {
      b.addListener(_redraw);
    }
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    for (final b in _boxes) {
      b
        ..removeListener(_redraw)
        ..clear()
        ..dispose();
    }
    super.dispose();
  }

  bool get _busy => _step.busy;

  bool get _short => _next.text.isNotEmpty && _next.text.length < 8;

  String? get _mismatch {
    final next = _next.text;
    if (_now.text.isEmpty || next.isEmpty) return null;
    if (next == _now.text) return "That's the password you have now.";
    if (_again.text.isNotEmpty && _again.text != next) {
      return "The two new passwords don't match.";
    }
    return null;
  }

  bool get _ready =>
      !_busy &&
      !_step.settled &&
      _now.text.isNotEmpty &&
      _next.text.isNotEmpty &&
      _again.text == _next.text &&
      _mismatch == null &&
      (_shortOk || !_short);

  Future<void> _change() async {
    final sure = await ksConfirm(
      context,
      title: 'Change the router password?',
      body:
          'Everyone signed in to the router is signed out. If you forget '
          'the new password, only a factory reset gets you back in.',
      action: 'Change it',
      danger: true,
    );
    if (!sure || !mounted) return;
    setState(() {
      _step = PasswordStep.checking;
      _error = null;
    });
    final result = await _updater.apply(
      current: _now.text,
      next: _next.text,
      onStep: (s) {
        if (mounted) setState(() => _step = s);
      },
    );
    if (!mounted) return;
    if (result.step == PasswordStep.done) {
      ksSay(context, 'Password changed.');
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _step = result.step.settled ? result.step : PasswordStep.failed;
      _error = result.message;
    });
  }

  Future<void> _saveAgain() async {
    final router = ProviderScope.containerOf(
      context,
    ).read(routersProvider).valueOrNull?.selected;
    if (router == null) return;
    setState(() => _retrying = true);
    final saved = await _updater.store(router, _next.text);
    if (!mounted) return;
    setState(() => _retrying = false);
    if (!saved) {
      ksSay(context, "It still couldn't be saved. Write the password down.");
      return;
    }
    ksSay(context, 'Password changed and saved.');
    Navigator.of(context).pop(true);
  }

  String get _progressText => switch (_step) {
    PasswordStep.sending => 'Changing it on the router…',
    PasswordStep.signingIn => 'Signing in with the new one…',
    PasswordStep.verifying => 'Checking it works…',
    PasswordStep.storing => 'Saving it on this phone…',
    _ => 'Working…',
  };

  List<Widget> _form(KeystoneColors ks) {
    final eye = IconButton(
      tooltip: _visible ? 'Hide passwords' : 'Show passwords',
      icon: Icon(_visible ? LucideIcons.eyeOff : LucideIcons.eye, color: ks.mu),
      onPressed: () => setState(() => _visible = !_visible),
    );
    KsField box(
      String label,
      TextEditingController c, {
      Widget? suffix,
      String? help,
    }) => KsField(
      label: label,
      controller: c,
      obscure: !_visible,
      enabled: !_busy,
      suffix: suffix,
      help: help,
    );
    final mismatch = _mismatch;
    return [
      box('Current password', _now, suffix: eye),
      box('New password', _next, help: '8 characters or more'),
      StrengthBar(password: _next.text),
      box('New password again', _again),
      if (mismatch != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(mismatch, style: KeystoneType.secondary(ks.bad)),
        ),
      if (_short)
        KsSwitchRow(
          title: 'Use a short password anyway',
          subtitle: 'Shorter than 8 is easy to guess',
          value: _shortOk,
          onChanged: _busy ? null : (v) => setState(() => _shortOk = v),
        ),
      if (_busy)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_progressText, style: KeystoneType.body(ks.mu)),
        ),
      if (_step == PasswordStep.failed)
        KsBanner(_error ?? "The router didn't change the password.", bad: true),
    ];
  }

  List<Widget> _unsure(KeystoneColors ks) => [
    const KsBanner(
      "Keystone can't tell whether the password changed: the router "
      'stopped answering halfway.',
      bad: true,
    ),
    Text(
      'Sign out, then sign in with the new password. If that '
      "doesn't work, use the old one.",
      style: KeystoneType.body(ks.tx2),
    ),
    const SizedBox(height: 16),
    FilledButton(
      onPressed: () => Navigator.of(context).pop(false),
      child: const Text('OK'),
    ),
  ];

  List<Widget> _unsaved(KeystoneColors ks) => [
    const KsBanner(
      'The password changed on the router, but this phone '
      "couldn't save it. Write it down now.",
    ),
    if (_error != null) Text(_error!, style: KeystoneType.secondary(ks.mu)),
    const SizedBox(height: 16),
    FilledButton(
      onPressed: _retrying ? null : _saveAgain,
      child: Text(_retrying ? 'Saving…' : 'Try saving it again'),
    ),
    TextButton(
      onPressed: () => Navigator.of(context).pop(true),
      child: const Text("I've written it down"),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final body = switch (_step) {
      PasswordStep.unsure => _unsure(ks),
      PasswordStep.notStored => _unsaved(ks),
      _ => _form(ks),
    };
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: ks.bg,
        appBar: AppBar(
          backgroundColor: ks.bg,
          surfaceTintColor: Colors.transparent,
          foregroundColor: ks.tx,
          actions: [
            if (!_step.settled)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton(
                  onPressed: _ready ? _change : null,
                  child: _busy ? const KsSpinner() : const Text('Change'),
                ),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
            children: [
              const KsTitle(
                'Router password',
                subtitle: 'The one you sign in to the router with',
              ),
              ...body,
            ],
          ),
        ),
      ),
    );
  }
}
