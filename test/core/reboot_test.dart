import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reboot.dart';
import 'package:keystone/core/routers/router_store.dart';

import '../noobwrt/noob_fakes.dart';
import '../support/reviewer.dart';

const _router = RouterTarget(
  id: 'r1',
  host: '192.168.1.1',
  username: 'root',
  password: 'pw',
  https: false,
);

class _Sessions extends SessionNotifier {
  _Sessions(this.session);

  final Session session;
  final signIns = <String?>[];

  @override
  SessionState build() => SessionSignedIn(_router, session);

  @override
  Future<void> signIn({String? routerId}) async => signIns.add(routerId);
}

void main() {
  test('the wait between checks grows as before', () {
    expect(
      [for (var i = 0; i < 12; i++) rebootGap(i).inSeconds],
      [3, 3, 5, 5, 8, 8, 12, 12, 18, 18, 20, 20],
    );
  });

  testWidgets('a reboot waits, finds the router again and signs back in', (
    t,
  ) async {
    final session = FakeSession((o, m, p) async => const {});
    final sessions = _Sessions(session);
    var probes = 0;
    final c = ProviderContainer(
      overrides: [
        reviewerAs(false),
        sessionProvider.overrideWith(() => sessions),
        routerProbeProvider.overrideWithValue((_) async => ++probes > 2),
      ],
    );
    addTearDown(c.dispose);
    final news = <bool>[];
    c.read(rebootProvider.notifier).backOnline.listen(news.add);
    c.read(sessionProvider);
    await t.pump();
    unawaited(c.read(rebootProvider.notifier).reboot());
    await t.pump();
    expect(session.calls, ['system reboot']);
    expect(c.read(rebootProvider), isTrue);
    await t.pump(const Duration(seconds: 29));
    expect(probes, 0);
    for (final s in const [1, 3, 3, 5]) {
      await t.pump(Duration(seconds: s));
    }
    await t.pump();
    expect(probes, 3);
    expect(c.read(rebootProvider), isFalse);
    expect(news, [true]);
    expect(sessions.signIns, ['r1']);
  });

  testWidgets('a router that never comes back gives up after 40 tries', (
    t,
  ) async {
    final sessions = _Sessions(FakeSession((o, m, p) async => const {}));
    var probes = 0;
    final c = ProviderContainer(
      overrides: [
        reviewerAs(false),
        sessionProvider.overrideWith(() => sessions),
        routerProbeProvider.overrideWithValue((_) async {
          probes++;
          return false;
        }),
      ],
    );
    addTearDown(c.dispose);
    final news = <bool>[];
    c.read(rebootProvider.notifier).backOnline.listen(news.add);
    c.read(sessionProvider);
    await t.pump();
    unawaited(c.read(rebootProvider.notifier).reboot());
    for (var i = 0; i < 80; i++) {
      await t.pump(const Duration(seconds: 20));
    }
    expect(probes, rebootTries);
    expect(c.read(rebootProvider), isFalse);
    expect(news, [false]);
    expect(sessions.signIns, isEmpty);
  });

  test('the demo restarts nothing', () async {
    final c = ProviderContainer(overrides: [reviewerAs(true)]);
    addTearDown(c.dispose);
    expect(await c.read(rebootProvider.notifier).reboot(), isTrue);
    expect(c.read(rebootProvider), isFalse);
  });
}
