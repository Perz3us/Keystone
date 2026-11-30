import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/wireless_management/widgets/radio_form.dart';
import 'package:keystone/utils/self_device_guard.dart';

import '../../screens/wifi/wifi_support.dart';

class Host extends ConsumerWidget {
  const Host(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ready = ref.watch(wifiProvider('r1')).hasValue;
    return VisibleWhile(
      screen: 'wifi',
      child: ready ? child : const SizedBox.shrink(),
    );
  }
}

Finder dropdown(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first,
  matching: find.byType(DropdownButtonFormField<String>),
);

Finder save() => find.widgetWithText(FilledButton, 'Save');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Harness h;

  setUp(() {
    h = Harness()..setUp();
    h.ubus.configs['wireless']!['radio1'] = {
      '.type': 'wifi-device',
      '.name': 'radio1',
      '.index': 5,
      'channel': '13',
      'htmode': 'HT20',
      'country': 'US',
    };
  });
  tearDown(() => h.tearDown());

  Future<void> open(WidgetTester t, String radio) async {
    await h.pump(t, const Host(SizedBox()), tab: 0);
    await settleReal(t);
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(builder: (_) => RadioForm(radioId: radio)),
      ),
    );
    await settleReal(t);
  }

  Future<void> openList(WidgetTester t, String label) async {
    await t.tap(dropdown(label));
    await t.pumpAndSettle();
  }

  testWidgets('shows its texts and the current values', (t) async {
    await open(t, 'radio0');
    expect(find.text('5 GHz'), findsOneWidget);
    expect(
      find.text('Channel, width and strength for this band'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Devices on this band drop for a few seconds while the router applies a change.',
      ),
      findsOneWidget,
    );
    expect(find.text('Networks on this band can be joined'), findsOneWidget);
    expect(find.text('Find a quieter channel'), findsOneWidget);
    expect(find.text('Channel 36'), findsOneWidget);
    expect(find.text('80 MHz, Wi-Fi 6'), findsOneWidget);
  });

  testWidgets('lists fall back to the radio and fixed lists', (t) async {
    await open(t, 'radio0');
    await openList(t, 'Channel');
    expect(find.text('Pick the quietest one (recommended)'), findsWidgets);
    expect(find.text('Channel 48'), findsWidgets);
    expect(find.text('Channel 149'), findsNothing);
    await t.tap(find.text('Channel 48').last);
    await t.pumpAndSettle();
    await openList(t, 'Strength');
    expect(find.text('As strong as allowed'), findsWidgets);
    expect(find.text('14 dBm'), findsWidgets);
    expect(find.text('23 dBm'), findsWidgets);
  });

  testWidgets('lists come from the router when it answers', (t) async {
    h.ubus.iwinfo['countrylist'] = {
      'results': [
        {'code': 'US', 'country': 'United States'},
        {'code': 'FR', 'country': 'France'},
      ],
    };
    h.ubus.iwinfo['freqlist'] = {
      'results': [
        {'channel': 100},
        {'channel': 36},
      ],
    };
    h.ubus.iwinfo['info'] = {
      'htmodes': ['VHT20', 'VHT80'],
    };
    h.ubus.iwinfo['txpowerlist'] = {
      'results': [
        {'dbm': 20, 'mw': 100},
      ],
    };
    await open(t, 'radio0');
    await openList(t, 'Channel');
    expect(find.text('Channel 100'), findsWidgets);
    expect(find.text('Channel 48'), findsNothing);
    await t.tap(find.text('Channel 100').last);
    await t.pumpAndSettle();
    await openList(t, 'Width');
    expect(find.text('80 MHz, Wi-Fi 5'), findsWidgets);
    expect(find.text('80 MHz, Wi-Fi 6'), findsWidgets);
    await t.tap(find.text('80 MHz, Wi-Fi 5').last);
    await t.pumpAndSettle();
    await openList(t, 'Strength');
    expect(find.text('20 dBm (100 mW)'), findsWidgets);
    await t.tap(find.text('20 dBm (100 mW)').last);
    await t.pumpAndSettle();
    await openList(t, 'Country');
    expect(find.text('FR · France'), findsWidgets);
    expect(find.text('DE · Germany'), findsNothing);
  });

  testWidgets('a country the list lacks is added for the current value', (
    t,
  ) async {
    h.ubus.configs['wireless']!['radio0']!['country'] = 'XX';
    await open(t, 'radio0');
    expect(find.text('XX, as set on the router'), findsOneWidget);
  });

  testWidgets('saving writes the radio and auto strength deletes txpower', (
    t,
  ) async {
    await open(t, 'radio0');
    await t.tap(save());
    await settleReal(t);
    final set = h.ubus.sent('uci.set', 'wireless').single;
    expect(set['section'], 'radio0');
    expect(set['values'], {
      'disabled': '0',
      'channel': '36',
      'htmode': 'HE80',
      'country': 'US',
    });
    expect(h.ubus.sent('uci.delete').single['options'], ['txpower']);
    expect(h.ubus.sent('uci.apply').single['rollback'], true);
    expect(
      find.text('Radio settings applied directly to router.'),
      findsOneWidget,
    );
  });

  testWidgets('a channel the country does not allow warns first', (t) async {
    await open(t, 'radio1');
    await t.tap(save());
    await t.pumpAndSettle();
    expect(find.text('Channel Regulatory Warning'), findsOneWidget);
    expect(
      find.text(
        'Channel 13 is not valid for country US. Valid channels: 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11',
      ),
      findsOneWidget,
    );
    await t.tap(find.text('Cancel'));
    await settleReal(t);
    expect(h.ubus.sent('uci.set'), isEmpty);
    await t.tap(save());
    await t.pumpAndSettle();
    await t.tap(find.text('Proceed Anyway'));
    await settleReal(t);
    expect(
      h.ubus.sent('uci.set', 'wireless').single['values'],
      containsPair('channel', '13'),
    );
  });

  testWidgets(
    'turning off the radio this phone is on warns and applies directly',
    (t) async {
      fakePhoneAddresses({'192.168.10.21'});
      await open(t, 'radio0');
      await t.tap(find.text('Band on'));
      await t.pump();
      expect(find.text('Every network on this band is off'), findsOneWidget);
      await t.tap(save());
      await settleReal(t);
      expect(find.text('Disabling Active Radio'), findsOneWidget);
      expect(
        find.text(
          'Disabling physical radio "radio0" will turn off all wireless networks hosted on it and disconnect your active session.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Proceed & Disable'));
      await settleReal(t);
      expect(
        h.ubus.sent('uci.set', 'wireless').single['values'],
        containsPair('disabled', '1'),
      );
      expect(h.ubus.sent('uci.apply').single, {'rollback': false});
    },
  );

  testWidgets('turning off a radio nobody is on does not warn', (t) async {
    await open(t, 'radio0');
    await t.tap(find.text('Band on'));
    await t.pump();
    await t.tap(save());
    await settleReal(t);
    expect(find.text('Disabling Active Radio'), findsNothing);
    expect(h.ubus.sent('uci.apply').single['rollback'], true);
  });

  testWidgets('read-only sign-ins cannot save', (t) async {
    h.app.admin = false;
    await open(t, 'radio0');
    expect(t.widget<FilledButton>(save()).onPressed, isNull);
  });

  testWidgets('the width list is never taken from the radio modes', (t) async {
    await open(t, 'radio0');
    await openList(t, 'Width');
    expect(find.text('160 MHz, Wi-Fi 5'), findsWidgets);
  });

  testWidgets('a failed read shows an error and keeps Save off', (t) async {
    h.ubus.configs['wireless']!.remove('radio0');
    await open(t, 'radio0');
    expect(find.text("Couldn't read the Wi-Fi settings."), findsOneWidget);
    expect(t.widget<FilledButton>(save()).onPressed, isNull);
  });
}
