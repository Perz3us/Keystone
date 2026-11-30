import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/modules/wireless_management/screens/guest_wifi_management_screen.dart';
import 'package:keystone/screens/wifi/wifi_tab.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:keystone/utils/self_device_guard.dart';

import '../../core/t07_support.dart';
import 'wifi_support.dart';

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

  Future<void> open(WidgetTester t) => h.pump(t, const WifiTab());

  testWidgets('loading shows the reading text', (t) async {
    h.source.gate = Completer<void>();
    await open(t);
    expect(find.text('Reading the Wi-Fi settings…'), findsOneWidget);
    h.source.gate!.complete();
    await settleReal(t);
    expect(find.text('Reading the Wi-Fi settings…'), findsNothing);
    expect(find.text('TestHome'), findsOneWidget);
  });

  testWidgets('no Wi-Fi shows its own text', (t) async {
    h.source.wifiData = {'radios': [], 'networks': []};
    await open(t);
    expect(
      find.text("This router doesn't have a Wi-Fi network set up."),
      findsOneWidget,
    );
    expect(find.text('More options'), findsOneWidget);
  });

  testWidgets('an error without data says so and Try again retries', (t) async {
    h.source.failWith = CoreError.unreachable();
    await open(t);
    expect(find.text("Couldn't read the Wi-Fi settings."), findsOneWidget);
    expect(
      find.text("This router doesn't have a Wi-Fi network set up."),
      findsNothing,
    );
    h.source.failWith = null;
    final before = h.source.wifiCalls;
    await t.tap(find.text('Try again'));
    await settleReal(t);
    expect(h.source.wifiCalls, greaterThan(before));
    expect(find.text('TestHome'), findsOneWidget);
  });

  testWidgets('a cached reply paints first with its age', (t) async {
    await t.runAsync(
      () => h.cache.put(
        'r1',
        'wifi',
        CachedReply(
          raw: fixtureData('wifi'),
          rev: 'c',
          at: DateTime.now().subtract(const Duration(minutes: 5)),
          origin: Origin.agent,
        ),
      ),
    );
    h.source.gate = Completer<void>();
    await open(t);
    expect(find.text('TestHome'), findsOneWidget);
    expect(find.text('Updated 5 minutes ago.'), findsOneWidget);
    h.source.gate!.complete();
    await settleReal(t);
    expect(find.textContaining('Updated'), findsNothing);
  });

  testWidgets('a failure after data keeps it and shows the age', (t) async {
    await open(t);
    h.source.failWith = CoreError.timeout();
    h.timers.fire();
    await settleReal(t);
    expect(find.text('TestHome'), findsOneWidget);
    expect(find.textContaining('Updated'), findsOneWidget);
  });

  testWidgets('header counts, bands and the guest row', (t) async {
    await open(t);
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.text('Home network'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Bands'), findsOneWidget);
    expect(find.text('5 GHz'), findsOneWidget);
    expect(find.text('Faster up close · 3 devices'), findsOneWidget);
    expect(find.text('Guest Wi-Fi'), findsOneWidget);
    expect(find.text('Set up guest Wi-Fi'), findsNothing);
    expect(
      find.textContaining('Keystone asks first before anything'),
      findsNothing,
    );
  });

  testWidgets('without a guest AP the set-up row shows', (t) async {
    final data = fixtureData('wifi');
    h.source.wifiData = {
      ...data,
      'networks': [(data['networks'] as List).first],
    };
    await open(t);
    expect(find.text('Set up guest Wi-Fi'), findsOneWidget);
    expect(find.text('Guest Wi-Fi'), findsNothing);
  });

  testWidgets('the password shows as dots and reveals once the key is known', (
    t,
  ) async {
    await open(t);
    expect(find.text('••••••••••'), findsOneWidget);
    expect(find.byTooltip('Show password'), findsOneWidget);
    await t.tap(find.byTooltip('Show password'));
    await t.pump();
    expect(find.text('testkey12345678'), findsOneWidget);
    expect(find.byTooltip('Hide password'), findsOneWidget);
  });

  testWidgets('without a key there is no eye', (t) async {
    h.source.key = null;
    await open(t);
    expect(find.text('••••••••••'), findsOneWidget);
    expect(find.byTooltip('Show password'), findsNothing);
  });

  testWidgets('the key is asked once per network, not every poll', (t) async {
    await open(t);
    h.timers.fire();
    await settleReal(t);
    h.timers.fire();
    await settleReal(t);
    expect(h.source.keyAsks.where((id) => id == 'default').length, 1);
    expect(h.source.keyAsks, isNot(contains('guest')));
  });

  testWidgets('turning a band off asks first with today\'s words', (t) async {
    await open(t);
    await t.tap(switchOf('5 GHz'));
    await t.pumpAndSettle();
    expect(find.text('Turn off 5 GHz?'), findsOneWidget);
    expect(find.text('3 devices on 5 GHz will disconnect.'), findsOneWidget);
    await t.tap(find.text('Keep on'));
    await settleReal(t);
    expect(h.ubus.sent('uci.set'), isEmpty);
    await t.tap(switchOf('5 GHz'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await settleReal(t);
    final set = h.ubus.sent('uci.set').single;
    expect(set['section'], 'radio0');
    expect(set['values'], {'disabled': '1'});
    expect(h.ubus.sent('uci.apply').single['rollback'], true);
  });

  testWidgets('turning off the band this phone is on applies directly', (
    t,
  ) async {
    fakePhoneAddresses({'192.168.10.21'});
    await open(t);
    await t.tap(switchOf('5 GHz'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await settleReal(t);
    expect(h.ubus.sent('uci.apply').single, {'rollback': false});
    expect(
      find.text('Saved. This phone may need to rejoin the Wi-Fi.'),
      findsOneWidget,
    );
  });

  testWidgets('a read-only sign-in disables switches and rows', (t) async {
    h.app.admin = false;
    await open(t);
    final sw = t.widget<Switch>(find.byType(Switch).first);
    expect(sw.onChanged, isNull);
    expect(find.text('Edit'), findsNothing);
  });

  testWidgets(
    'the QR shows on tap, then opens the sheet without the guest that is off',
    (t) async {
      await open(t);
      expect(find.text('Send Wi-Fi details'), findsOneWidget);
      await t.tap(find.text('Show'));
      await t.pump();
      expect(find.text('testkey12345678'), findsOneWidget);
      await t.tap(find.byType(QrImageView));
      await settleReal(t);
      await t.pumpAndSettle();
      expect(find.textContaining('Point a phone camera'), findsOneWidget);
      expect(find.byType(KsSegmented<int>), findsNothing);
      expect(find.text('Send to someone'), findsOneWidget);
    },
  );

  testWidgets('the guest row shows its state and opens guest settings', (
    t,
  ) async {
    await open(t);
    expect(find.text('Off'), findsOneWidget);
    await t.ensureVisible(find.text('Guest Wi-Fi'));
    await t.tap(find.text('Guest Wi-Fi'));
    await settleReal(t);
    expect(find.byType(GuestWifiManagementScreen), findsOneWidget);
  });

  testWidgets('a failed band write says nothing was changed', (t) async {
    h.ubus.failures['uci.set'] = CoreError.denied();
    fakePhoneAddresses({'192.168.10.21'});
    await open(t);
    await t.tap(switchOf('5 GHz'));
    await t.pumpAndSettle();
    await t.tap(find.text('Turn off'));
    await settleReal(t);
    expect(
      find.text("The router didn't take that. Nothing was changed."),
      findsOneWidget,
    );
  });

  testWidgets('More options pushes the settings screen', (t) async {
    await open(t);
    await t.ensureVisible(find.text('More options'));
    await t.tap(find.text('More options'));
    await settleReal(t);
    expect(find.text('Wi-Fi settings'), findsOneWidget);
  });

  testWidgets('the settings icon asks for tab 4', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Settings'));
    expect(h.container.read(activeTabProvider), 4);
  });

  testWidgets('the wifi key is visible only while tab 3 is active', (t) async {
    await open(t);
    expect(h.container.read(visibleProvider), contains('wifi'));
    h.container.read(activeTabProvider.notifier).set(0);
    await settleReal(t);
    expect(h.container.read(visibleProvider), isNot(contains('wifi')));
    final calls = h.source.wifiCalls;
    await settleReal(t);
    expect(h.timers.live, isNull);
    expect(h.source.wifiCalls, calls);
    h.container.read(activeTabProvider.notifier).set(3);
    await settleReal(t);
    expect(h.container.read(visibleProvider), contains('wifi'));
  });

  testWidgets('the cached key is dropped after the edit form saves', (t) async {
    await open(t);
    expect(h.source.keyAsks.where((id) => id == 'default').length, 1);
    await t.tap(find.text('Edit'));
    await settleReal(t);
    expect(find.text('Edit network'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, 'Renamed');
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await settleReal(t);
    await settleReal(t);
    expect(find.text('Edit network'), findsNothing);
    expect(
      h.source.keyAsks.where((id) => id == 'default').length,
      greaterThan(1),
    );
  });
}
