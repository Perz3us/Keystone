// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/screens/main_screen.dart';
import 'package:keystone/screens/sign_in/opening_animation.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/utils/fingerprints.dart';
import 'package:keystone/utils/logger.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  final Completer<void> _held = Completer<void>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    try {
      final results = await Future.wait<Object?>([
        _held.future,
        ref.read(reviewerProvider.notifier).load(),
        ref.read(routersProvider.future),
        Fingerprints.instance.load(),
      ]);
      if (!mounted) return;
      if (results[1] == true) {
        _replaceWith(const MainScreen());
        return;
      }
      await _toSignIn(results[2] as RoutersState);
    } catch (e, stack) {
      Logger.exception('Splash start-up failed', e, stack);
      if (mounted) _fade(const SignInScreen());
    }
  }

  Future<void> _toSignIn(RoutersState routers) async {
    var page = savedSignIn(routers);
    if (page.address == null && routers.routers.isEmpty) {
      final (address, user, password) = await _oldLogin();
      page = SignInScreen(
        address: address,
        username: user,
        password: password,
        autoConnect: address != null && address.isNotEmpty && password != null,
      );
    }
    if (!mounted) return;
    _fade(page);
  }

  Future<(String?, String?, String?)> _oldLogin() async {
    try {
      final store = ref.read(keyValueStoreProvider);
      final address = await store.read('ipAddress');
      final user = await store.read('username');
      final password = await store.read('password');
      final selected = await store.read(RouterStore.selectedKey) ?? '';
      final demo =
          address == demoRouter.host &&
          user == 'root' &&
          (password ?? '').isEmpty &&
          (selected == demoRouter.id || selected.startsWith('reviewer://'));
      if (demo ||
          address == null ||
          address.isEmpty ||
          user == null ||
          password == null) {
        return (null, null, null);
      }
      return (address, user, password);
    } catch (_) {
      return (null, null, null);
    }
  }

  void _replaceWith(Widget page) => Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute<void>(builder: (_) => page),
    (_) => false,
  );

  void _fade(Widget page) {
    final still = MediaQuery.disableAnimationsOf(context);
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: still
            ? Duration.zero
            : const Duration(milliseconds: 300),
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => page,
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: const Cubic(0.25, 1, 0.5, 1),
          ),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => OpeningAnimation(
    onHoldDone: () {
      if (!_held.isCompleted) _held.complete();
    },
  );
}

SignInScreen savedSignIn(RoutersState routers) {
  final real = routers.routers.where((r) => r.id != demoRouter.id);
  final saved =
      real.where((r) => r.id == routers.selectedId).firstOrNull ??
      real.firstOrNull;
  if (saved == null) return const SignInScreen();
  return SignInScreen(
    address: saved.host,
    username: saved.username,
    password: saved.password,
    autoConnect: saved.host.isNotEmpty,
  );
}
