import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/wireless_management/screens/guest_wifi_management_screen.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart';
import 'package:keystone/utils/self_device_guard.dart';

import '../../core/t07_support.dart';
import '../../screens/wifi/wifi_support.dart';

class Host extends ConsumerWidget {
  const Host(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(wifiProvider('r1'));
    final ready = async.hasValue || async.hasError;
    return VisibleWhile(
      screen: 'wifi',
      child: ready ? child : const SizedBox.shrink(),
    );
  }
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
    final devices = fixtureData('devices');
    final list = [
      for (final d in devices['devices'] as List)
        (d as Map).cast<String, Object?>(),
    ];
    list[1] = {...list[1], 'online': true, 'iface': 'phy1-ap1', 'paused': true};
    h.source.devicesData = {...devices, 'devices': list};
  });
  tearDown(() => h.tearDown());

  Future<void> open(WidgetTester t, Widget screen) async {
    await h.pump(t, Host(screen), tab: 0);
    await settleReal(t);
  }

  group('guest screen', () {
    testWidgets('lists networks and guests online with today\'s words', (
      t,
    ) async {
      await open(t, const GuestWifiManagementScreen());
      expect(find.text('Guest Wi-Fi'), findsOneWidget);
      expect(
        find.text("Visitors get internet but can't see your devices"),
        findsOneWidget,
      );
      expect(find.text('Guest networks'), findsOneWidget);
      expect(find.text('2.4 GHz · no password · 1 guest'), findsOneWidget);
      expect(find.text('Guests online · 1'), findsOneWidget);
      expect(find.text('Test tablet'), findsOneWidget);
      expect(find.text('Paused · TestHome Guest · good'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('Turn a guest network on to share it.'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Share guest Wi-Fi'),
            )
            .onPressed,
        isNull,
      );
      await t.scrollUntilVisible(
        find.textContaining('Guests get the internet only'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Add another guest network'), findsOneWidget);
    });

    testWidgets('no guest network shows the set-up text', (t) async {
      final data = fixtureData('wifi');
      h.source.wifiData = {
        ...data,
        'networks': [(data['networks'] as List).first],
      };
      await open(t, const GuestWifiManagementScreen());
      expect(
        find.text(
          "There's no guest network yet. Visitors would get their own Wi-Fi name and password, and couldn't see your devices.",
        ),
        findsOneWidget,
      );
      expect(find.text('Set up guest Wi-Fi'), findsOneWidget);
    });

    testWidgets('read-only sign-ins are told to sign in as root', (t) async {
      h.app.admin = false;
      final data = fixtureData('wifi');
      h.source.wifiData = {
        ...data,
        'networks': [(data['networks'] as List).first],
      };
      await open(t, const GuestWifiManagementScreen());
      expect(
        find.text(
          "This sign-in can't change Wi-Fi. Sign in as root to set it up.",
        ),
        findsOneWidget,
      );
      expect(find.text('Set up guest Wi-Fi'), findsNothing);
    });

    testWidgets('pause calls the old method, then refreshes devices', (
      t,
    ) async {
      await open(t, const GuestWifiManagementScreen());
      final before = h.source.devicesCalls;
      await t.tap(find.text('Resume'));
      await settleReal(t);
      expect(h.app.paused, [('aa:bb:cc:dd:ee:02', false)]);
      expect(h.source.devicesCalls, greaterThan(before));
    });

    testWidgets('turning off a network with guests asks first', (t) async {
      final data = fixtureData('wifi');
      h.source.wifiData = {
        ...data,
        'radios': [
          for (final r in data['radios'] as List)
            {...(r as Map).cast<String, Object?>(), 'disabled': false},
        ],
      };
      await open(t, const GuestWifiManagementScreen());
      await t.tap(switchOf('TestHome Guest'));
      await t.pumpAndSettle();
      expect(find.text('Turn off TestHome Guest?'), findsOneWidget);
      expect(find.text('1 guest will lose Wi-Fi.'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await settleReal(t);
      expect(h.ubus.sent('uci.set'), isEmpty);
      await t.tap(switchOf('TestHome Guest'));
      await t.pumpAndSettle();
      await t.tap(find.text('Turn off'));
      await settleReal(t);
      final set = h.ubus.sent('uci.set').single;
      expect(set['section'], 'guest');
      expect(set['values'], {'disabled': '1'});
    });
  });

  group('access control', () {
    testWidgets('rule summaries come from the model', (t) async {
      await open(t, const WifiAccessControlScreen());
      expect(find.text('Allow or block devices'), findsOneWidget);
      expect(
        find.text('Choose who may join each Wi-Fi network'),
        findsOneWidget,
      );
      expect(find.text('5 GHz · Anyone with the password'), findsOneWidget);
      expect(find.text('2.4 GHz · Only 4 devices'), findsOneWidget);
      expect(h.ubus.log, isEmpty);
      await t.scrollUntilVisible(
        find.textContaining('A device address can be faked'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
    });

    testWidgets('no AP shows the empty text', (t) async {
      h.source.wifiData = {'radios': [], 'networks': []};
      await open(t, const WifiAccessControlScreen());
      expect(
        find.text("This router doesn't have a Wi-Fi network yet."),
        findsOneWidget,
      );
    });

    testWidgets('a network lists its devices by name and takes typed ones', (
      t,
    ) async {
      h.ubus.configs['wireless']!['guest'] = {
        '.type': 'wifi-iface',
        '.name': 'guest',
        '.index': 4,
        'macfilter': 'allow',
        'maclist': ['aa:bb:cc:dd:ee:01'],
      };
      await open(t, const NetworkAccessScreen(networkId: 'guest'));
      expect(find.text('Only the devices below'), findsOneWidget);
      expect(
        find.text(
          'Any device not listed is turned away from TestHome Guest, including new phones and guests.',
        ),
        findsOneWidget,
      );
      expect(find.text('Allowed'), findsOneWidget);
      expect(find.text('Test phone'), findsOneWidget);
      expect(find.text('Take off the list'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed,
        isNull,
      );
      await t.tap(find.text('Add a device'));
      await t.pumpAndSettle();
      expect(find.text('Test tablet'), findsOneWidget);
      expect(find.text('Test phone'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'nonsense');
      await t.tap(find.text('Add'));
      await t.pump();
      expect(find.text("That isn't a device address."), findsOneWidget);
      await t.enterText(find.byType(TextField), 'aa-bb-cc-00-11-22');
      await t.tap(find.text('Add'));
      await t.pumpAndSettle();
      expect(find.text('AA:BB:CC:00:11:22'), findsWidgets);
      await t.tap(find.widgetWithText(FilledButton, 'Save'));
      await settleReal(t);
      final set = h.ubus.sent('uci.set').single;
      expect(set['section'], 'guest');
      expect(set['values'], {
        'macfilter': 'allow',
        'maclist': ['AA:BB:CC:DD:EE:01', 'AA:BB:CC:00:11:22'],
      });
    });

    testWidgets('saving that would shut this phone out asks and fixes the list', (
      t,
    ) async {
      fakePhoneAddresses({'192.168.10.21'});
      h.ubus.configs['wireless']!['default'] = {
        '.type': 'wifi-iface',
        '.name': 'default',
        '.index': 4,
        'macfilter': 'allow',
        'maclist': ['aa:bb:cc:00:00:09'],
      };
      await open(t, const NetworkAccessScreen(networkId: 'default'));
      expect(find.text('(this phone)'), findsNothing);
      await t.tap(find.text('Take off the list'));
      await t.pump();
      expect(find.text('No devices yet.'), findsOneWidget);
      await t.tap(find.text('Add a device'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'aa:bb:cc:00:00:08');
      await t.tap(find.text('Add'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Save'));
      await settleReal(t);
      expect(find.text('Keep this phone connected?'), findsOneWidget);
      expect(
        find.text(
          'This phone is on TestHome. As it stands, saving would disconnect it and Keystone would lose the router.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Cancel'));
      await settleReal(t);
      expect(h.ubus.sent('uci.set'), isEmpty);
      await t.tap(find.widgetWithText(FilledButton, 'Save'));
      await settleReal(t);
      await t.tap(find.text('Add this phone'));
      await settleReal(t);
      final values = h.ubus.sent('uci.set').single['values'] as Map;
      expect(values['maclist'], ['AA:BB:CC:00:00:08', 'AA:BB:CC:DD:EE:01']);
    });

    testWidgets('a failed save says nothing was changed', (t) async {
      h.ubus.configs['wireless']!['guest'] = {
        '.type': 'wifi-iface',
        '.name': 'guest',
        '.index': 4,
        'macfilter': 'disable',
      };
      h.ubus.failures['uci.set'] = Exception('x');
      await open(t, const NetworkAccessScreen(networkId: 'guest'));
      await t.tap(find.byType(DropdownButtonFormField<JoinRule>));
      await t.pumpAndSettle();
      await t.tap(find.text('Everyone except the devices below').last);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Save'));
      await settleReal(t);
      expect(
        find.text("The router didn't take that. Nothing was changed."),
        findsOneWidget,
      );
    });
  });

  group('loading and error states', () {
    testWidgets('the guest screen does not claim there is no guest network', (
      t,
    ) async {
      h.source.failWith = CoreError.unreachable();
      await open(t, const GuestWifiManagementScreen());
      expect(find.text("Couldn't read the Wi-Fi settings."), findsOneWidget);
      expect(find.textContaining("There's no guest network yet"), findsNothing);
      expect(find.text('Set up guest Wi-Fi'), findsNothing);
      h.source.failWith = null;
      await t.tap(find.text('Try again'));
      await settleReal(t);
      expect(find.text('TestHome Guest'), findsOneWidget);
    });

    testWidgets('the access list shows the error, not the empty text', (
      t,
    ) async {
      h.source.failWith = CoreError.unreachable();
      await open(t, const WifiAccessControlScreen());
      expect(find.text("Couldn't read the Wi-Fi settings."), findsOneWidget);
      expect(
        find.text("This router doesn't have a Wi-Fi network yet."),
        findsNothing,
      );
    });

    testWidgets('a network whose rule cannot be read keeps Save off', (
      t,
    ) async {
      h.ubus.failures['uci.get'] = CoreError.timeout();
      await open(t, const NetworkAccessScreen(networkId: 'guest'));
      expect(find.text("Couldn't read the Wi-Fi settings."), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed,
        isNull,
      );
      expect(h.ubus.sent('uci.set'), isEmpty);
    });
  });
}
