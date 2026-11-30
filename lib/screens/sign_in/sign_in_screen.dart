// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/config/app_config.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/router/router_lights.dart';
import 'package:keystone/widgets/local_network_permission_dialog.dart';
import 'package:keystone/screens/main_screen.dart';
import 'package:keystone/screens/routers/routers_sheet.dart';
import 'package:keystone/screens/sign_in/cert_sheet.dart';
import 'package:keystone/screens/sign_in/password_sheet.dart';
import 'package:keystone/screens/sign_in/reviewer_mode_dialog.dart';
import 'package:keystone/screens/sign_in/sign_in_help_screen.dart';
import 'package:keystone/utils/error_words.dart';
import 'package:keystone/utils/router_support.dart';
import 'package:keystone/utils/url_parser.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/widgets/keystone/keystone_mark.dart';
import 'package:keystone/widgets/keystone/router_drawing.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

sealed class SignInResult {
  const SignInResult();

  const factory SignInResult.ok() = SignInOk;
  const factory SignInResult.wrongPassword() = SignInWrongPassword;
  const factory SignInResult.notOpenWrt() = SignInNotOpenWrt;
  const factory SignInResult.cert(CoreError error) = SignInCert;
  const factory SignInResult.unreachable(CoreError error, {bool httpsOnly}) =
      SignInUnreachable;
  const factory SignInResult.failed(String message) = SignInFailed;
}

final class SignInOk extends SignInResult {
  const SignInOk();
}

final class SignInWrongPassword extends SignInResult {
  const SignInWrongPassword();
}

final class SignInNotOpenWrt extends SignInResult {
  const SignInNotOpenWrt();
}

final class SignInCert extends SignInResult {
  const SignInCert(this.error);

  final CoreError error;
}

final class SignInUnreachable extends SignInResult {
  const SignInUnreachable(this.error, {this.httpsOnly = false});

  final CoreError error;
  final bool httpsOnly;
}

final class SignInFailed extends SignInResult {
  const SignInFailed(this.message);

  final String message;
}

abstract class SignInBackend {
  RouterTarget? get savedRouter;
  Future<SignInResult> signIn(String address, String user, String password);
  Future<RouterLights> readLights();
  Future<String?> detectGatewayIp();
  Future<void> enableReviewerMode();
  Future<void> useHttp(String routerId);
}

Future<RouterLights> readRouterLights(Session? session) {
  if (session == null) return Future.value(RouterLights.unlit);
  return RouterLightsService(
    (object, method, params) => session.call(object, method, params),
  ).read();
}

String _nameFrom(String? name, String? modelName) {
  final own = name?.trim();
  if (own != null && own.isNotEmpty) return own;
  final words = (modelName ?? '').split(RegExp(r'\s+')).reversed;
  for (final word in words) {
    if (word.contains(RegExp('[0-9]'))) return word;
  }
  return 'Your router';
}

String targetDisplayName(RouterTarget? router) =>
    _nameFrom(router?.name, router?.model);

bool _homeLink(String name) {
  final n = name.toLowerCase();
  if (RegExp('wl|wifi|eth|lan').hasMatch(n)) return true;
  return n.contains('en') && !n.contains('entry');
}

Future<String?> guessGateway() async {
  try {
    final links = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final link in links.where((l) => _homeLink(l.name))) {
      for (final a in link.addresses) {
        if (a.isLoopback || a.type != InternetAddressType.IPv4) continue;
        final parts = a.address.split('.');
        if (parts.length == 4) return '${parts.take(3).join('.')}.1';
      }
    }
  } catch (_) {}
  return null;
}

class CoreSignInBackend implements SignInBackend {
  CoreSignInBackend(this._container);

  final ProviderContainer _container;

  @override
  RouterTarget? get savedRouter =>
      _container.read(routersProvider).valueOrNull?.selected;

  @override
  Future<String?> detectGatewayIp() => guessGateway();

  @override
  Future<RouterLights> readLights() =>
      readRouterLights(_container.read(activeSessionProvider));

  @override
  Future<void> enableReviewerMode() =>
      _container.read(reviewerProvider.notifier).set(true);

  @override
  Future<void> useHttp(String routerId) async {
    final routers = _container.read(routersProvider.notifier);
    for (final entry
        in _container.read(routersProvider).valueOrNull?.routers ??
            const <RouterTarget>[]) {
      if (entry.id != routerId) continue;
      await routers.save(
        RouterTarget.fromJson(<String, Object?>{
          ...entry.toJson(),
          'useHttps': false,
          'httpsWorked': false,
        }),
      );
    }
  }

  Future<RouterTarget?> _prepare(
    String address,
    String user,
    String password,
    String? name,
    bool? forceHttps,
  ) async {
    final parsed = parseRouterAddress(address);
    if (!parsed.isValid) return null;
    final host = parsed.hostWithPort;
    final routers = _container.read(routersProvider.notifier);
    final all = _container.read(routersProvider).valueOrNull?.routers ?? [];
    RouterTarget? existing;
    for (final entry in all) {
      if (entry.host == host && entry.username == user) existing = entry;
    }
    final typedHttps = address.trim().toLowerCase().startsWith('https://');
    final https =
        forceHttps ?? (typedHttps || (existing?.https ?? parsed.useHttps));
    final secret = password.isEmpty ? existing?.password ?? '' : password;
    final String id;
    if (existing != null) {
      id = existing.id;
      final changed =
          existing.password != secret ||
          existing.https != https ||
          (name != null && name.trim().isNotEmpty && existing.name != name);
      if (changed) {
        await routers.save(
          RouterTarget.fromJson(<String, Object?>{
            ...existing.toJson(),
            'password': secret,
            'useHttps': https,
            if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
          }),
        );
      }
    } else {
      id = '${https ? 'https' : 'http'}://$host-$user';
      await routers.add(
        RouterTarget(
          id: id,
          host: host,
          username: user,
          password: secret,
          https: https,
          name: name == null || name.trim().isEmpty ? null : name.trim(),
        ),
      );
    }
    await routers.select(id);
    return _container
        .read(routersProvider)
        .valueOrNull
        ?.routers
        .where((r) => r.id == id)
        .firstOrNull;
  }

  @override
  Future<SignInResult> signIn(
    String address,
    String user,
    String password, {
    String? name,
    bool? https,
  }) async {
    final router = await _prepare(address, user, password, name, https);
    if (router == null) return const SignInResult.failed(_badAddress);
    try {
      await _container
          .read(sessionProvider.notifier)
          .signIn(routerId: router.id);
    } catch (error) {
      return _fromError(error, router);
    }
    return _finish(router);
  }

  Future<SignInResult> trust(CertInfo info) async {
    final router = _container.read(routersProvider).valueOrNull?.selected;
    try {
      await _container.read(sessionProvider.notifier).acceptCert(info);
    } catch (error) {
      return _fromError(error, router);
    }
    return router == null ? const SignInResult.ok() : _finish(router);
  }

  SignInResult _fromError(Object error, RouterTarget? router) {
    if (error is! CoreError) return SignInResult.failed(errorWords(error));
    switch (error.kind) {
      case CoreErrorKind.wrongPassword:
        return const SignInResult.wrongPassword();
      case CoreErrorKind.certUntrusted:
      case CoreErrorKind.certChanged:
        return SignInResult.cert(error);
      case CoreErrorKind.unreachable:
      case CoreErrorKind.timeout:
        return SignInResult.unreachable(
          error,
          httpsOnly: router != null && router.https && router.httpsWorked,
        );
      default:
        return SignInResult.failed(errorWords(error));
    }
  }

  Future<SignInResult> _finish(RouterTarget router) async {
    final session = _container.read(activeSessionProvider);
    if (session == null) return const SignInResult.failed(_badAddress);
    Map<String, Object?>? board;
    var answered = false;
    try {
      board = await session.call('system', 'board', const {});
      answered = true;
    } on CoreError catch (error) {
      answered = const {
        CoreErrorKind.denied,
        CoreErrorKind.notFound,
        CoreErrorKind.methodMissing,
        CoreErrorKind.ubus,
      }.contains(error.kind);
    }
    if (!looksLikeOpenWrt(answered ? [board == null ? 1 : 0, board] : null)) {
      await _container.read(sessionProvider.notifier).signOut();
      return const SignInResult.notOpenWrt();
    }
    final boardModel = board?['model'];
    final boardHost = board?['hostname'];
    final newModel = boardModel is String && boardModel.isNotEmpty
        ? boardModel
        : router.model;
    final newHost = boardHost is String && boardHost.isNotEmpty
        ? boardHost
        : router.hostname;
    if (newModel != router.model || newHost != router.hostname) {
      await _container
          .read(routersProvider.notifier)
          .save(
            RouterTarget.fromJson(<String, Object?>{
              ...router.toJson(),
              'lastKnownModel': newModel,
              'lastKnownHostname': newHost,
            }),
          );
    }
    return const SignInResult.ok();
  }
}

const String _badAddress = "That address doesn't look right.";

const String _noLocalNetwork =
    'Keystone needs local network access to reach the router. Allow it in '
    'Android Settings, Apps, Keystone, Permissions.';

const String _noAnswer =
    "Couldn't reach the router. Check you're on its Wi-Fi.";

const String _httpsOnlyText =
    "This router worked over https before and isn't answering over https "
    "now. Keystone won't switch to the less safe http by itself.";

const String _notOpenWrtText =
    "This doesn't look like an OpenWrt router. Keystone works with OpenWrt "
    'and builds based on it, like NoobWRT or ImmortalWrt, with LuCI '
    'installed.';

enum _Stage { ready, connecting, signedIn }

class SignInScreen extends StatefulWidget {
  const SignInScreen({
    super.key,
    this.address,
    this.username,
    this.password,
    this.autoConnect = false,
    this.backend,
    this.lightStep = const Duration(milliseconds: 180),
    this.onSignedIn,
    this.askPermission,
  });

  final String? address;
  final String? username;
  final String? password;
  final bool autoConnect;
  final SignInBackend? backend;
  final Duration lightStep;
  final ValueChanged<BuildContext>? onSignedIn;
  final Future<bool> Function(BuildContext context)? askPermission;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final SignInBackend _backend =
      widget.backend ??
      CoreSignInBackend(ProviderScope.containerOf(context, listen: false));

  _Stage _stage = _Stage.ready;
  int _attempt = 0;
  String? _error;
  bool _httpsOnly = false;
  String? _gateway;
  String? _address;
  String? _user;
  String? _password;
  int _lit = 0;
  RouterLights _lights = RouterLights.unlit;
  Timer? _hold;

  @override
  void initState() {
    super.initState();
    _address = widget.address;
    _user = widget.username;
    _password = widget.password;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_findGateway());
      if (widget.autoConnect) unawaited(_connect());
    });
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  Future<void> _findGateway() async {
    final found = await _backend.detectGatewayIp();
    if (!mounted) return;
    setState(() {
      _gateway = found;
      final noAddress = (_address ?? '').isEmpty;
      if (noAddress && _backend.savedRouter == null) _address = found;
    });
  }

  String get _addressNow => _address ?? _backend.savedRouter?.host ?? '';
  String get _userNow => _user ?? _backend.savedRouter?.username ?? 'root';
  String get _passwordNow => _password ?? _backend.savedRouter?.password ?? '';

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _fail(String text, {bool httpsOnly = false}) {
    setState(() {
      _stage = _Stage.ready;
      _error = text;
      _httpsOnly = httpsOnly;
    });
  }

  Future<void> _connect() async {
    final n = ++_attempt;
    setState(() {
      _stage = _Stage.connecting;
      _error = null;
      _httpsOnly = false;
    });
    final allowed = await (widget.askPermission ?? askLocalNetwork)(context);
    if (!mounted || n != _attempt) return;
    if (!allowed) {
      _fail(_noLocalNetwork);
      return;
    }
    final result = await _backend.signIn(_addressNow, _userNow, _passwordNow);
    if (!mounted || n != _attempt) return;
    await _apply(result, n);
  }

  Future<void> _apply(SignInResult result, int n) async {
    switch (result) {
      case SignInOk():
        await _enter(n);
      case SignInWrongPassword():
        setState(() => _stage = _Stage.ready);
        await _askPassword();
      case SignInNotOpenWrt():
        _fail(_notOpenWrtText);
      case SignInCert(:final error):
        setState(() => _stage = _Stage.ready);
        await _askCert(error);
      case SignInUnreachable(:final httpsOnly):
        _fail(httpsOnly ? _httpsOnlyText : _noAnswer, httpsOnly: httpsOnly);
      case SignInFailed(:final message):
        _fail(message);
    }
  }

  Future<void> _askPassword() {
    return showPasswordSheet(
      context,
      user: _userNow,
      onChangeUser: _otherRouter,
      onShowReset: () => _help(openReset: true),
      onSubmit: (typed) async {
        final n = ++_attempt;
        final result = await _backend.signIn(_addressNow, _userNow, typed);
        if (!mounted || n != _attempt) return true;
        if (result is SignInWrongPassword) return false;
        _password = typed;
        await _apply(result, n);
        return true;
      },
    );
  }

  Future<void> _askCert(CoreError error) async {
    final trusted = await showCertSheet(context, error);
    final info = error.certInfo;
    if (!trusted || info == null || !mounted) return;
    final n = ++_attempt;
    setState(() => _stage = _Stage.connecting);
    final backend = _backend;
    final result = backend is CoreSignInBackend
        ? await backend.trust(info)
        : await backend.signIn(_addressNow, _userNow, _passwordNow);
    if (!mounted || n != _attempt) return;
    await _apply(result, n);
  }

  Future<void> _enter(int n) async {
    setState(() => _stage = _Stage.signedIn);
    var lights = RouterLights.unlit;
    try {
      lights = await _backend.readLights().timeout(
        const Duration(milliseconds: 1500),
        onTimeout: () => RouterLights.unlit,
      );
    } catch (_) {}
    if (!mounted || n != _attempt) return;
    if (_still) {
      setState(() {
        _lights = lights;
        _lit = lights.slots.length;
      });
    } else {
      for (var i = 1; i <= lights.slots.length; i++) {
        setState(() {
          _lights = lights;
          _lit = i;
        });
        await Future<void>.delayed(widget.lightStep);
        if (!mounted || n != _attempt) return;
      }
    }
    _goHome();
  }

  void _goHome() {
    final done = widget.onSignedIn;
    if (done != null) {
      done(context);
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      PageRouteBuilder<void>(
        transitionDuration: _still
            ? Duration.zero
            : const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => const MainScreen(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
      (_) => false,
    );
  }

  void _cancel() {
    _attempt++;
    setState(() => _stage = _Stage.ready);
  }

  Future<void> _otherRouter() async {
    await showRoutersSheet(context, fromSignIn: true);
    if (!mounted) return;
    setState(() {
      _address = null;
      _user = null;
      _password = null;
      _error = null;
      _httpsOnly = false;
    });
  }

  Future<void> _help({bool openReset = false}) {
    final label = _nameNow == 'Your router' ? 'router' : _nameNow;
    final address = _addressNow.isEmpty ? '192.168.1.1' : _addressNow;
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SignInHelpScreen(
          routerLabel: label,
          address: address,
          openReset: openReset,
        ),
      ),
    );
  }

  String get _nameNow => targetDisplayName(_backend.savedRouter);

  Future<void> _useHttp() async {
    final id = _backend.savedRouter?.id;
    if (id == null) return;
    await _backend.useHttp(id);
    if (!mounted) return;
    await _connect();
  }

  Future<void> _askReviewer() async {
    if (!await confirmReviewerMode(context)) return;
    await _backend.enableReviewerMode();
    if (mounted) _goHome();
  }

  void _holdStart() {
    _hold?.cancel();
    _hold = Timer(AppConfig.demoModeHoldTime, _askReviewer);
  }

  void _holdEnd() {
    _hold?.cancel();
    _hold = null;
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final scale = MediaQuery.textScalerOf(context);
    return Scaffold(
      backgroundColor: ks.bg,
      body: SafeArea(
        child: Column(
          children: [
            MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: scale.clamp(maxScaleFactor: 1.3)),
              child: _topBar(ks),
            ),
            Expanded(child: _middle(ks)),
            _bottom(ks),
          ],
        ),
      ),
    );
  }

  Widget _topBar(KeystoneColors ks) => SizedBox(
    height: 56,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _holdStart(),
          onPointerUp: (_) => _holdEnd(),
          onPointerCancel: (_) => _holdEnd(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Hero(
                tag: 'keystone-mark',
                child: KeystoneMark(
                  width: 30,
                  stoneColor: ks.tx.withValues(alpha: 0.55),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Keystone',
                style: KeystoneType.bodyStrong(ks.tx).copyWith(fontSize: 17),
              ),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _help,
            icon: Icon(LucideIcons.circleHelp, size: 20, color: ks.tx2),
            label: Text('Help', style: KeystoneType.body(ks.tx2)),
          ),
        ),
      ],
    ),
  );

  Widget _middle(KeystoneColors ks) {
    final saved = _backend.savedRouter;
    final address = _addressNow;
    final local = _gateway != null && _gateway == address;
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxHeight * 0.55 / 1.32).clamp(90.0, 224.0);
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: width * 1.3,
                          height: width * 0.6,
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              colors: [
                                ks.tx.withValues(alpha: 0.10),
                                ks.tx.withValues(alpha: 0),
                              ],
                            ),
                          ),
                        ),
                        RouterDrawing(
                          model: saved?.model,
                          width: width,
                          lights: RouterLights([
                            for (var i = 0; i < 6; i++)
                              i < _lit ? _lights.slots[i] : LightColor.off,
                          ]),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    if (_error != null || local) _statusLine(ks, local),
                    Text(
                      _nameNow,
                      textAlign: TextAlign.center,
                      style: KeystoneType.headline(ks.tx),
                    ),
                    const SizedBox(height: 4),
                    _subline(ks, address),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: KeystoneType.secondary(ks.bad),
                      ),
                    ],
                    if (_httpsOnly)
                      TextButton(
                        onPressed: _useHttp,
                        child: const Text('Use http for this router'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _statusLine(KeystoneColors ks, bool local) {
    final bad = _error != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KsDot(bad ? ks.bad : ks.ok),
          const SizedBox(width: 8),
          Text(
            bad ? "Can't reach it" : 'On this Wi-Fi',
            style: KeystoneType.caption(ks.tx2),
          ),
        ],
      ),
    );
  }

  Widget _subline(KeystoneColors ks, String address) {
    switch (_stage) {
      case _Stage.ready:
        return Text(address, style: KeystoneType.address(ks.tx2));
      case _Stage.connecting:
        return Text('Signing in', style: KeystoneType.address(ks.tx2));
      case _Stage.signedIn:
        return Text.rich(
          TextSpan(
            text: 'Signed in. ',
            children: [
              TextSpan(
                text: 'Checking the internet',
                style: TextStyle(color: ks.okTx, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          style: KeystoneType.address(ks.tx2),
          textAlign: TextAlign.center,
        );
    }
  }

  Widget _bottom(KeystoneColors ks) {
    final busy = _stage != _Stage.ready;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              onPressed: busy ? null : _connect,
              child: busy
                  ? const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Flexible(child: Text('Connecting')),
                      ],
                    )
                  : const Text('Connect'),
            ),
          ),
          const SizedBox(height: 4),
          if (busy)
            _link(ks, 'Cancel', _cancel)
          else
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _link(ks, 'Use a password', _askPassword),
                Text(' · ', style: KeystoneType.secondary(ks.mu)),
                _link(ks, 'Other router', _otherRouter),
              ],
            ),
        ],
      ),
    );
  }

  Widget _link(KeystoneColors ks, String label, VoidCallback onTap) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
      child: Center(
        widthFactor: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            label,
            style: KeystoneType.secondary(
              ks.tx2,
            ).copyWith(decoration: TextDecoration.underline),
          ),
        ),
      ),
    ),
  );
}
