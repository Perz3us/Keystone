// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum RouterAction { rename, edit, remove }

class RouterEntry {
  const RouterEntry({
    required this.id,
    required this.name,
    required this.line,
    this.selected = false,
  });

  final String id;
  final String name;
  final String line;
  final bool selected;
}

class RoutersView extends StatelessWidget {
  const RoutersView({
    super.key,
    required this.routers,
    required this.onSelect,
    required this.onAction,
    required this.onAdd,
    this.switchingId,
    this.error,
    this.note,
    this.onBackup,
    this.onRestore,
    this.onUseHttp,
  });

  final List<RouterEntry> routers;
  final String? switchingId;
  final String? error;
  final String? note;
  final ValueChanged<String> onSelect;
  final void Function(String id, RouterAction action) onAction;
  final VoidCallback onAdd;
  final VoidCallback? onBackup;
  final VoidCallback? onRestore;
  final VoidCallback? onUseHttp;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final waiting = switchingId != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Routers', style: KeystoneType.sheetTitle(ks.tx)),
          const SizedBox(height: 4),
          Text(
            'Tap one to switch to it.',
            style: KeystoneType.secondary(ks.tx2),
          ),
          const SizedBox(height: 12),
          for (final entry in routers)
            _RouterRow(
              entry: entry,
              switching: switchingId == entry.id,
              locked: waiting,
              onTap: () => onSelect(entry.id),
              onAction: (action) => onAction(entry.id, action),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(error!, style: KeystoneType.secondary(ks.bad)),
            ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(note!, style: KeystoneType.secondary(ks.tx2)),
            ),
          if (onUseHttp != null)
            TextButton(
              onPressed: onUseHttp,
              child: const Text('Use http for this router'),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              onPressed: waiting ? null : onAdd,
              icon: const Icon(LucideIcons.plus),
              label: const Text('Add a router'),
            ),
          ),
          if (onBackup != null || onRestore != null)
            Wrap(
              spacing: 8,
              children: [
                if (onBackup != null)
                  TextButton(
                    onPressed: onBackup,
                    child: const Text('Back up this list'),
                  ),
                if (onRestore != null)
                  TextButton(
                    onPressed: onRestore,
                    child: const Text('Restore from a backup'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _RouterRow extends StatelessWidget {
  const _RouterRow({
    required this.entry,
    required this.switching,
    required this.locked,
    required this.onTap,
    required this.onAction,
  });

  final RouterEntry entry;
  final bool switching;
  final bool locked;
  final VoidCallback onTap;
  final ValueChanged<RouterAction> onAction;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final marked = entry.selected || switching;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: marked ? ks.acSoft : ks.node,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: marked ? ks.ac : ks.line),
        ),
        child: InkWell(
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          onTap: locked ? null : onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              child: Row(
                children: [
                  Icon(LucideIcons.router, color: ks.tx2),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.name,
                          style: KeystoneType.bodyStrong(ks.tx),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          entry.line,
                          style: KeystoneType.secondary(ks.tx2),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (switching)
                          Text(
                            'Connecting…',
                            style: KeystoneType.caption(ks.ac),
                          ),
                      ],
                    ),
                  ),
                  if (switching)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else if (entry.selected)
                    Icon(
                      LucideIcons.circleCheck,
                      color: ks.ac,
                      semanticLabel: 'Current router',
                    ),
                  PopupMenuButton<RouterAction>(
                    tooltip: 'Options for ${entry.name}',
                    enabled: !locked,
                    onSelected: onAction,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: RouterAction.rename,
                        child: Text('Rename'),
                      ),
                      const PopupMenuItem(
                        value: RouterAction.edit,
                        child: Text('Change address or password'),
                      ),
                      PopupMenuItem(
                        value: RouterAction.remove,
                        child: Text('Remove', style: TextStyle(color: ks.bad)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RouterFormValues {
  const RouterFormValues({
    required this.address,
    required this.user,
    required this.password,
    this.name,
    this.https = false,
  });

  final String address;
  final String user;
  final String password;
  final String? name;
  final bool https;
}

class RouterForm extends StatefulWidget {
  const RouterForm({
    super.key,
    required this.title,
    required this.saveLabel,
    required this.onSave,
    this.initial,
    this.httpsWorked = false,
  });

  final String title;
  final String saveLabel;
  final Future<String?> Function(RouterFormValues values) onSave;
  final RouterFormValues? initial;
  final bool httpsWorked;

  @override
  State<RouterForm> createState() => _RouterFormState();
}

class _RouterFormState extends State<RouterForm> {
  static final RegExp _scheme = RegExp('^https?://', caseSensitive: false);

  late final TextEditingController _address;
  late final TextEditingController _user;
  late final TextEditingController _password;
  late final TextEditingController _name;
  bool _hidden = true;
  bool _saving = false;
  late bool _https;
  bool _hadPrefix = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final start = widget.initial;
    _https = start?.https ?? false;
    _address = TextEditingController(text: start?.address ?? '');
    _user = TextEditingController(text: start?.user ?? 'root');
    _password = TextEditingController(text: start?.password ?? '');
    _name = TextEditingController(text: start?.name ?? '');
    _hadPrefix = _hasHttpsPrefix(_address.text);
    if (_hadPrefix) _https = true;
  }

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  bool _hasHttpsPrefix(String text) =>
      text.trim().toLowerCase().startsWith('https://');

  void _typed(String text) {
    final prefixed = _hasHttpsPrefix(text);
    if (prefixed != _https &&
        (prefixed || _hadPrefix || _scheme.hasMatch(text.trim()))) {
      setState(() => _https = prefixed);
    }
    _hadPrefix = prefixed;
  }

  void _pick(bool https) {
    final bare = _address.text.trim().replaceFirst(_scheme, '');
    setState(() {
      _https = https;
      _hadPrefix = https && bare.isNotEmpty;
      _address.text = _hadPrefix ? 'https://$bare' : bare;
    });
  }

  Future<void> _save() async {
    final address = _address.text.trim();
    if (address.isEmpty) {
      setState(() => _error = "Enter the router's address, like 192.168.1.1.");
      return;
    }
    final user = _user.text.trim();
    final name = _name.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    final problem = await widget.onSave(
      RouterFormValues(
        address: address,
        user: user.isEmpty ? 'root' : user,
        password: _password.text,
        name: name.isEmpty ? null : name,
        https: _https,
      ),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = problem;
    });
  }

  InputDecoration _decoration({String? hint, Widget? suffix}) =>
      ksInput(context, hint: hint).copyWith(suffixIcon: suffix);

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final caption = _https
        ? (widget.httpsWorked
              ? 'https worked on this router before.'
              : 'Secure. Use this when the router has https.')
        : 'Not encrypted on your network.';
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title, style: KeystoneType.sheetTitle(ks.tx)),
          const SizedBox(height: 2),
          KsLabelled(
            'Address',
            TextField(
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              onChanged: _typed,
              style: KeystoneType.body(ks.tx),
              decoration: _decoration(
                hint: '192.168.1.1 or https://router.lan',
              ),
            ),
          ),
          KsLabelled(
            'Username',
            TextField(
              controller: _user,
              autocorrect: false,
              style: KeystoneType.body(ks.tx),
              decoration: _decoration(),
            ),
          ),
          KsLabelled(
            'Password',
            TextField(
              controller: _password,
              obscureText: _hidden,
              autocorrect: false,
              enableSuggestions: false,
              style: KeystoneType.body(ks.tx),
              decoration: _decoration(
                suffix: IconButton(
                  tooltip: _hidden ? 'Show password' : 'Hide password',
                  icon: Icon(_hidden ? LucideIcons.eye : LucideIcons.eyeOff),
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
              ),
            ),
          ),
          KsSegmented<bool>(
            label: 'Connection',
            value: _https,
            options: const [(true, 'https'), (false, 'http')],
            onChanged: _pick,
            help: caption,
          ),
          KsLabelled(
            'Name (optional)',
            TextField(
              controller: _name,
              style: KeystoneType.body(ks.tx),
              decoration: _decoration(hint: 'Living room'),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: KeystoneType.secondary(ks.bad)),
            ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(widget.saveLabel),
            ),
          ),
        ],
      ),
    );
  }
}
