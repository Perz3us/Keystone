import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/wireless_management/widgets/network_form.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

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

Finder dropdown(int i) => find.byType(DropdownButtonFormField<String>).at(i);

Finder field(int i) => find.byType(TextFormField).at(i);

Future<void> scroll(WidgetTester t, Finder f) =>
    t.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);

Finder withText(String text) => find.byWidgetPredicate(
  (w) => w is TextFormField && w.controller?.text == text,
);

Finder labelled(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(KsField)),
  matching: find.byType(TextFormField),
);

Finder saveButton(String label) => find.widgetWithText(FilledButton, label);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Harness h;

  setUp(() {
    h = Harness()..setUp();
    h.ubus.configs['wireless']!['default'] = {
      '.type': 'wifi-iface',
      '.name': 'default',
      '.index': 3,
      'device': 'radio0',
      'mode': 'ap',
      'ssid': 'TestHome',
      'encryption': 'psk2',
      'key': 'testkey12345678',
      'network': ['lan'],
      'ieee80211w': '1',
    };
  });
  tearDown(() => h.tearDown());

  Future<void> open(WidgetTester t, NetworkForm form) async {
    await h.pump(t, const Host(SizedBox()), tab: 0);
    await settleReal(t);
    unawaited(
      Navigator.of(
        t.element(find.byType(Scaffold).first),
      ).push(MaterialPageRoute<void>(builder: (_) => form)),
    );
    await settleReal(t);
  }

  Future<void> pick(WidgetTester t, int i, String label) async {
    await scroll(t, dropdown(i));
    await t.tap(dropdown(i));
    await t.pumpAndSettle();
    await t.tap(find.text(label).last);
    await t.pumpAndSettle();
  }

  Future<void> advanced(WidgetTester t) async {
    await scroll(t, find.text('Show advanced settings'));
    await t.tap(find.text('Show advanced settings'));
    await t.pumpAndSettle();
  }

  const edit = NetworkForm(mode: NetworkFormMode.edit, networkId: 'default');
  const add = NetworkForm(mode: NetworkFormMode.add, radio: 'radio0');
  const guest = NetworkForm(mode: NetworkFormMode.guest, radio: 'radio1');

  testWidgets('edit shows its titles and prefills name and password', (
    t,
  ) async {
    await open(t, edit);
    expect(find.text('Edit network'), findsOneWidget);
    expect(find.text('TestHome · 5 GHz'), findsOneWidget);
    expect(t.widget<TextFormField>(field(0)).controller!.text, 'TestHome');
    expect(
      t.widget<TextFormField>(field(1)).controller!.text,
      'testkey12345678',
    );
    expect(
      find.text('Leave empty to keep the current password'),
      findsOneWidget,
    );
    expect(find.text('WPA2 only, for older devices'), findsOneWidget);
  });

  testWidgets('the name needs text and at most 32 bytes', (t) async {
    await open(t, edit);
    await t.enterText(field(0), '');
    await t.pump();
    expect(find.text('Give the network a name.'), findsOneWidget);
    await t.enterText(field(0), 'a' * 33);
    await t.pump();
    expect(find.text('Too long: 33 of 32 letters'), findsOneWidget);
    await t.enterText(field(0), 'é' * 17);
    await t.pump();
    expect(find.text('Too long: 34 of 32 letters'), findsOneWidget);
    await t.enterText(field(0), 'a' * 32);
    await t.pump();
    expect(find.text('Too long: 32 of 32 letters'), findsNothing);
  });

  testWidgets('the password takes 8 to 63 characters, empty keeps it', (
    t,
  ) async {
    await open(t, edit);
    await t.enterText(field(1), 'short');
    await t.pump();
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    await t.enterText(field(1), 'x' * 64);
    await t.pump();
    expect(find.text('Use 63 characters or fewer.'), findsOneWidget);
    await t.enterText(field(1), '');
    await t.pump();
    expect(find.textContaining('Use'), findsNothing);
    await t.tap(find.byTooltip('Show password'));
    await t.pump();
    expect(find.byTooltip('Hide password'), findsOneWidget);
  });

  testWidgets('adding needs a name that is free on that band', (t) async {
    await open(t, add);
    expect(find.text('Add a network'), findsWidgets);
    expect(
      find.text('A second Wi-Fi name, for guests or gadgets'),
      findsOneWidget,
    );
    await t.enterText(field(0), 'TestHome');
    await t.enterText(field(1), 'longenough1');
    await t.tap(saveButton('Add'));
    await t.pump();
    expect(
      find.text('There is already a network called that on 5 GHz.'),
      findsOneWidget,
    );
    expect(h.ubus.sent('uci.add'), isEmpty);
    await t.enterText(field(0), 'Gadgets');
    await t.enterText(field(1), '');
    await t.tap(saveButton('Add'));
    await t.pump();
    expect(find.text('Use 8 to 63 characters.'), findsOneWidget);
  });

  testWidgets('an open network warns and add needs the tick', (t) async {
    await open(t, add);
    await t.enterText(field(0), 'Gadgets');
    await pick(t, 1, 'Open, no password');
    expect(
      find.text(
        "Anyone nearby can join an open network and see what isn't encrypted by the websites themselves.",
      ),
      findsOneWidget,
    );
    expect(find.text('Password'), findsNothing);
    await t.tap(saveButton('Add'));
    await settleReal(t);
    expect(h.ubus.sent('uci.add'), isEmpty);
    await t.tap(find.text('I understand anyone can join'));
    await t.pump();
    await t.tap(saveButton('Add'));
    await settleReal(t);
    final sent = h.ubus.sent('uci.add', 'wireless').single;
    expect((sent['values'] as Map)['encryption'], 'none');
    expect((sent['values'] as Map)['ssid'], 'Gadgets');
    expect((sent['values'] as Map).containsKey('key'), isFalse);
  });

  testWidgets('lowering security warns and Cancel keeps everything', (t) async {
    await open(t, edit);
    await pick(t, 0, 'WPA, very old devices only');
    await t.tap(saveButton('Save'));
    await settleReal(t);
    expect(find.text('Security Downgrade Warning'), findsOneWidget);
    expect(
      find.text(
        'You are lowering the Wi-Fi security standard from WPA2 to WPA (old). This weakens encryption for devices that connect.',
      ),
      findsOneWidget,
    );
    await t.tap(find.text('Cancel'));
    await settleReal(t);
    expect(h.ubus.sent('uci.set'), isEmpty);
    await t.tap(saveButton('Save'));
    await settleReal(t);
    await t.tap(find.text('Proceed with Downgrade'));
    await settleReal(t);
    final set = h.ubus.sent('uci.set', 'wireless').single;
    expect((set['values'] as Map)['encryption'], 'psk');
    expect(set['section'], 'default');
  });

  testWidgets('raising security does not warn', (t) async {
    await open(t, edit);
    await pick(t, 0, 'WPA3 only, the strongest');
    await t.tap(saveButton('Save'));
    await settleReal(t);
    expect(find.text('Security Downgrade Warning'), findsNothing);
    final v = h.ubus.sent('uci.set', 'wireless').single['values'] as Map;
    expect(v['encryption'], 'sae');
    expect(v['ieee80211w'], '2');
  });

  testWidgets(
    'the self-disconnect warning shows only when this phone is on it',
    (t) async {
      await open(t, edit);
      await t.enterText(field(0), 'Renamed');
      await t.tap(saveButton('Save'));
      await settleReal(t);
      expect(find.text('Self-Disconnection Warning'), findsNothing);
      expect(h.ubus.sent('uci.apply').single['rollback'], true);
    },
  );

  testWidgets(
    'with this phone on the network the warning shows and it applies directly',
    (t) async {
      fakePhoneAddresses({'192.168.10.21'});
      await open(t, edit);
      await t.enterText(field(0), 'Renamed');
      await t.tap(saveButton('Save'));
      await settleReal(t);
      expect(find.text('Self-Disconnection Warning'), findsOneWidget);
      expect(
        find.text(
          'You are currently connected via Wi-Fi network "TestHome". Modifying its name, security mode, or passphrase will sever your active session.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Cancel'));
      await settleReal(t);
      expect(h.ubus.sent('uci.set'), isEmpty);
      await t.tap(saveButton('Save'));
      await settleReal(t);
      await t.tap(find.text('Proceed & Disconnect'));
      await settleReal(t);
      expect(h.ubus.sent('uci.apply').single, {'rollback': false});
    },
  );

  testWidgets('the guest form checks the router address', (t) async {
    await open(t, guest);
    expect(find.text('Set up guest Wi-Fi'), findsWidgets);
    expect(t.widget<TextFormField>(field(0)).controller!.text, 'MyHome_Guest');
    expect(
      find.text('Uses the channel already set for this band'),
      findsOneWidget,
    );
    expect(find.text('WPA, very old devices only'), findsNothing);
    await advanced(t);
    final address = labelled("The guest network's router address");
    await scroll(t, address);
    await t.enterText(address, '10.0.0');
    await t.pump();
    expect(find.text('Use an address like 192.168.2.1.'), findsOneWidget);
    await t.enterText(address, '192.168.1.5');
    await t.pump();
    expect(find.text('Must differ from your home network.'), findsWidgets);
    await t.enterText(address, '192.168.7.1');
    await t.pump();
    expect(find.text('Use an address like 192.168.2.1.'), findsNothing);
  });

  testWidgets('the guest form needs a password and creates the network', (
    t,
  ) async {
    await open(t, guest);
    await t.tap(saveButton('Create'));
    await t.pump();
    expect(find.text('Guests need a password to join.'), findsOneWidget);
    await t.enterText(field(1), 'guestpass1');
    await t.tap(saveButton('Create'));
    await settleReal(t);
    final adds = h.ubus.sent('uci.add');
    expect(adds.map((p) => p['config']), [
      'network',
      'dhcp',
      'firewall',
      'firewall',
      'firewall',
      'firewall',
      'wireless',
    ]);
    final v = (adds.last['values'] as Map);
    expect(v['isolate'], '1');
    expect(v['network'], 'guest');
    expect(v['key'], 'guestpass1');
    expect(
      find.text('New Guest Wi-Fi "MyHome_Guest" created!'),
      findsOneWidget,
    );
  });

  testWidgets('advanced fields are written only when filled', (t) async {
    await open(t, edit);
    await advanced(t);
    await scroll(t, find.text('Beacon interval (DTIM)'));
    final box = labelled('Beacon interval (DTIM)');
    await t.enterText(box, '3');
    await t.tap(saveButton('Save'));
    await settleReal(t);
    final v = h.ubus.sent('uci.set', 'wireless').single['values'] as Map;
    expect(v['dtim_period'], '3');
    expect(v.containsKey('gtk_rekey'), isFalse);
    expect(v.containsKey('inactivity_limit'), isFalse);
    expect(v.containsKey('mobility_domain'), isFalse);
    expect(
      find.text('SSID settings applied directly to router.'),
      findsOneWidget,
    );
  });

  testWidgets('addresses on the network are prefilled and written when changed', (
    t,
  ) async {
    await open(t, edit);
    await advanced(t);
    await scroll(t, find.text('Addresses on this network'));
    expect(
      find.text(
        'These apply to every device on Home network, not only this Wi-Fi network.',
      ),
      findsOneWidget,
    );
    expect(withText('100'), findsOneWidget);
    await t.enterText(withText('100'), '120');
    await t.tap(saveButton('Save'));
    await settleReal(t);
    final dhcp = h.ubus.sent('uci.set', 'dhcp').single;
    expect(dhcp['section'], 'lan');
    expect((dhcp['values'] as Map)['start'], '120');
  });

  testWidgets('a read-only sign-in sees the banner and cannot save', (t) async {
    h.app.admin = false;
    await open(t, edit);
    expect(
      find.text(
        "You're signed in as 'tester', which may not be allowed to change Wi-Fi. Sign in as root to save.",
      ),
      findsOneWidget,
    );
    expect(t.widget<FilledButton>(saveButton('Save')).onPressed, isNull);
  });

  testWidgets('a denied save says so', (t) async {
    h.ubus.failures['uci.set'] = CoreError.denied();
    await open(t, edit);
    await t.enterText(field(0), 'Renamed');
    await t.tap(saveButton('Save'));
    await settleReal(t);
    expect(
      find.text(
        "Access Denied: Account 'tester' lacks UCI write authorization.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('any other failure uses the edit text', (t) async {
    h.ubus.failures['uci.apply'] = CoreError.ubus(2);
    await open(t, edit);
    await t.enterText(field(0), 'Renamed');
    await t.tap(saveButton('Save'));
    await settleReal(t);
    expect(find.text('Couldn\'t save the Wi-Fi network.'), findsOneWidget);
  });

  testWidgets('the cipher suffix is read and written on the encryption', (
    t,
  ) async {
    h.ubus.configs['wireless']!['default']!['encryption'] = 'psk2+ccmp';
    await open(t, edit);
    expect(find.text('WPA2 only, for older devices'), findsOneWidget);
    await t.enterText(field(0), 'Renamed');
    await t.tap(saveButton('Save'));
    await settleReal(t);
    final v = h.ubus.sent('uci.set', 'wireless').single['values'] as Map;
    expect(v['encryption'], 'psk2+ccmp');
    expect(v.containsKey('cipher'), isFalse);
    expect(h.ubus.sent('uci.delete').single['options'], ['cipher']);
  });

  testWidgets('a security the list lacks is shown as set on the router', (
    t,
  ) async {
    h.ubus.configs['wireless']!['default']!['encryption'] = 'psk-mixed';
    await open(t, edit);
    expect(find.text('WPA (old), as set on the router'), findsOneWidget);
  });

  testWidgets('a failed read shows an error, keeps Save off, and retries', (
    t,
  ) async {
    h.ubus.failures['uci.get'] = CoreError.timeout();
    await open(t, edit);
    expect(find.text("Couldn't read the Wi-Fi settings."), findsOneWidget);
    expect(t.widget<FilledButton>(saveButton('Save')).onPressed, isNull);
    h.ubus.failures.clear();
    await t.tap(find.text('Try again'));
    await settleReal(t);
    expect(find.text("Couldn't read the Wi-Fi settings."), findsNothing);
    expect(t.widget<TextFormField>(field(0)).controller!.text, 'TestHome');
    expect(t.widget<FilledButton>(saveButton('Save')).onPressed, isNotNull);
  });

  testWidgets('an open network needs a password before it can become secured', (
    t,
  ) async {
    h.ubus.configs['wireless']!['default']!
      ..['encryption'] = 'none'
      ..remove('key');
    await open(t, edit);
    await pick(t, 0, 'WPA2 only, for older devices');
    await t.tap(saveButton('Save'));
    await t.pump();
    expect(find.text('Use 8 to 63 characters.'), findsOneWidget);
    expect(h.ubus.sent('uci.set'), isEmpty);
  });

  testWidgets('a bad guest address is caught even with Advanced closed', (
    t,
  ) async {
    await open(t, guest);
    await t.enterText(field(1), 'guestpass1');
    await advanced(t);
    final address = labelled("The guest network's router address");
    await scroll(t, address);
    await t.enterText(address, '10.0.0');
    await t.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await t.pumpAndSettle();
    await t.tap(find.text('Hide advanced settings'));
    await t.pumpAndSettle();
    await t.tap(saveButton('Create'));
    await settleReal(t);
    expect(h.ubus.sent('uci.add'), isEmpty);
    await scroll(t, labelled("The guest network's router address"));
    expect(find.text('Use an address like 192.168.2.1.'), findsOneWidget);
  });
}
