// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

class AdGuardCustomRulesDialog extends ConsumerStatefulWidget {
  const AdGuardCustomRulesDialog({super.key, required this.rules});

  final List<String> rules;

  static Future<bool?> show(BuildContext context, List<String> rules) =>
      ksFormRoute<bool>(context, AdGuardCustomRulesDialog(rules: rules));

  @override
  ConsumerState<AdGuardCustomRulesDialog> createState() => _RulesState();
}

class _RulesState extends ConsumerState<AdGuardCustomRulesDialog> {
  late final _text = TextEditingController(text: widget.rules.join('\n'))
    ..addListener(() => setState(() {}));
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  int get _count => _text.text
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('!'))
      .length;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final id = ref.read(activeRouterIdProvider);
    final saved = await ref
        .read(aghActionsProvider(id).notifier)
        .saveRules(_text.text.split('\n'));
    if (!mounted) return;
    if (saved) {
      ksSay(context, 'Your rules are saved.');
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error =
            ref.read(aghActionsProvider(id)).listError ??
            "AdGuard Home didn't save them. Try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return KsFormPage(
      key: const Key('agh_custom_rules_dialog'),
      title: 'Your own rules',
      subtitle: '$_count rules. One per line.',
      action: 'Save',
      actionKey: const Key('agh_custom_rules_save_button'),
      busy: _saving,
      onAction: _save,
      children: [
        if (_error != null)
          KsBanner(
            _error!,
            bad: true,
            key: const Key('agh_custom_rules_error_banner'),
          ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('agh_custom_rules_text_field'),
          controller: _text,
          enabled: !_saving,
          minLines: 10,
          maxLines: null,
          style: KeystoneType.address(ks.tx).copyWith(fontSize: 14),
          decoration: ksInput(
            context,
            hint: '||ads.example.com^\n@@||allowed.com^',
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '||site.com^ blocks a site and everything under it.\n'
          '@@||site.com^ always lets a site through.\n'
          'A line that starts with ! is a note.',
          style: KeystoneType.secondary(ks.mu),
        ),
      ],
    );
  }
}
