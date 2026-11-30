// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import '../saved_commands.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class SavedCommandsSheet extends StatelessWidget {
  final List<SavedCommand> commands;
  final ValueChanged<SavedCommand> onRun;
  final ValueChanged<SavedCommand> onDelete;
  final VoidCallback? onAdd;
  final VoidCallback? onImport;

  const SavedCommandsSheet({
    super.key,
    required this.commands,
    required this.onRun,
    required this.onDelete,
    this.onAdd,
    this.onImport,
  });

  static Future<void> show(
    BuildContext context, {
    required List<SavedCommand> commands,
    required ValueChanged<SavedCommand> onRun,
    required ValueChanged<SavedCommand> onDelete,
    VoidCallback? onAdd,
    VoidCallback? onImport,
  }) => ksSheet<void>(
    context,
    (_) => SavedCommandsSheet(
      commands: commands,
      onRun: onRun,
      onDelete: onDelete,
      onAdd: onAdd,
      onImport: onImport,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    void then(VoidCallback f) {
      Navigator.of(context).pop();
      f();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Saved commands',
                style: KeystoneType.sheetTitle(ks.tx),
              ),
            ),
            Text(
              '${commands.length} of 50',
              style: KeystoneType.caption(ks.mu),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (commands.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'None yet. Type a command, then save it here to run it again '
              'with one tap.',
              style: KeystoneType.body(ks.mu),
            ),
          )
        else
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in commands)
                  KsRow(
                    title: c.name,
                    subtitle: c.command,
                    chevron: false,
                    onTap: () => then(() => onRun(c)),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: Icon(LucideIcons.x, color: ks.mu),
                      onPressed: () async {
                        final ok = await ksConfirm(
                          context,
                          title: 'Remove "${c.name}"?',
                          body: c.command,
                          action: 'Remove',
                          danger: true,
                        );
                        if (ok) onDelete(c);
                      },
                    ),
                  ),
              ],
            ),
          ),
        if (onAdd != null)
          KsRow(
            title: 'Save a command',
            leading: Icon(LucideIcons.plus, color: ks.mu),
            onTap: () => then(onAdd!),
          ),
        if (onImport != null)
          KsRow(
            title: 'Bring in commands from a file',
            leading: Icon(LucideIcons.download, color: ks.mu),
            onTap: () => then(onImport!),
          ),
      ],
    );
  }
}
