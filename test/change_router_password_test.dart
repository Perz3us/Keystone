import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/widgets/change_router_password_dialog.dart';
import 'package:keystone/widgets/password_strength_meter.dart';
import 'package:keystone/widgets/router_password.dart';

import 'noobwrt/noob_fakes.dart';
import 'support/reviewer.dart';

class _Live extends FakeSession {
  _Live(super.handler);

  int pins = 0;
  int signOuts = 0;

  @override
  void pinSession() => pins++;

  @override
  void unpinSession() => pins--;

  @override
  Future<void> signOut() async => signOuts++;
}

class _Sessions extends SessionNotifier {
  final List<String?> signIns = [];

  @override
  SessionState build() => const SessionSignedOut();

  @override
  Future<void> signIn({String? routerId}) async => signIns.add(routerId);
}

class _Store extends MemoryKeyValueStore {
  _Store(super.initial);

  bool broken = false;

  @override
  Future<void> write(String key, String value) async {
    if (broken) throw Exception('disk full');
    return super.write(key, value);
  }
}

Future<Json> _ok(String o, String m, Json p) async => const {};

void main() {
  late _Store kv;
  late _Live live;
  late _Sessions sessions;
  late ProviderContainer c;
  var oldWorks = true;
  var newWorks = true;
  var checkFails = false;

  ProviderContainer make({bool demo = false}) {
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        reviewerAs(demo),
        activeSessionProvider.overrideWithValue(live),
        writeQueueProvider.overrideWithValue(WriteQueue()),
        sessionProvider.overrideWith(() => sessions),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  PasswordUpdater changer() => PasswordUpdater(
    c,
    open: (router) async {
      final works = router.password == 'NewPass123!' ? newWorks : oldWorks;
      if (!works) return null;
      return _Live(
        checkFails && router.password == 'NewPass123!'
            ? (_, _, _) async => throw CoreError.denied()
            : _ok,
      );
    },
  );

  Future<RouterTarget?> saved() async =>
      (await c.read(routerStoreProvider).list()).firstOrNull;

  Future<void> start([Handler handler = _ok]) async {
    live = _Live(handler);
    c = make();
    await c.read(routersProvider.future);
  }

  setUp(() async {
    kv = _Store({
      'routers': jsonEncode([
        {
          'id': 'r1',
          'ipAddress': '192.168.1.1',
          'username': 'root',
          'password': 'OldPass123',
          'useHttps': false,
          'custom': 'kept',
        },
      ]),
      'selectedRouterId': 'r1',
    });
    sessions = _Sessions();
    oldWorks = true;
    newWorks = true;
    checkFails = false;
    await start();
  });

  Future<PasswordOutcome> change([PasswordUpdater? w]) =>
      (w ?? changer()).apply(current: 'OldPass123', next: 'NewPass123!');

  test('bad input is refused before anything is sent', () async {
    final w = changer();
    Future<String?> text(String now, String next) async =>
        (await w.apply(current: now, next: next)).message;
    expect(
      await text('nope', 'NewPass123!'),
      'That isn’t the password saved for this router.',
    );
    expect(await text('OldPass123', ''), 'Enter a new password.');
    expect(
      await text('OldPass123', 'OldPass123'),
      'Pick a password that’s different from the current one.',
    );
    expect(live.calls, isEmpty);
  });

  test('a change signs in with the new one, saves it and re-signs', () async {
    final steps = <PasswordStep>[];
    final r = await changer().apply(
      current: 'OldPass123',
      next: 'NewPass123!',
      onStep: steps.add,
    );
    expect(r.step, PasswordStep.done);
    expect(steps, [
      PasswordStep.sending,
      PasswordStep.signingIn,
      PasswordStep.verifying,
      PasswordStep.storing,
    ]);
    expect(live.calls, ['luci setPassword']);
    expect(live.signOuts, 1);
    expect(live.pins, 0);
    final router = await saved();
    expect(router?.password, 'NewPass123!');
    expect(router?.raw['custom'], 'kept');
    expect(sessions.signIns, ['r1']);
  });

  test('a refusal keeps the old password and session', () async {
    await start((_, _, _) async => {'result': false});
    final r = await change();
    expect(r.step, PasswordStep.failed);
    expect(r.message, 'The router refused the new password.');
    expect(live.signOuts, 0);
    expect(live.pins, 0);
    expect((await saved())?.password, 'OldPass123');
  });

  test('a denied call says so', () async {
    await start((_, _, _) async => throw CoreError.denied());
    expect(
      (await change()).message,
      'This account isn’t allowed to change the password.',
    );
  });

  test('the old password still working means nothing changed', () async {
    newWorks = false;
    final r = await change();
    expect(r.step, PasswordStep.failed);
    expect(r.message, 'The router didn’t apply the change.');
    expect((await saved())?.password, 'OldPass123');
    expect(sessions.signIns, ['r1']);
  });

  test('a new password that fails its check reports that', () async {
    checkFails = true;
    final r = await change();
    expect(r.message, 'The new password didn’t pass the check.');
    expect((await saved())?.password, 'OldPass123');
  });

  test('neither password working is unsure', () async {
    newWorks = false;
    oldWorks = false;
    final r = await change();
    expect(r.step, PasswordStep.unsure);
    expect(
      r.message,
      'Couldn’t confirm the change. Your saved sign-in is unchanged.',
    );
  });

  test('a phone that cannot save gets the warning and a retry', () async {
    kv.broken = true;
    final w = changer();
    final r = await change(w);
    expect(r.step, PasswordStep.notStored);
    expect(r.changedOnRouter, isTrue);
    kv.broken = false;
    final router = c.read(routersProvider).valueOrNull!.selected!;
    expect(await w.store(router, 'NewPass123!'), isTrue);
    expect((await saved())?.password, 'NewPass123!');
  });

  test('the demo changes nothing', () async {
    c = make(demo: true);
    final r = await changer().apply(current: 'x', next: 'y');
    expect(r.step, PasswordStep.done);
    expect(live.calls, isEmpty);
  });

  testWidgets('the strength meter grades a password and fills its bars', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: StrengthBar(password: 'short')),
      ),
    );
    expect(find.byType(StrengthBar), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: StrengthBar(password: 'MyStr0ng!P@ssword')),
      ),
    );
    expect(find.text('Very strong'), findsOneWidget);
  });

  testWidgets('the change waits for matching, long-enough passwords', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ChangeRouterPasswordDialog()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Router password'), findsOneWidget);
    final fields = find.byType(TextField);
    FilledButton button() =>
        tester.widget(find.widgetWithText(FilledButton, 'Change'));
    expect(button().onPressed, isNull);

    await tester.enterText(fields.at(0), 'OldPass123');
    await tester.enterText(fields.at(1), 'NewPassword123!');
    await tester.enterText(fields.at(2), 'Different123!');
    await tester.pump();
    expect(find.text("The two new passwords don't match."), findsOneWidget);
    expect(button().onPressed, isNull);

    await tester.enterText(fields.at(1), 'abc');
    await tester.enterText(fields.at(2), 'abc');
    await tester.pump();
    expect(find.text('Use a short password anyway'), findsOneWidget);
    expect(button().onPressed, isNull);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(button().onPressed, isNotNull);

    await tester.enterText(fields.at(1), 'OldPass123');
    await tester.enterText(fields.at(2), 'OldPass123');
    await tester.pump();
    expect(find.text("That's the password you have now."), findsOneWidget);
    expect(button().onPressed, isNull);
  });
}
