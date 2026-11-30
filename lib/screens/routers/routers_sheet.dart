// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/main_screen.dart';
import 'package:keystone/screens/routers/profiles.dart';
import 'package:keystone/screens/routers/routers_view.dart';
import 'package:keystone/screens/sign_in/cert_sheet.dart';
import 'package:keystone/screens/sign_in/password_sheet.dart';
import 'package:keystone/screens/sign_in/sign_in_help_screen.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/utils/url_parser.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

Future<void> showRoutersSheet(
  BuildContext context, {
  bool fromSignIn = false,
}) => ksSheet<void>(context, (_) => _RoutersSheet(fromSignIn: fromSignIn));

const String _httpsOnlyText =
    "This router worked over https before and isn't answering over https "
    "now. Keystone won't switch to the less safe http by itself.";

const String _notOpenWrtText =
    "This doesn't look like an OpenWrt router. Keystone works with OpenWrt "
    'and builds based on it, like NoobWRT or ImmortalWrt, with LuCI '
    'installed.';

const String _couldNotConnect =
    "Couldn't connect. Check that this phone is on that router's network and "
    'the password is right.';

class _RoutersSheet extends ConsumerStatefulWidget {
  const _RoutersSheet({required this.fromSignIn});

  final bool fromSignIn;

  @override
  ConsumerState<_RoutersSheet> createState() => _RoutersSheetState();
}

enum _Mode { list, add, edit }

class _RoutersSheetState extends ConsumerState<_RoutersSheet> {
  _Mode _mode = _Mode.list;
  RouterTarget? _editing;
  String? _switchingId;
  String? _error;
  String? _note;
  String? _httpsOnlyId;

  CoreSignInBackend get _backend =>
      CoreSignInBackend(ProviderScope.containerOf(context, listen: false));

  RoutersNotifier get _routers => ref.read(routersProvider.notifier);

  List<RouterTarget> get _all =>
      ref.read(routersProvider).valueOrNull?.routers ?? const [];

  String? get _selectedId => ref.read(routersProvider).valueOrNull?.selectedId;

  String _label(RouterTarget router) {
    final name = targetDisplayName(router);
    return name == 'Your router' ? router.host : name;
  }

  String _line(RouterTarget router) =>
      '${router.https ? 'https://' : ''}${router.host} · ${router.username}';

  void _enterApp() {
    if (widget.fromSignIn) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const MainScreen()),
        (_) => false,
      );
      return;
    }
    ref.read(activeTabProvider.notifier).set(0);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _restore(String? previous, String failedId) async {
    if (previous == null || previous == failedId || widget.fromSignIn) return;
    await _routers.select(previous);
    unawaited(
      ref
          .read(sessionProvider.notifier)
          .signIn(routerId: previous)
          .then((_) {}, onError: (Object _) {}),
    );
  }

  Future<bool> _handle(
    SignInResult result,
    RouterTarget? target,
    Future<SignInResult> Function(String? password) retry,
  ) async {
    switch (result) {
      case SignInOk():
        _enterApp();
        return true;
      case SignInWrongPassword():
        SignInResult? answer;
        await showPasswordSheet(
          context,
          user: target?.username ?? 'root',
          onChangeUser: () {
            if (target == null || !mounted) return;
            setState(() {
              _editing = target;
              _mode = _Mode.edit;
            });
          },
          onShowReset: () => _showHelp(target, openReset: true),
          onSubmit: (typed) async {
            final next = await retry(typed);
            if (next is SignInWrongPassword) return false;
            answer = next;
            return true;
          },
        );
        final next = answer;
        if (next == null || !mounted) return false;
        return _handle(next, target, retry);
      case SignInCert(:final error):
        final trusted = await showCertSheet(context, error);
        final info = error.certInfo;
        if (!trusted || info == null || !mounted) return false;
        return _handle(await _backend.trust(info), target, retry);
      case SignInUnreachable(:final httpsOnly):
        if (httpsOnly) {
          _httpsOnlyId = target?.id;
          _error = _httpsOnlyText;
        } else {
          _error = _couldNotConnect;
        }
        return false;
      case SignInNotOpenWrt():
        _error = _notOpenWrtText;
        return false;
      case SignInFailed(:final message):
        _error = message;
        return false;
    }
  }

  void _showHelp(RouterTarget? target, {bool openReset = false}) {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SignInHelpScreen(
          routerLabel: target == null ? 'router' : _label(target),
          address: target?.host ?? '192.168.1.1',
          openReset: openReset,
        ),
      ),
    );
  }

  Future<void> _switchTo(RouterTarget router) async {
    final signedIn = ref.read(activeSessionProvider) != null;
    final selected = _selectedId;
    if (router.id == selected && signedIn && !widget.fromSignIn) {
      _enterApp();
      return;
    }
    final previous = signedIn ? selected : null;
    setState(() {
      _switchingId = router.id;
      _error = null;
      _note = null;
      _httpsOnlyId = null;
    });
    Future<SignInResult> run(String? password) => _backend.signIn(
      router.host,
      router.username,
      password ?? '',
      https: router.https,
    );
    final done = await _handle(await run(null), router, run);
    if (!mounted) return;
    if (done) return;
    await _restore(previous, router.id);
    if (!mounted) return;
    setState(() => _switchingId = null);
  }

  Future<void> _useHttp() async {
    final id = _httpsOnlyId;
    if (id == null) return;
    await _backend.useHttp(id);
    if (!mounted) return;
    for (final router in _all) {
      if (router.id == id) {
        await _switchTo(router);
        return;
      }
    }
  }

  Future<void> _rename(RouterTarget router) async {
    final hint = targetDisplayName(
      RouterTarget.fromJson(<String, Object?>{
        ...router.toJson(),
        'name': null,
      }),
    );
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(start: router.name ?? '', hint: hint),
    );
    if (value == null || !mounted) return;
    await _routers.save(
      RouterTarget.fromJson(<String, Object?>{
        ...router.toJson(),
        'name': value.isEmpty ? null : value,
      }),
    );
  }

  Future<void> _remove(RouterTarget router) async {
    final sure = await ksConfirm(
      context,
      title: 'Remove ${_label(router)}?',
      body:
          "Keystone forgets its address and password. The router itself isn't changed.",
      action: 'Remove',
      danger: true,
    );
    if (!sure || !mounted) return;
    final wasCurrent = router.id == _selectedId;
    final navigator = Navigator.of(context);
    final session = ref.read(sessionProvider.notifier);
    await _routers.remove(router.id);
    if (!wasCurrent || widget.fromSignIn) return;
    await session.signOut();
    navigator.pushNamedAndRemoveUntil('/login', (_) => false);
  }

  RouterFormValues _valuesOf(RouterTarget router) => RouterFormValues(
    address: '${router.https ? 'https://' : ''}${router.host}',
    user: router.username,
    password: router.password,
    name: router.name,
    https: router.https,
  );

  bool _taken(String host, String user, bool https, {String? except}) =>
      _all.any(
        (r) =>
            r.id != except &&
            r.host == host &&
            r.username == user &&
            r.https == https,
      );

  Future<String?> _saveEdit(RouterTarget old, RouterFormValues values) async {
    final parsed = parseRouterAddress(values.address);
    if (!parsed.isValid) {
      return parsed.error ?? "That address doesn't look right.";
    }
    final host = parsed.hostWithPort;
    if (_taken(host, values.user, values.https, except: old.id)) {
      return 'You already have a router with that address and username.';
    }
    final changed =
        old.host != host ||
        old.https != values.https ||
        old.username != values.user ||
        old.password != values.password;
    final fresh = RouterTarget.fromJson(<String, Object?>{
      ...old.toJson(),
      'ipAddress': host,
      'username': values.user,
      'password': values.password,
      'useHttps': values.https,
      'httpsWorked': values.https && old.httpsWorked,
      'name': values.name,
    });
    await _routers.save(fresh);
    if (!mounted) return null;
    setState(() => _mode = _Mode.list);
    if (changed && old.id == _selectedId) await _switchTo(fresh);
    return null;
  }

  Future<String?> _saveNew(RouterFormValues values) async {
    final parsed = parseRouterAddress(values.address);
    if (!parsed.isValid) {
      return parsed.error ?? "That address doesn't look right.";
    }
    final host = parsed.hostWithPort;
    if (_taken(host, values.user, values.https)) {
      return 'That router is already in your list.';
    }
    final previous = ref.read(activeSessionProvider) != null
        ? _selectedId
        : null;
    _error = null;
    Future<SignInResult> run(String? password) => _backend.signIn(
      values.address,
      values.user,
      password ?? values.password,
      name: values.name,
      https: values.https,
    );
    final first = await run(null);
    final added = _all.where(
      (r) =>
          r.host == host &&
          r.username == values.user &&
          r.https == values.https,
    );
    final target = added.isEmpty ? null : added.first;
    final done = await _handle(first, target, run);
    if (done) return null;
    if (target != null && mounted) {
      await _routers.remove(target.id);
      if (previous != null) {
        await _restore(previous, target.id);
      }
    }
    final message = _error;
    _error = null;
    if (!mounted) return null;
    return message ?? "Couldn't sign in. Check the address and password.";
  }

  Future<void> _backup() async {
    try {
      final saved = await exportProfiles(
        ref.read(routerStoreProvider),
        demo: ref.read(reviewerProvider),
      );
      if (saved == null || !mounted) return;
      setState(
        () => _note =
            'Saved as ${saved.path.split(RegExp(r'[\\/]')).last}. It holds '
            'passwords, so keep it private.',
      );
    } catch (error) {
      if (mounted) setState(() => _note = "Couldn't save the backup: $error");
    }
  }

  Future<void> _restoreBackup() async {
    final result = await importProfilesFromFile(
      ref.read(routerStoreProvider),
      demo: ref.read(reviewerProvider),
    );
    if (!mounted) return;
    ref.invalidate(routersProvider);
    setState(() {
      _note = result.ok
          ? 'Added ${result.added}, updated ${result.updated}.'
          : result.problem ?? "Couldn't read that backup.";
    });
  }

  @override
  Widget build(BuildContext context) {
    final routers = ref.watch(routersProvider).valueOrNull;
    final all = routers?.routers ?? const <RouterTarget>[];
    if (_mode == _Mode.add) {
      return RouterForm(
        title: 'Add a router',
        saveLabel: 'Connect',
        onSave: _saveNew,
      );
    }
    final editing = _editing;
    if (_mode == _Mode.edit && editing != null) {
      return RouterForm(
        title: 'Change ${_label(editing)}',
        saveLabel: 'Save',
        initial: _valuesOf(editing),
        httpsWorked: editing.httpsWorked,
        onSave: (values) => _saveEdit(editing, values),
      );
    }
    final demo = ref.watch(reviewerProvider);
    final notes = _note;
    return RoutersView(
      routers: [
        for (final router in all)
          RouterEntry(
            id: router.id,
            name: _label(router),
            line: _line(router),
            selected: router.id == routers?.selectedId,
          ),
      ],
      switchingId: _switchingId,
      error: _error,
      note: notes,
      onSelect: (id) => _switchTo(all.firstWhere((r) => r.id == id)),
      onAction: (id, action) {
        final router = all.firstWhere((r) => r.id == id);
        switch (action) {
          case RouterAction.rename:
            _rename(router);
          case RouterAction.edit:
            setState(() {
              _editing = router;
              _mode = _Mode.edit;
            });
          case RouterAction.remove:
            _remove(router);
        }
      },
      onAdd: () => setState(() => _mode = _Mode.add),
      onUseHttp: _httpsOnlyId == null ? null : _useHttp,
      onBackup: demo || all.isEmpty ? null : _backup,
      onRestore: demo ? null : _restoreBackup,
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.start, required this.hint});

  final String start;
  final String hint;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.start,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: context.ks.sheet,
    title: const Text('Rename router'),
    content: TextField(
      controller: _text,
      autofocus: true,
      decoration: InputDecoration(
        hintText: widget.hint,
        helperText: 'Leave empty to use the model name',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _text.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}
