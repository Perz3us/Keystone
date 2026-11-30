// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_router.dart';
import 'package:keystone/utils/os_platform_integration.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

List<String> pathsOf(String text) => [
  for (final raw in text.split('\n'))
    if (raw.trim() case final line
        when line.isNotEmpty && !line.startsWith('#'))
      line,
];

class PreservedBackupFilesSheet extends StatefulWidget {
  const PreservedBackupFilesSheet({
    super.key,
    required this.keep,
    required this.conf,
    required this.writer,
  });

  final String keep;
  final String conf;
  final BackupWriter writer;

  static Future<void> show(
    BuildContext context, {
    required String keep,
    required String conf,
    required BackupWriter writer,
  }) => ksFormRoute<void>(
    context,
    PreservedBackupFilesSheet(keep: keep, conf: conf, writer: writer),
  );

  @override
  State<PreservedBackupFilesSheet> createState() =>
      _PreservedBackupFilesSheetState();
}

class _PreservedBackupFilesSheetState extends State<PreservedBackupFilesSheet> {
  late List<String> _kept = pathsOf(widget.keep);
  late List<String> _extra = pathsOf(widget.conf);
  late String _savedText = widget.conf;
  late List<String> _savedList = List.of(_extra);
  late final TextEditingController _text = TextEditingController(
    text: widget.conf,
  );
  final TextEditingController _add = TextEditingController();
  int _tab = 0;
  bool _asText = false;
  bool _saving = false;
  bool _refreshing = false;
  String _query = '';

  bool get _unsaved {
    if (_saving) return false;
    return _asText
        ? _text.text.trim() != _savedText.trim()
        : !listEquals(_extra, _savedList);
  }

  @override
  void dispose() {
    _text.dispose();
    _add.dispose();
    super.dispose();
  }

  void _say(String text) => ksSay(context, text);

  Future<bool> _leaveOk() => ksConfirm(
    context,
    title: 'Leave without saving?',
    body: 'Your changes to the extra files are lost.',
    action: 'Leave',
    danger: true,
  );

  void _setList(List<String> paths) {
    setState(() {
      _extra = paths;
      _text.text = paths.join('\n');
    });
  }

  void _addPath() {
    final path = _add.text.trim();
    if (path.isEmpty) return;
    if (!path.startsWith('/')) {
      _say(
        'Use a full path that starts with /, for example /etc/cloudflared/config.yml',
      );
      return;
    }
    if (_extra.contains(path)) {
      _say('Path is already included in /etc/sysupgrade.conf');
      return;
    }
    _setList([..._extra, path]);
    _add.clear();
    _say('Added path to list. Remember to tap "Save to Router".');
  }

  void _removePath(String path) {
    _setList([..._extra]..remove(path));
    _say('Removed "$path". Tap "Save to Router" to apply.');
  }

  Future<void> _refresh() async {
    if (_unsaved && !await _leaveOk()) return;
    unawaited(buzz(Buzz.light));
    setState(() => _refreshing = true);
    try {
      final (keep, conf) = await widget.writer.keepAndConf();
      if (!mounted) return;
      setState(() {
        _kept = pathsOf(keep);
        _extra = pathsOf(conf);
        _savedText = conf;
        _savedList = List.of(_extra);
        _text.text = conf;
      });
      _say('Refreshed preserved backup files from router.');
    } catch (_) {
      if (mounted) _say("Couldn't load the list.");
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _save() async {
    unawaited(buzz(Buzz.medium));
    final content = _asText
        ? _text.text.trim()
        : [
            '## Keep custom files across sysupgrade updates',
            ..._extra,
          ].join('\n');
    setState(() => _saving = true);
    try {
      final ok = await widget.writer.saveConf(content);
      if (!mounted) return;
      if (!ok) {
        _say("Couldn't save the list to the router.");
        return;
      }
      final keep = await widget.writer.keepList().catchError((Object _) => '');
      if (!mounted) return;
      setState(() {
        _savedText = content;
        _savedList = pathsOf(content);
        if (_asText) _extra = List.of(_savedList);
        if (pathsOf(keep).isNotEmpty) _kept = pathsOf(keep);
      });
      _say('Saved /etc/sysupgrade.conf to router!');
    } catch (_) {
      if (mounted) _say('Error saving configuration');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final unsaved = _unsaved;
    return PopScope(
      canPop: !_saving && !unsaved,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _saving) return;
        if (await _leaveOk() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: ks.bg,
        appBar: AppBar(
          backgroundColor: ks.bg,
          surfaceTintColor: Colors.transparent,
          foregroundColor: ks.tx,
          actions: [
            IconButton(
              tooltip: 'Read it again from the router',
              icon: Icon(LucideIcons.refreshCw, color: ks.mu),
              onPressed: _refreshing ? null : _refresh,
            ),
            if (_tab == 1)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton(
                  onPressed: unsaved && !_saving ? _save : null,
                  child: Text(_saving ? 'Saving…' : 'Save'),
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
                'What a backup keeps',
                subtitle:
                    'These files survive a firmware upgrade and go into a '
                    'backup',
              ),
              if (_refreshing) const LinearProgressIndicator(),
              KsChips<int>(
                options: [
                  (0, 'Kept · ${_kept.length}'),
                  (1, 'Your extra files · ${_extra.length}'),
                ],
                selected: _tab,
                onSelected: (t) => setState(() => _tab = t),
              ),
              const SizedBox(height: 12),
              if (_tab == 0) ..._keptTab(ks) else ..._extraTab(ks, unsaved),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _keptTab(KeystoneColors ks) {
    final q = _query.toLowerCase();
    final shown = [
      for (final p in _kept)
        if (p.toLowerCase().contains(q)) p,
    ];
    return [
      KsSearchField(
        hint: 'Find a file',
        onChanged: (v) => setState(() => _query = v),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: shown.isEmpty
              ? null
              : () async {
                  await Clipboard.setData(
                    ClipboardData(text: shown.join('\n')),
                  );
                  if (mounted) _say('Copied ${shown.length} paths.');
                },
          child: const Text('Copy the list'),
        ),
      ),
      if (shown.isEmpty)
        Text('Nothing matches.', style: KeystoneType.body(ks.mu)),
      for (final p in shown.take(400))
        KsRow(
          title: p,
          chevron: false,
          subtitle: _extra.contains(p) ? 'Added by you' : null,
        ),
    ];
  }

  List<Widget> _extraTab(KeystoneColors ks, bool unsaved) => [
    Text(
      "Add files the router would otherwise forget, like a program's own "
      'settings. They are kept in /etc/sysupgrade.conf.',
      style: KeystoneType.secondary(ks.mu),
    ),
    KsSwitchRow(
      title: 'Edit as text',
      value: _asText,
      onChanged: (on) => setState(() {
        if (!on) _extra = pathsOf(_text.text);
        _asText = on;
      }),
    ),
    if (_asText)
      KsField(
        label: 'One path per line',
        controller: _text,
        maxLines: 10,
        onChanged: (_) => setState(() {}),
      )
    else ...[
      if (_extra.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text('None yet.', style: KeystoneType.body(ks.mu)),
        ),
      for (final p in _extra)
        KsRow(
          title: p,
          chevron: false,
          trailing: IconButton(
            tooltip: 'Take off the list',
            icon: const Icon(LucideIcons.x),
            onPressed: () => _removePath(p),
          ),
        ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: KsField(
              label: 'Add a file or folder',
              hint: '/etc/cloudflared/config.yml',
              controller: _add,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 28, left: 8),
            child: TextButton(onPressed: _addPath, child: const Text('Add')),
          ),
        ],
      ),
    ],
    if (unsaved)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          'Not saved yet. Tap Save to keep these on the router.',
          style: KeystoneType.secondary(ks.warnTx),
        ),
      ),
  ];
}
