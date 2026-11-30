// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

typedef NewCommand = ({String name, String command});

class SaveCommandDialog extends StatefulWidget {
  const SaveCommandDialog({super.key, required this.initialCommand});

  final String initialCommand;

  static Future<NewCommand?> show(
    BuildContext context, {
    required String initialCommand,
  }) => ksSheet<NewCommand>(
    context,
    (_) => SaveCommandDialog(initialCommand: initialCommand),
  );

  @override
  State<SaveCommandDialog> createState() => _SaveCommandDialogState();
}

class _SaveCommandDialogState extends State<SaveCommandDialog> {
  late final _fields = (
    name: TextEditingController(),
    command: TextEditingController(text: widget.initialCommand),
  );

  @override
  void dispose() {
    _fields.name.dispose();
    _fields.command.dispose();
    super.dispose();
  }

  NewCommand? get _filled {
    final name = _fields.name.text.trim();
    final command = _fields.command.text.trim();
    if (name.isEmpty || command.isEmpty) return null;
    return (name: name, command: command);
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Save a command', style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 12),
        KsField(
          label: 'Name',
          hint: 'For example Check uptime',
          controller: _fields.name,
        ),
        KsField(
          label: 'Command',
          hint: 'uptime',
          help: "Don't save passwords in a command.",
          maxLines: 3,
          controller: _fields.command,
        ),
        ListenableBuilder(
          listenable: Listenable.merge([_fields.name, _fields.command]),
          builder: (context, _) {
            final ready = _filled;
            return FilledButton(
              onPressed: ready == null
                  ? null
                  : () => Navigator.of(context).pop(ready),
              child: const Text('Save'),
            );
          },
        ),
      ],
    );
  }
}
