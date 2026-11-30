// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const List<(String, String)> _presets = [
  (
    'AdGuard DNS filter',
    'https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt',
  ),
  ('AdAway Default Blocklist', 'https://adaway.org/hosts.txt'),
  ('OISD Basic', 'https://small.oisd.nl'),
  (
    'Steven Black Unified',
    'https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts',
  ),
  (
    "Peter Lowe's List",
    'https://pgl.yoyo.org/adservers/serverlist.php?hostformat=hosts&showintro=0&mimetype=plaintext',
  ),
];

String _summary(AghFilterList list) {
  final rules = NumberFormat.decimalPattern().format(list.rules);
  final raw = list.updated;
  final at = raw == null ? null : DateTime.tryParse(raw)?.toLocal();
  final updated = raw == null || raw.isEmpty
      ? 'never updated'
      : at == null
      ? 'updated $raw'
      : 'updated ${DateFormat('d MMM, HH:mm').format(at)}';
  return '$rules rules, $updated';
}

String? _needName(String? value) =>
    value == null || value.trim().isEmpty ? 'Give it a name.' : null;

String? _needUrl(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return "Paste the list's web address.";
  final uri = Uri.tryParse(text);
  return uri != null && (uri.isScheme('http') || uri.isScheme('https'))
      ? null
      : 'It should start with http:// or https://';
}

List<Widget> _nameAndUrl({
  required String prefix,
  required TextEditingController name,
  required TextEditingController url,
  String? hint,
}) => [
  KsField(
    key: Key('${prefix}_name_input'),
    label: 'Name',
    controller: name,
    validator: _needName,
  ),
  KsField(
    key: Key('${prefix}_url_input'),
    label: 'Web address of the list',
    controller: url,
    hint: hint,
    keyboardType: TextInputType.url,
    validator: _needUrl,
  ),
];

class AdGuardFilterListsDialog extends ConsumerStatefulWidget {
  const AdGuardFilterListsDialog({super.key});

  static Future<void> show(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const AdGuardFilterListsDialog()));

  @override
  ConsumerState<AdGuardFilterListsDialog> createState() => _ListsState();
}

class _ListsState extends ConsumerState<AdGuardFilterListsDialog> {
  bool _allow = false;
  String _query = '';

  Future<void> _refreshAll() async {
    final id = ref.read(activeRouterIdProvider);
    final done = await ref.read(aghActionsProvider(id).notifier).refreshLists();
    if (done && mounted) ksSay(context, 'The lists are up to date.');
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final id = ref.watch(activeRouterIdProvider);
    final query = ref.watch(aghQueryProvider(id)).valueOrNull;
    final filtering = query == null
        ? null
        : ref
              .watch(aghOverviewProvider((id, query)))
              .valueOrNull
              ?.data
              ?.filtering;
    final actions = ref.watch(aghActionsProvider(id));
    final act = ref.read(aghActionsProvider(id).notifier);
    final block = filtering?.blocklists ?? const <AghFilterList>[];
    final allow = filtering?.allowlists ?? const <AghFilterList>[];
    final shown = [
      for (final list in _allow ? allow : block)
        if (list.name.toLowerCase().contains(_query) ||
            list.url.toLowerCase().contains(_query))
          list,
    ];
    final busy = actions.listBusy;
    return VisibleWhile(
      screen: aghScreen,
      child: KsPage(
        key: const Key('agh_filter_lists_dialog'),
        title: 'Block lists',
        back: 'Ad blocking',
        subtitle: 'Lists of sites AdGuard Home blocks, or always lets through',
        children: [
          Row(
            children: [
              KsChip(
                'Block · ${block.length}',
                key: const Key('agh_filter_lists_tab_blocklists'),
                selected: !_allow,
                onTap: () => setState(() => _allow = false),
              ),
              const SizedBox(width: 8),
              KsChip(
                'Allow · ${allow.length}',
                key: const Key('agh_filter_lists_tab_allowlists'),
                selected: _allow,
                onTap: () => setState(() => _allow = true),
              ),
            ],
          ),
          const SizedBox(height: 12),
          KsSearchField(
            key: const Key('agh_filter_lists_search_field'),
            hint: 'Find a list',
            onChanged: (text) =>
                setState(() => _query = text.trim().toLowerCase()),
          ),
          if (actions.listError != null)
            KsBanner(
              actions.listError!,
              bad: true,
              key: const Key('agh_filter_list_error_banner'),
            ),
          if (busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _query.isNotEmpty
                    ? 'Nothing matches.'
                    : _allow
                    ? 'No allow lists yet.'
                    : 'No block lists yet.',
                style: KeystoneType.body(ks.mu),
              ),
            ),
          for (final list in shown)
            KsRow(
              key: Key('agh_filter_list_tile_${list.id}'),
              title: list.name,
              subtitle: _summary(list),
              onTap: () => ksFormRoute<bool>(context, _EditList(list)),
              trailing: Switch(
                key: Key('agh_filter_list_toggle_${list.id}'),
                value: list.enabled,
                onChanged: busy
                    ? null
                    : (on) => act.editList(
                        list,
                        name: list.name,
                        url: list.url,
                        enabled: on,
                      ),
              ),
            ),
          const SizedBox(height: 8),
          KsRow(
            key: const Key('agh_add_filter_list_button'),
            title: _allow ? 'Add an allow list' : 'Add a block list',
            onTap: () => ksFormRoute<bool>(context, _AddList(allow: _allow)),
          ),
          KsRow(
            key: const Key('agh_filter_lists_update_button'),
            title: 'Check every list for updates',
            chevron: false,
            onTap: busy ? null : _refreshAll,
          ),
        ],
      ),
    );
  }
}

class _AddList extends ConsumerStatefulWidget {
  const _AddList({required this.allow});

  final bool allow;

  @override
  ConsumerState<_AddList> createState() => _AddListState();
}

class _AddListState extends ConsumerState<_AddList> {
  final _form = GlobalKey<FormState>();
  final _listName = TextEditingController();
  final _url = TextEditingController();
  late bool _allow = widget.allow;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _listName.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final id = ref.read(activeRouterIdProvider);
    final name = _listName.text.trim();
    final added = await ref
        .read(aghActionsProvider(id).notifier)
        .addList(name, _url.text, allow: _allow);
    if (!mounted) return;
    if (added) {
      ksSay(context, '$name is added.');
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error =
            ref.read(aghActionsProvider(id)).listError ??
            "AdGuard Home didn't add it. Check the address.";
      });
    }
  }

  @override
  Widget build(BuildContext context) => KsFormPage(
    key: const Key('agh_add_filter_list_dialog'),
    title: _allow ? 'Add an allow list' : 'Add a block list',
    action: 'Add',
    actionKey: const Key('agh_add_filter_submit_button'),
    busy: _busy,
    onAction: _add,
    formKey: _form,
    children: [
      if (_error != null) KsBanner(_error!, bad: true),
      if (!_allow) ...[
        const KsSection('Popular lists'),
        for (final (name, url) in _presets)
          KsRow(
            key: Key('agh_filter_list_preset_$name'),
            title: name,
            chevron: false,
            onTap: () => setState(() {
              _listName.text = name;
              _url.text = url;
              _error = null;
            }),
          ),
        const KsSection('Or your own'),
      ],
      ..._nameAndUrl(
        prefix: 'agh_add_filter',
        name: _listName,
        url: _url,
        hint: 'https://',
      ),
      const SizedBox(height: 8),
      KsSwitchRow(
        title: 'Allow list',
        subtitle: 'Sites on it are always let through',
        value: _allow,
        onChanged: (on) => setState(() => _allow = on),
      ),
    ],
  );
}

class _EditList extends ConsumerStatefulWidget {
  const _EditList(this.list);

  final AghFilterList list;

  @override
  ConsumerState<_EditList> createState() => _EditListState();
}

class _EditListState extends ConsumerState<_EditList> {
  final _form = GlobalKey<FormState>();
  late final _listName = TextEditingController(text: widget.list.name);
  late final _url = TextEditingController(text: widget.list.url);
  late bool _enabled = widget.list.enabled;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _listName.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final id = ref.read(activeRouterIdProvider);
    final saved = await ref
        .read(aghActionsProvider(id).notifier)
        .editList(
          widget.list,
          name: _listName.text,
          url: _url.text,
          enabled: _enabled,
        );
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error =
            ref.read(aghActionsProvider(id)).listError ??
            "AdGuard Home didn't save that.";
      });
    }
  }

  Future<void> _remove() async {
    final list = widget.list;
    final go = await ksConfirm(
      context,
      title: 'Remove ${list.name}?',
      body: 'AdGuard Home stops using this list.',
      action: 'Remove',
      danger: true,
    );
    if (!go || !mounted) return;
    setState(() => _busy = true);
    final removed = await ref
        .read(aghActionsProvider(ref.read(activeRouterIdProvider)).notifier)
        .removeList(list);
    if (!mounted) return;
    if (removed) {
      ksSay(context, '${list.name} is removed.');
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = "AdGuard Home didn't remove it.";
      });
    }
  }

  @override
  Widget build(BuildContext context) => KsFormPage(
    key: const Key('agh_edit_filter_list_dialog'),
    title: widget.list.name,
    subtitle: _summary(widget.list),
    action: 'Save',
    actionKey: const Key('agh_edit_filter_submit_button'),
    busy: _busy,
    onAction: _save,
    formKey: _form,
    children: [
      if (_error != null) KsBanner(_error!, bad: true),
      ..._nameAndUrl(prefix: 'agh_edit_filter', name: _listName, url: _url),
      const SizedBox(height: 8),
      KsSwitchRow(
        title: 'Use this list',
        value: _enabled,
        onChanged: (on) => setState(() => _enabled = on),
      ),
      const SizedBox(height: 16),
      KsRow(
        key: const Key('agh_filter_list_delete_button'),
        title: 'Remove this list',
        danger: true,
        chevron: false,
        onTap: _busy ? null : _remove,
      ),
    ],
  );
}
