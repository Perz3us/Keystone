// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/routers/router_store.dart';

enum PasswordStep {
  idle(busy: false, settled: false),
  checking(busy: true, settled: false),
  sending(busy: true, settled: false),
  signingIn(busy: true, settled: false),
  verifying(busy: true, settled: false),
  storing(busy: true, settled: false),
  done(busy: false, settled: false),
  notStored(busy: false, settled: true),
  unsure(busy: false, settled: true),
  failed(busy: false, settled: false);

  const PasswordStep({required this.busy, required this.settled});

  final bool busy;
  final bool settled;
}

class PasswordOutcome {
  const PasswordOutcome(this.step, [this.message]);

  const PasswordOutcome.refused(String this.message)
    : step = PasswordStep.failed;

  final PasswordStep step;
  final String? message;

  bool get changedOnRouter =>
      step == PasswordStep.done || step == PasswordStep.notStored;
}

typedef OpenSession = Future<Session?> Function(RouterTarget router);

Future<Session?> _signInFresh(ProviderContainer c, RouterTarget router) async {
  final guard = TlsGuard(c.read(routerStoreProvider).pins);
  final session = Session(
    target: router,
    login: Login(guard: guard),
    guard: guard,
  );
  try {
    await session.signIn();
    return session;
  } catch (_) {
    session.close();
    return null;
  }
}

RouterTarget _withPassword(RouterTarget r, String password) =>
    RouterTarget.fromJson({...r.toJson(), 'password': password});

String? _refusalText(CoreError e) => switch (e.kind) {
  CoreErrorKind.denied => 'This account isn’t allowed to change the password.',
  CoreErrorKind.ubus => 'The router answered with error ${e.ubusStatus}.',
  CoreErrorKind.notFound => 'The router answered with error 4.',
  CoreErrorKind.methodMissing => 'The router answered with error 3.',
  _ => null,
};

class PasswordUpdater {
  PasswordUpdater(this._container, {OpenSession? open})
    : _open = open ?? ((router) => _signInFresh(_container, router));

  final ProviderContainer _container;
  final OpenSession _open;

  Future<PasswordOutcome> apply({
    required String current,
    required String next,
    void Function(PasswordStep step)? onStep,
  }) async {
    if (_container.read(reviewerProvider)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return const PasswordOutcome(PasswordStep.done);
    }
    final router = _container.read(routersProvider).valueOrNull?.selected;
    if (router == null) {
      return const PasswordOutcome.refused('Pick a router first.');
    }
    if (current != router.password) {
      return const PasswordOutcome.refused(
        'That isn’t the password saved for this router.',
      );
    }
    if (next.isEmpty) {
      return const PasswordOutcome.refused('Enter a new password.');
    }
    if (next == current) {
      return const PasswordOutcome.refused(
        'Pick a password that’s different from the current one.',
      );
    }
    final session = _container.read(activeSessionProvider);
    if (session == null) {
      return const PasswordOutcome.refused(
        'Keystone isn’t signed in to the router.',
      );
    }
    return _container
        .read(writeQueueProvider)
        .run(() => _swap(session, router, next, onStep));
  }

  Future<PasswordOutcome> _swap(
    Session session,
    RouterTarget router,
    String next,
    void Function(PasswordStep step)? onStep,
  ) async {
    session.pinSession();
    try {
      onStep?.call(PasswordStep.sending);
      try {
        final reply = await session.call('luci', 'setPassword', {
          'username': router.username,
          'password': next,
        });
        if (reply.containsKey('result') && reply['result'] != true) {
          return const PasswordOutcome.refused(
            'The router refused the new password.',
          );
        }
      } on CoreError catch (e) {
        final text = _refusalText(e);
        if (text != null) return PasswordOutcome.refused(text);
      }
      onStep?.call(PasswordStep.signingIn);
      await session.signOut();
      final withNew = await _open(_withPassword(router, next));
      var works = false;
      if (withNew != null) {
        onStep?.call(PasswordStep.verifying);
        try {
          await withNew.call('system', 'board', const {});
          works = true;
        } catch (_) {}
        await withNew.signOut();
      }
      if (!works) return await _explainFailure(router, withNew == null);
      onStep?.call(PasswordStep.storing);
      if (!await store(router, next)) {
        return const PasswordOutcome(
          PasswordStep.notStored,
          'The router has the new password, but this phone couldn’t store it.',
        );
      }
      return const PasswordOutcome(PasswordStep.done);
    } catch (e) {
      return PasswordOutcome.refused("Couldn't finish: $e");
    } finally {
      session.unpinSession();
    }
  }

  Future<PasswordOutcome> _explainFailure(
    RouterTarget router,
    bool newSignInFailed,
  ) async {
    final withOld = await _open(router);
    if (withOld == null) {
      return PasswordOutcome(
        PasswordStep.unsure,
        newSignInFailed
            ? 'Couldn’t confirm the change. Your saved sign-in is unchanged.'
            : 'The router didn’t confirm the new password.',
      );
    }
    await withOld.signOut();
    await _signBackIn(router.id);
    return PasswordOutcome.refused(
      newSignInFailed
          ? 'The router didn’t apply the change.'
          : 'The new password didn’t pass the check.',
    );
  }

  Future<bool> store(RouterTarget router, String password) async {
    try {
      await _container
          .read(routersProvider.notifier)
          .save(_withPassword(router, password));
    } catch (_) {
      return false;
    }
    await _signBackIn(router.id);
    return true;
  }

  Future<void> _signBackIn(String id) => _container
      .read(sessionProvider.notifier)
      .signIn(routerId: id)
      .then((_) {}, onError: (Object _) {});
}
