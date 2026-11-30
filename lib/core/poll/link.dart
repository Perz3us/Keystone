import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';

enum LinkState { connected, reconnecting, disconnected }

class LinkNotifier extends Notifier<LinkState> {
  static const int _failuresToDrop = 2;

  String? _routerId;
  String? _signedInBefore;
  int _failures = 0;

  @override
  LinkState build() {
    ref.listen<AsyncValue<SessionState>>(sessionProvider, (_, next) {
      final seen = next.valueOrNull;
      if (seen is SessionSignedIn) _signedInBefore = seen.routerId;
    });
    final id = ref.watch(activeRouterIdProvider);
    final session = ref.watch(sessionProvider).valueOrNull;
    if (id != _routerId) {
      _routerId = id;
      if (_signedInBefore != id) _signedInBefore = null;
      _failures = 0;
    }
    return _derive(session);
  }

  LinkState _derive(SessionState? session) {
    if (session is SessionSigningIn && session.routerId == _signedInBefore) {
      return LinkState.reconnecting;
    }
    if (session is SessionFailed && _isOffline(session.error)) {
      return LinkState.disconnected;
    }
    return _failures >= _failuresToDrop
        ? LinkState.disconnected
        : LinkState.connected;
  }

  bool _isOffline(CoreError error) =>
      error.kind == CoreErrorKind.unreachable ||
      error.kind == CoreErrorKind.timeout;

  void ok(String? routerId) {
    if (routerId != _routerId) return;
    _failures = 0;
    state = _derive(ref.read(sessionProvider).valueOrNull);
  }

  void failed(String? routerId) {
    if (routerId != _routerId) return;
    _failures++;
    state = _derive(ref.read(sessionProvider).valueOrNull);
  }
}

final linkProvider = NotifierProvider<LinkNotifier, LinkState>(
  LinkNotifier.new,
);
