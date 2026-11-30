import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/screens/wifi/wifi_settings_screen.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/utils/self_device_guard.dart';

import '../../core/t07_support.dart';
import 'wifi_support.dart';

class SpySafe extends SafeApply {
  SpySafe(Ubus ubus)
    : super(
        ubus: ubus,
        pin: () {},
        unpin: () {},
        signIn: () async {},
        sleep: (_) async {},
      );

  final _ticks = StreamController<ApplyPending>.broadcast();

  void emit(ApplyPending p) => _ticks.add(p);
  int keeps = 0;
  int undos = 0;

  @override
  Stream<ApplyPending> get pending => _ticks.stream;

  @override
  void dispose() {
    _ticks.close();
    super.dispose();
  }

  @override
  void keep() => keeps++;

  @override
  void undo() => undos++;
}

Finder switchOf(String title) => find.descendant(
  of: find.ancestor(of: find.text(title), matching: find.byType(InkWell)).first,
  matching: find.byType(Switch),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Harness h;

  setUp(() {
    h = Harness()..setUp();
  });
  tearDown(() => h.tearDown());

  Future<void> open(WidgetTester t, {List<Override> extra = const []}) =>
      h.pump(t, const WifiSettingsScreen(), tab: 0, extra: extra);

  testWidgets('shows networks, radios and the who-can-join rows', (t) async {
    await open(t);
    expect(find.text('Wi-Fi settings'), findsOneWidget);
    expect(
      find.text('Each network, the radios behind them, and who may join.'),
      findsOneWidget,
    );
    expect(find.text('TestHome'), findsOneWidget);
    expect(find.text('5 GHz · WPA2 · 3 devices'), findsOneWidget);
    expect(find.text('TestHome Guest'), findsOneWidget);
    expect(
      find.text('2.4 GHz · No password · 1 device · hidden · guest'),
      findsOneWidget,
    );
    expect(find.text('Add a network'), findsOneWidget);
    expect(find.text('Channel 36 · HE80 · 23 dBm · US'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Guest network settings'), 200);
    expect(find.text('Allow or block devices'), findsOneWidget);
    expect(find.textContaining('only look'), findsNothing);
  });

  testWidgets('loading and error states', (t) async {
    h.source.failWith = CoreError.unreachable();
    await open(t);
    expect(find.text("Couldn't read the Wi-Fi settings."), findsOneWidget);
    h.source.failWith = null;
    await t.tap(find.text('Try again'));
    await settleReal(t);
    expect(find.text('TestHome'), findsOneWidget);
  });

  testWidgets('read-only sign-ins see the note and dead switches', (t) async {
    h.app.admin = false;
    await open(t);
    expect(
      find.text(
        'This sign-in can only look. Sign in as root to change things.',
      ),
      findsOneWidget,
    );
    expect(t.widget<Switch>(find.byType(Switch).first).onChanged, isNull);
  });

  testWidgets('turning a network off asks, then writes', (t) async {
    await open(t);
    await t.tap(switchOf('TestHome'));
    await t.pumpAndSettle();
    expect(find.text('Turn off TestHome?'), findsOneWidget);
    expect(
      find.text('3 devices will lose Wi-Fi, maybe this phone too.'),
      findsOneWidget,
    );
    await t.tap(find.text('Cancel'));
    await settleReal(t);
    expect(h.ubus.sent('uci.set'), isEmpty);
    await t.tap(switchOf('TestHome'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await settleReal(t);
    final set = h.ubus.sent('uci.set').single;
    expect(set['section'], 'default');
    expect(set['values'], {'disabled': '1'});
    expect(h.ubus.sent('uci.apply').single['rollback'], true);
  });

  testWidgets('an unused network turns off with the quiet text', (t) async {
    final data = fixtureData('wifi');
    final nets = [
      for (final n in data['networks'] as List)
        {...(n as Map).cast<String, Object?>(), 'stations': 0},
    ];
    h.source.wifiData = {...data, 'networks': nets};
    await open(t);
    await t.tap(switchOf('TestHome'));
    await t.pumpAndSettle();
    expect(find.text('Nothing is using it right now.'), findsOneWidget);
  });

  testWidgets('the network this phone is on is switched off directly', (
    t,
  ) async {
    fakePhoneAddresses({'192.168.10.21'});
    await open(t);
    await t.tap(switchOf('TestHome'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await settleReal(t);
    expect(h.ubus.sent('uci.apply').single, {'rollback': false});
    expect(
      find.text('Saved. This phone may need to rejoin the Wi-Fi.'),
      findsOneWidget,
    );
  });

  testWidgets('a failed toggle says nothing was changed', (t) async {
    h.ubus.failures['uci.set'] = CoreError.denied();
    await open(t);
    await t.tap(switchOf('TestHome Guest'));
    await settleReal(t);
    expect(
      find.text("The router didn't take that. Nothing was changed."),
      findsOneWidget,
    );
  });

  testWidgets('remove asks, deletes, and reports a failure', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Options for TestHome Guest'));
    await t.pumpAndSettle();
    expect(find.text('Share'), findsOneWidget);
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    expect(find.text('Remove TestHome Guest?'), findsOneWidget);
    expect(
      find.text(
        'Devices on it lose Wi-Fi. The router forgets its name and password.',
      ),
      findsOneWidget,
    );
    h.ubus.failures['uci.delete'] = CoreError.denied();
    await t.tap(find.text('Remove').last);
    await settleReal(t);
    expect(
      find.text("The router didn't remove it. Nothing was changed."),
      findsOneWidget,
    );
    h.ubus.failures.clear();
    await t.tap(find.byTooltip('Options for TestHome Guest'));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove').last);
    await settleReal(t);
    expect(h.ubus.sent('uci.delete').last['section'], 'guest');
    expect(h.ubus.called('uci.apply'), isTrue);
  });

  testWidgets('in reviewer mode a removed network goes without a reload', (
    t,
  ) async {
    h.app.reviewer = true;
    await open(t);
    final before = h.source.wifiCalls;
    await t.tap(find.byTooltip('Options for TestHome Guest'));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove').last);
    await settleReal(t);
    expect(h.source.wifiCalls, before);
    expect(find.byTooltip('Options for TestHome Guest'), findsNothing);
  });

  testWidgets('a pending write shows a spinner and the banner', (t) async {
    await open(t);
    final spy = SpySafe(h.ubus);
    final notifier = h.container.read(wifiApplyProvider('r1').notifier);
    notifier.begin('5 GHz', {'default'}, spy);
    await t.pump();
    expect(find.text('Keep the change to 5 GHz?'), findsNothing);
    spy.emit(const ApplyPending(60, true));
    await t.pump();
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Keep the change to 5 GHz?'), findsOneWidget);
    expect(
      find.text(
        'Check everything still works, then keep it. Undo puts the old settings back.',
      ),
      findsOneWidget,
    );
    expect(find.text('60 s left'), findsOneWidget);
    await t.tap(find.text('Keep it'));
    await t.pump();
    expect(spy.keeps, 1);
    expect(find.text('Kept.'), findsNothing);
    notifier.end(ApplyResult.done);
    await t.pump();
    expect(find.text('Kept.'), findsOneWidget);
    expect(find.text('Keep the change to 5 GHz?'), findsNothing);
  });

  testWidgets('Undo calls the pending apply', (t) async {
    await open(t);
    final spy = SpySafe(h.ubus);
    h.container.read(wifiApplyProvider('r1').notifier).begin('x', {
      'default',
    }, spy);
    spy.emit(const ApplyPending(30, true));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Undo'));
    expect(spy.undos, 1);
  });

  testWidgets('Keep it is hidden for read-only sign-ins', (t) async {
    h.app.admin = false;
    await open(t);
    final spy = SpySafe(h.ubus);
    h.container.read(wifiApplyProvider('r1').notifier).begin('x', {
      'default',
    }, spy);
    spy.emit(const ApplyPending(30, true));
    await t.pump();
    await t.pump();
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('Keep it'), findsNothing);
  });

  group('outcome snackbars', () {
    Future<void> toggleGuest(WidgetTester t) async {
      await t.tap(switchOf('TestHome Guest'));
      await settleReal(t);
    }

    testWidgets('done is quiet for a plain toggle', (t) async {
      await open(t);
      await toggleGuest(t);
      expect(find.byType(SnackBar), findsNothing);
      expect(h.ubus.sent('uci.set').single['values'], {'disabled': '0'});
      expect(h.ubus.called('uci.confirm'), isTrue);
    });

    testWidgets('unprotected', (t) async {
      h.ubus.hasConfirm = false;
      await open(t);
      await toggleGuest(t);
      expect(
        find.text(
          "Saved. This router can't undo changes by itself, so there was no safety net.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('rolled back', (t) async {
      h.ubus.failures['uci.confirm'] = CoreError.ubus(5);
      await open(t);
      await toggleGuest(t);
      expect(
        find.text(
          'The router lost touch with this phone after the change, so it put the old settings back.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('undone from the banner', (t) async {
      h.ubus.failures['session.access'] = CoreError.unreachable();
      await open(t);
      await t.tap(switchOf('TestHome Guest'));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Keep the change to TestHome Guest?'), findsOneWidget);
      await t.tap(find.text('Undo'));
      await settleReal(t);
      expect(find.text('Put back the old settings.'), findsOneWidget);
      expect(h.ubus.called('uci.rollback'), isTrue);
    });
  });
}
