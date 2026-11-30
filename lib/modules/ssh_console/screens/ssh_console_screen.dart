// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm/xterm.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import '../saved_commands.dart';
import '../saved_provider.dart';
import '../terminal_provider.dart';
import '../widgets/save_command_dialog.dart';
import '../widgets/saved_commands_sheet.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

final consoleRouterIdProvider = Provider.autoDispose<String?>(
  (ref) =>
      ref.watch(activeRouterIdProvider) ?? ref.watch(shownRouterProvider)?.id,
);

class SshConsoleScreen extends ConsumerStatefulWidget {
  const SshConsoleScreen({super.key});

  @override
  ConsumerState<SshConsoleScreen> createState() => _SshConsoleScreenState();
}

class _SshConsoleScreenState extends ConsumerState<SshConsoleScreen> {
  final _focus = FocusNode();
  final _view = TerminalController();
  final _password = TextEditingController();
  bool _hideNote = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_refocus);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_refocus)
      ..dispose();
    _view.dispose();
    _password.dispose();
    super.dispose();
  }

  void _refocus() {
    if (mounted) setState(() {});
  }

  String? get _id => ref.read(consoleRouterIdProvider);

  TermNotifier get _term => ref.read(terminalProvider(_id).notifier);

  SavedNotifier get _saved => ref.read(savedCommandsProvider(_id).notifier);

  void _open() {
    final p = _password.text;
    if (p.isNotEmpty) unawaited(_term.signIn(p));
  }

  Future<void> _askClear() async {
    final term = _term;
    final yes = await ksConfirm(
      context,
      title: 'Clear the screen?',
      body: 'The session stays open; only what is shown goes.',
      action: 'Clear',
    );
    if (yes == true) term.clear();
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: _term.text())));
    final l10n = AppLocalizations.of(context);
    ksSay(context, l10n?.termCopied ?? 'Terminal text copied');
  }

  Future<void> _addCommand(String start) async {
    final saved = _saved;
    final l10n = AppLocalizations.of(context);
    final picked = await SaveCommandDialog.show(context, initialCommand: start);
    if (picked == null || !mounted) return;
    final outcome = await saved.save(picked.name, picked.command);
    if (!mounted) return;
    ksSay(context, switch (outcome) {
      SaveOutcome.ok => l10n?.cmdSaved ?? 'Command saved',
      SaveOutcome.full =>
        l10n?.cmdLimit ??
            'You can save up to 50 commands. Delete one to add another.',
      _ => "Couldn't save the command",
    });
  }

  Future<void> _run(SavedCommand c) async {
    final term = _term;
    switch (commandRisk(c.command)) {
      case CommandRisk.destructive:
        final go = await ksConfirm(
          context,
          title: 'Run "${c.name}"?',
          body:
              'It can stop services or erase data on the router:\n\n'
              '${c.command}',
          action: 'Run it',
          danger: true,
        );
        if (!go || !mounted) return;
      case CommandRisk.elevated:
        ksSay(context, 'This one changes router settings.');
      case CommandRisk.normal:
        break;
    }
    term.send(c.command);
  }

  Future<void> _remove(SavedCommand c) async {
    final saved = _saved;
    final l10n = AppLocalizations.of(context);
    await saved.remove(c.id);
    if (mounted) ksSay(context, l10n?.cmdDeleted ?? 'Command deleted');
  }

  Future<String?> _pickText() async {
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
    } catch (_) {
      file = await FilePicker.pickFile(type: FileType.any);
    }
    if (file == null) return null;
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isNotEmpty) return utf8.decode(bytes);
    } catch (_) {}
    final path = file.path;
    return path == null ? '' : File(path).readAsString();
  }

  Future<void> _import() async {
    final saved = _saved;
    final l10n = AppLocalizations.of(context);
    try {
      final text = await _pickText();
      if (text == null || !mounted) return;
      if (text.trim().isEmpty) {
        ksSay(context, l10n?.importEmpty ?? 'That file is empty.');
        return;
      }
      final n = await saved.import(text);
      if (!mounted) return;
      ksSay(
        context,
        n > 0
            ? l10n?.importDone(n) ?? 'Imported $n command(s)'
            : l10n?.importNone ??
                  'That file has no commands Keystone can read.',
      );
    } catch (e) {
      if (mounted) ksSay(context, 'Import failed: $e');
    }
  }

  void _showSaved(List<SavedCommand> list) {
    SavedCommandsSheet.show(
      context,
      commands: list,
      onRun: _run,
      onDelete: _remove,
      onAdd: () => _addCommand(''),
      onImport: _import,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final id = ref.watch(consoleRouterIdProvider);
    final status = ref.watch(terminalProvider(id)).status;
    final term = ref.watch(terminalProvider(id).notifier);
    final saved = ref.watch(savedCommandsProvider(id)).list;
    final live = status == TermStatus.live;
    final (word, dot) = _words(status, ks);
    final retry = switch (status) {
      TermStatus.idle ||
      TermStatus.connecting ||
      TermStatus.unreachable => true,
      _ => false,
    };

    return Scaffold(
      backgroundColor: ks.bg,
      appBar: AppBar(
        backgroundColor: ks.bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: ks.tx,
        titleSpacing: 0,
        title: Row(
          children: [
            KsDot(dot),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Terminal · $word',
                overflow: TextOverflow.ellipsis,
                style: KeystoneType.body(ks.tx),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Saved commands',
            onPressed: () => _showSaved(saved),
            icon: Badge(
              isLabelVisible: saved.isNotEmpty,
              label: Text('${saved.length}'),
              child: const Icon(LucideIcons.bookmark),
            ),
          ),
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            color: ks.sheet,
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              for (final (label, run) in [
                ('Copy everything', _copy),
                ('Clear the screen', _askClear),
              ])
                PopupMenuItem(
                  value: run,
                  child: Text(label, style: KeystoneType.body(ks.tx)),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          ?_strip(status, ks),
          Expanded(
            child: TerminalView(
              term.terminal,
              controller: _view,
              focusNode: _focus,
              autofocus: live,
              autoResize: true,
              deleteDetection: true,
              cursorType: TerminalCursorType.block,
              keyboardType: TextInputType.emailAddress,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              theme: _theme(ks),
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              color: ks.bg,
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 6,
                  children: [
                    if (retry)
                      FilledButton(
                        onPressed: term.reconnect,
                        child: const Text('Reconnect'),
                      ),
                    ..._keys(term, live, ks),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  (String, Color) _words(TermStatus s, KeystoneColors ks) => switch (s) {
    TermStatus.live => ('Connected', ks.ok),
    TermStatus.connecting => ('Connecting…', ks.warn),
    TermStatus.needsPassword => ('Needs the password', ks.warn),
    TermStatus.wrongPassword => ("Couldn't sign in", ks.bad),
    TermStatus.keyChanged => ('Router key changed', ks.bad),
    TermStatus.unreachable => ("Can't reach the router", ks.bad),
    TermStatus.idle => ('Disconnected', ks.mu),
  };

  Widget? _strip(TermStatus s, KeystoneColors ks) {
    if (s == TermStatus.keyChanged) {
      return _band(
        "The router's SSH key has changed since last time. If you reset or "
        'reflashed it, trust the new key. Otherwise someone may be listening in.',
        ks.bad,
        FilledButton(
          onPressed: () => unawaited(_term.trustNewKey()),
          child: const Text('Trust the new key'),
        ),
      );
    }
    final ask = s == TermStatus.needsPassword;
    if (ask || s == TermStatus.wrongPassword) {
      return _band(
        ask
            ? 'Enter the router password to open the terminal. '
                  'It is used for this session only.'
            : "That password didn't work for the terminal.",
        ask ? ks.tx2 : ks.bad,
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _password,
                obscureText: true,
                autofocus: true,
                onSubmitted: (_) => _open(),
                decoration: ksInput(context, hint: 'Router password'),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _open, child: const Text('Open')),
          ],
        ),
      );
    }
    if (_hideNote || s != TermStatus.live) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'This is one session: cd and exports carry over. '
              'Leaving the screen ends it.',
              style: KeystoneType.caption(ks.mu),
            ),
          ),
          IconButton(
            tooltip: 'Hide',
            icon: Icon(LucideIcons.x, size: 18, color: ks.mu),
            onPressed: () => setState(() => _hideNote = true),
          ),
        ],
      ),
    );
  }

  Widget _band(String text, Color tone, Widget action) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(text, style: KeystoneType.secondary(tone)),
        action,
      ],
    ),
  );

  TerminalTheme _theme(KeystoneColors ks) {
    const d = TerminalThemes.defaultTheme;
    return TerminalTheme(
      cursor: ks.ac,
      selection: ks.ac.withValues(alpha: 0.35),
      foreground: ks.tx,
      background: ks.bg,
      black: const Color(0xFF1E1E1E),
      red: d.red,
      green: d.green,
      yellow: d.yellow,
      blue: d.blue,
      magenta: d.magenta,
      cyan: d.cyan,
      white: d.white,
      brightBlack: d.brightBlack,
      brightRed: d.brightRed,
      brightGreen: d.brightGreen,
      brightYellow: d.brightYellow,
      brightBlue: d.brightBlue,
      brightMagenta: d.brightMagenta,
      brightCyan: d.brightCyan,
      brightWhite: d.brightWhite,
      searchHitBackground: d.searchHitBackground,
      searchHitBackgroundCurrent: d.searchHitBackgroundCurrent,
      searchHitForeground: d.searchHitForeground,
    );
  }

  List<Widget> _keys(TermNotifier term, bool live, KeystoneColors ks) {
    final typing = _focus.hasFocus;
    VoidCallback press(TerminalKey k) =>
        () => term.key(k);
    final keys = <(String?, IconData?, String, VoidCallback, Color?)>[
      (
        'Ctrl+C',
        null,
        'Stop what is running',
        () {
          unawaited(HapticFeedback.lightImpact());
          term.ctrlC();
        },
        ks.bad,
      ),
      ('Esc', null, 'Escape', press(TerminalKey.escape), null),
      ('Tab', null, 'Finish the word', press(TerminalKey.tab), null),
      (
        null,
        LucideIcons.chevronUp,
        'Up, the last command',
        press(TerminalKey.arrowUp),
        null,
      ),
      (
        null,
        LucideIcons.chevronDown,
        'Down',
        press(TerminalKey.arrowDown),
        null,
      ),
      (
        null,
        LucideIcons.chevronLeft,
        'Left',
        press(TerminalKey.arrowLeft),
        null,
      ),
      (
        null,
        LucideIcons.chevronRight,
        'Right',
        press(TerminalKey.arrowRight),
        null,
      ),
    ];
    return [
      for (final (label, icon, tip, tap, tone) in keys)
        _KeyCap(
          label: label,
          icon: icon,
          tip: tip,
          tone: tone,
          onTap: live ? tap : null,
        ),
      _KeyCap(
        icon: typing ? LucideIcons.keyboardOff : LucideIcons.keyboard,
        tip: typing ? 'Hide the keyboard' : 'Show the keyboard',
        onTap: typing ? _focus.unfocus : _focus.requestFocus,
      ),
    ];
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap({
    this.label,
    this.icon,
    required this.tip,
    required this.onTap,
    this.tone,
  });

  final String? label;
  final IconData? icon;
  final String tip;
  final VoidCallback? onTap;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final tap = onTap;
    final fg = (tone ?? ks.tx).withValues(alpha: tap == null ? 0.35 : 1);
    final shape = BorderRadius.circular(10);
    return Tooltip(
      message: tip,
      child: Material(
        color: ks.node,
        borderRadius: shape,
        child: InkWell(
          borderRadius: shape,
          onTap: tap == null
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  tap();
                },
          child: Container(
            height: 40,
            constraints: const BoxConstraints(minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            child: label == null
                ? Icon(icon, size: 20, color: fg)
                : Text(label!, style: KeystoneType.bodyStrong(fg)),
          ),
        ),
      ),
    );
  }
}
