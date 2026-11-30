// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

bool looksLikeCapsLock(String text) {
  final letters = text.replaceAll(RegExp('[^A-Za-z]'), '');
  return letters.length >= 3 && letters == letters.toUpperCase();
}

Future<void> showPasswordSheet(
  BuildContext context, {
  required String user,
  required Future<bool> Function(String password) onSubmit,
  required VoidCallback onChangeUser,
  required VoidCallback onShowReset,
}) => ksSheet<void>(
  context,
  (_) => _PasswordForm(
    user: user,
    onSubmit: onSubmit,
    onChangeUser: onChangeUser,
    onShowReset: onShowReset,
  ),
);

class _PasswordForm extends StatefulWidget {
  const _PasswordForm({
    required this.user,
    required this.onSubmit,
    required this.onChangeUser,
    required this.onShowReset,
  });

  final String user;
  final Future<bool> Function(String password) onSubmit;
  final VoidCallback onChangeUser;
  final VoidCallback onShowReset;

  @override
  State<_PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<_PasswordForm> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _hidden = true;
  bool _busy = false;
  int _misses = 0;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _busy = true);
    final accepted = await widget.onSubmit(_text.text);
    if (!mounted) return;
    if (accepted) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = false;
      _misses++;
    });
    _focus.requestFocus();
  }

  void _leaveThen(VoidCallback next) {
    Navigator.pop(context);
    next();
  }

  InputDecoration _decoration(KeystoneColors ks) {
    final base = ksInput(context).copyWith(
      suffixIcon: IconButton(
        tooltip: _hidden ? 'Show password' : 'Hide password',
        icon: Icon(_hidden ? LucideIcons.eye : LucideIcons.eyeOff),
        onPressed: () => setState(() => _hidden = !_hidden),
      ),
    );
    if (_misses == 0) return base;
    final red = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: ks.bad, width: 2),
    );
    return base.copyWith(enabledBorder: red, focusedBorder: red);
  }

  Widget _link(KeystoneColors ks, String label, VoidCallback onTap) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40, minWidth: 40),
      child: Align(
        widthFactor: 1,
        child: Text(
          label,
          style: KeystoneType.secondary(
            ks.ac,
          ).copyWith(decoration: TextDecoration.underline),
        ),
      ),
    ),
  );

  Widget _missNote(KeystoneColors ks) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: "That password didn't work. ",
                style: TextStyle(color: ks.bad, fontWeight: FontWeight.w500),
              ),
              const TextSpan(text: 'What you typed is kept.'),
            ],
          ),
          style: KeystoneType.secondary(ks.tx2),
        ),
        if (_misses > 1)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Still stuck? ', style: KeystoneType.secondary(ks.tx2)),
              _link(
                ks,
                'How to reset it',
                () => _leaveThen(widget.onShowReset),
              ),
            ],
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Router password',
                  style: KeystoneType.sheetTitle(ks.tx),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(LucideIcons.x),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          if (_misses == 0)
            Text(
              'The one you use for LuCI in a browser.',
              style: KeystoneType.secondary(ks.tx2),
            ),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            focusNode: _focus,
            autofocus: true,
            obscureText: _hidden,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _submit(),
            style: KeystoneType.body(ks.tx),
            decoration: _decoration(ks),
          ),
          if (_misses == 0 && looksLikeCapsLock(_text.text))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Typing in capitals. Is Caps Lock on?',
                style: KeystoneType.caption(ks.warnTx),
              ),
            ),
          if (_misses > 0) _missNote(ks),
          const SizedBox(height: 12),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text.rich(
                TextSpan(
                  text: 'As ',
                  children: [
                    TextSpan(
                      text: widget.user,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                style: KeystoneType.secondary(ks.tx2),
              ),
              _link(ks, 'Change', () => _leaveThen(widget.onChangeUser)),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Sign in'),
            ),
          ),
        ],
      ),
    );
  }
}
