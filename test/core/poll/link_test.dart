import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/poll/link.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import '../../support/reviewer.dart';

class _Session extends SessionNotifier {
  @override
  SessionState build() => const SessionSignedOut();

  void put(SessionState next) => state = AsyncData<SessionState>(next);
}

RouterTarget _router(String id) => RouterTarget(
  id: id,
  host: '10.0.0.1',
  username: 'root',
  password: '',
  https: false,
);

SessionSignedIn _signedIn(String id) {
  final guard = TlsGuard(PinStore(MemoryKeyValueStore()));
  final target = _router(id);
  return SessionSignedIn(
    target,
    Session(
      target: target,
      login: Login(guard: guard),
      guard: guard,
    ),
  );
}

void main() {
  late ProviderContainer container;

  _Session session() => container.read(sessionProvider.notifier) as _Session;
  LinkNotifier link() => container.read(linkProvider.notifier);
  LinkState now() => container.read(linkProvider);

  setUp(() {
    container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(_Session.new),
        reviewerAs(false),
      ],
    );
    container.listen(linkProvider, (_, _) {});
    session().put(_signedIn('r1'));
  });

  tearDown(() => container.dispose());

  test('one failed poll stays connected, two drop the link', () {
    link().failed('r1');
    expect(now(), LinkState.connected);
    link().failed('r1');
    expect(now(), LinkState.disconnected);
    link().ok('r1');
    expect(now(), LinkState.connected);
  });

  test('a success between failures starts the count again', () {
    link().failed('r1');
    link().ok('r1');
    link().failed('r1');
    expect(now(), LinkState.connected);
  });

  test('reports for another router are ignored', () {
    link().failed('other');
    link().failed('other');
    expect(now(), LinkState.connected);
  });

  test('changing router resets the link', () {
    link().failed('r1');
    link().failed('r1');
    expect(now(), LinkState.disconnected);
    session().put(_signedIn('r2'));
    expect(now(), LinkState.connected);
    link().failed('r1');
    link().failed('r1');
    expect(now(), LinkState.connected);
  });

  test('signing in again after being signed in is reconnecting', () {
    session().put(SessionSigningIn(_router('r1')));
    expect(now(), LinkState.reconnecting);
    session().put(_signedIn('r1'));
    expect(now(), LinkState.connected);
  });

  test('signing in to a router not shown before is not reconnecting', () {
    session().put(SessionSigningIn(_router('r9')));
    expect(now(), LinkState.connected);
  });

  test('an unreachable failed session is disconnected', () {
    session().put(
      SessionFailed(CoreError.unreachable(), router: _router('r1')),
    );
    expect(now(), LinkState.disconnected);
  });
}
