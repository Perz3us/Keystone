import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';
import 'package:keystone/modules/firewall_security/widgets/add_port_forward_dialog.dart';
import 'package:keystone/modules/firewall_security/widgets/advanced_custom_rule_dialog.dart';
import 'package:keystone/modules/firewall_security/widgets/advanced_port_forward_dialog.dart';
import 'package:keystone/modules/firewall_security/widgets/block_incoming_traffic_dialog.dart';

import 'harness.dart';
import 'support.dart';

FirewallConfig cfg([Map<String, Map<String, Object?>>? s]) =>
    FirewallConfig.from(moduleOf(s ?? sample()));

void main() {
  late Harness h;

  setUp(() {
    h = Harness()..setUp();
  });

  tearDown(() => h.tearDown());

  Future<void> openForm(
    WidgetTester t,
    Future<Object?> Function(BuildContext) show,
  ) async {
    await h.pump(
      t,
      Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => show(c),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await settleReal(t);
  }

  Future<void> press(WidgetTester t, String label) async {
    await t.tap(find.widgetWithText(FilledButton, label));
    await settleReal(t);
  }

  Future<void> type(WidgetTester t, int field, String text) async {
    await t.enterText(find.byType(TextFormField).at(field), text);
    await t.pump();
  }

  Future<void> choose(WidgetTester t, String from, String to) async {
    await t.tap(find.text(from).first);
    await t.pumpAndSettle();
    await t.tap(find.text(to).last);
    await t.pumpAndSettle();
  }

  group('Open a port', () {
    Future<void> open(WidgetTester t, [FirewallConfig? c]) =>
        openForm(t, (ctx) => QuickForwardDialog.show(ctx, c ?? cfg()));

    testWidgets('presets say what they open', (t) async {
      await open(t);
      expect(
        find.text('Let something on the internet reach one of your devices'),
        findsOneWidget,
      );
      expect(find.text('Opens port 32400 (TCP).'), findsOneWidget);
      await choose(t, 'Plex Media Server', 'Minecraft server');
      expect(find.text('Opens port 25565 (TCP and UDP).'), findsOneWidget);
      await choose(t, 'Minecraft server', 'Website (HTTP/HTTPS)');
      expect(find.text('Opens port 80,443 (TCP).'), findsOneWidget);
      expect(
        find.text(
          'Anyone on the internet will be able to reach this web server.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('SSH is not offered as a preset', (t) async {
      await open(t);
      await t.tap(find.text('Plex Media Server'));
      await t.pumpAndSettle();
      expect(find.textContaining('SSH'), findsNothing);
    });

    testWidgets('a preset writes a redirect and says so', (t) async {
      await open(t);
      expect(find.text('Laptop · 192.168.1.20'), findsOneWidget);
      await press(t, 'Open');
      final add = h.ubus.sent('uci.add').single;
      expect(add['type'], 'redirect');
      expect(add['values'], {
        'name': 'Plex Media Server',
        'src': 'wan',
        'dest': 'lan',
        'src_dport': '32400',
        'dest_ip': '192.168.1.20',
        'dest_port': '32400',
        'proto': 'tcp',
        'target': 'DNAT',
        'enabled': '1',
      });
      expect(
        find.text('Port 32400 now reaches Plex Media Server on Laptop.'),
        findsOneWidget,
      );
      expect(find.text('Open a port'), findsNothing);
    });

    testWidgets('custom fields are checked', (t) async {
      await open(t);
      await choose(t, 'Plex Media Server', 'Something else');
      await press(t, 'Open');
      expect(find.text('Give it a name.'), findsOneWidget);
      expect(find.text('Enter a port.'), findsOneWidget);
      await type(t, 1, '99999');
      await t.pump();
      expect(
        find.text('Use a port like 8080, or a range like 8000-8010.'),
        findsOneWidget,
      );
      expect(h.ubus.sent('uci.add'), isEmpty);
    });

    testWidgets('a custom port uses the device port when given', (t) async {
      await open(t);
      await choose(t, 'Plex Media Server', 'Something else');
      await type(t, 0, 'Camera');
      await type(t, 1, '8081');
      await type(t, 2, '80');
      await press(t, 'Open');
      final values = h.ubus.sent('uci.add').single['values'] as Map;
      expect(values['src_dport'], '8081');
      expect(values['dest_port'], '80');
      expect(values['name'], 'Camera');
    });

    testWidgets('a port in use shows the conflict', (t) async {
      await open(t);
      await choose(t, 'Plex Media Server', 'Something else');
      await type(t, 0, 'Other');
      await type(t, 1, '2222');
      await press(t, 'Open');
      expect(find.text('Another rule already uses this port.'), findsOneWidget);
      expect(h.ubus.sent('uci.add'), isEmpty);
    });

    testWidgets('a management port towards the router is refused', (t) async {
      await open(t);
      await choose(t, 'Plex Media Server', 'Something else');
      await type(t, 0, 'Admin');
      await type(t, 1, '8022');
      await type(t, 2, '22');
      await t.tap(find.text('Type an address'));
      await t.pump();
      await type(t, 3, '127.0.0.1');
      await press(t, 'Open');
      expect(
        find.text(
          "The router uses this port for its own settings page, so it can't be opened to the internet.",
        ),
        findsOneWidget,
      );
      expect(h.ubus.sent('uci.add'), isEmpty);
    });

    testWidgets('a typed address must be IPv4', (t) async {
      await open(t);
      await t.tap(find.text('Type an address'));
      await t.pump();
      await type(t, 0, 'nope');
      await press(t, 'Open');
      expect(find.text('Use an address like 192.168.1.100.'), findsOneWidget);
      expect(h.ubus.sent('uci.add'), isEmpty);
    });

    testWidgets('a read-only sign-in is told so', (t) async {
      h.app.access = const Access(
        ubus: {
          'uci': ['get', 'set', 'commit'],
        },
        uci: {
          'firewall': ['read'],
        },
        read: true,
      );
      await open(t);
      await press(t, 'Open');
      expect(
        find.text(
          'This router account can only view settings, not change them.',
        ),
        findsOneWidget,
      );
      expect(h.ubus.sent('uci.add'), isEmpty);
    });

    testWidgets('a failed write says so and stays open', (t) async {
      h.ubus.failures['uci.add'] = Exception('boom');
      await open(t);
      await press(t, 'Open');
      expect(find.text('Something went wrong. Try again.'), findsOneWidget);
      expect(find.text('Open a port'), findsOneWidget);
    });
  });

  group('Block something', () {
    Future<void> open(WidgetTester t, [FirewallConfig? c]) =>
        openForm(t, (ctx) => IncomingBlockDialog.show(ctx, c ?? cfg()));

    testWidgets('already blocked offers a rule anyway', (t) async {
      final quiet = sample()
        ..remove('r1')
        ..remove('u1');
      await open(t, cfg(quiet));
      expect(find.text('Block'), findsOneWidget);
      await type(t, 0, '203.0.113.5');
      expect(
        find.text(
          "Already blocked. The firewall turns this away by default, so "
          "there's nothing to add.",
        ),
        findsOneWidget,
      );
      expect(find.text('Add a rule anyway'), findsOneWidget);
      await press(t, 'Add a rule anyway');
      final add = h.ubus.sent('uci.add').single;
      expect(add['values'], {
        'src': 'wan',
        'dest': 'lan',
        'target': 'DROP',
        'enabled': '1',
        'src_ip': '203.0.113.5',
        'name': 'Block_Incoming_203_0_113_5',
      });
      expect(
        find.text(
          'Incoming connection block rule created for '
          '"Block_Incoming_203_0_113_5".',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a port that is let in is named', (t) async {
      await open(t);
      await t.tap(find.text('A port'));
      await t.pump();
      await type(t, 0, '2222');
      expect(
        find.text(
          'This is let in right now by "SSH Forward". Blocking it overrides '
          'that.',
        ),
        findsOneWidget,
      );
      expect(find.text('Block'), findsOneWidget);
      await press(t, 'Block');
      final values = h.ubus.sent('uci.add').single['values'] as Map;
      expect(values['name'], 'Block_Incoming_Port_2222');
      expect(values['dest_port'], '2222');
      expect(values['proto'], 'tcp');
    });

    testWidgets('port input is checked', (t) async {
      await open(t);
      await t.tap(find.text('A port'));
      await t.pump();
      await press(t, 'Block');
      expect(find.text('Enter a port.'), findsOneWidget);
      await type(t, 0, 'x');
      expect(find.text('Use a port like 8080.'), findsOneWidget);
    });

    testWidgets('address input is checked', (t) async {
      await open(t);
      await press(t, 'Block');
      expect(find.text('Enter an address.'), findsOneWidget);
      await type(t, 0, 'x');
      expect(find.text('Use an address like 198.51.100.25.'), findsOneWidget);
    });

    testWidgets('a risky service is named after the service', (t) async {
      await open(t);
      await t.tap(find.text('A risky service'));
      await t.pump();
      expect(find.text('Telnet (Insecure Shell) · port 23'), findsOneWidget);
      await press(t, 'Add a rule anyway');
      final values = h.ubus.sent('uci.add').single['values'] as Map;
      expect(values['name'], 'Block_Incoming_Telnet__Insecure_Shell_');
      expect(values['dest_port'], '23');
    });

    testWidgets('when it cannot tell, the action is off', (t) async {
      await open(
        t,
        cfg({
          'z': sec('zone', 'z', 0, {'name': 'lan'}),
        }),
      );
      await t.tap(find.text('A risky service'));
      await t.pump();
      expect(
        find.text(
          "Keystone can't tell whether this is let in, so it won't add a "
          'rule that might clash. Check the firewall rules first.',
        ),
        findsOneWidget,
      );
      final button = t.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Block'),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('Change the open port', () {
    PortForward forward() => cfg(<String, Map<String, Object?>>{
      ...sample(),
      'r1': sec('redirect', 'r1', 4, {
        'name': 'SSH Forward',
        'src': 'wan',
        'src_dport': '2222',
        'dest': 'lan',
        'dest_ip': '192.168.1.50',
        'dest_port': '22',
        'proto': 'tcp',
        'src_ip': '203.0.113.0/24',
        'family': 'ipv4',
        'weird': 'keep',
      }),
    }).forwards.single;

    Future<void> open(WidgetTester t, {PortForward? f, bool edit = true}) =>
        openForm(
          t,
          (ctx) => PortForwardEditor.show(
            ctx,
            cfg(),
            editing: edit ? (f ?? forward()) : null,
          ),
        );

    testWidgets('saving keeps unknown options and drops cleared ones', (
      t,
    ) async {
      await open(t);
      expect(find.text('Change the open port'), findsOneWidget);
      await type(t, 2, '');
      await press(t, 'Save');
      final set = h.ubus.sent('uci.set').single;
      expect(set['section'], 'r1');
      final values = set['values'] as Map;
      expect(values['name'], 'SSH Forward');
      expect(values['target'], 'DNAT');
      expect(values['proto'], 'tcp');
      expect(values['dest_port'], '22');
      expect(values['family'], 'ipv4');
      expect(values.containsKey('src_ip'), isFalse);
      expect(values.containsKey('weird'), isFalse);
      expect(h.ubus.sent('uci.delete').single['options'], ['src_ip']);
      expect(find.text('Port forward "SSH Forward" updated.'), findsOneWidget);
    });

    testWidgets('an empty device port means the outside port', (t) async {
      await open(t);
      await type(t, 4, '');
      await press(t, 'Save');
      final values = h.ubus.sent('uci.set').single['values'] as Map;
      expect(values['dest_port'], '2222');
    });

    testWidgets('the home reach switch says why it is off', (t) async {
      await open(t);
      expect(
        find.text('Devices at home can use the same address as outsiders'),
        findsOneWidget,
      );
      await type(t, 3, '');
      expect(find.text('Enter one device address first.'), findsOneWidget);
      await type(t, 3, '2001:db8::5');
      expect(
        find.text('Only works for ports opened from the internet side.'),
        findsOneWidget,
      );
    });

    testWidgets('the address must match the family', (t) async {
      await open(t);
      await type(t, 3, '2001:db8::5');
      await press(t, 'Save');
      expect(find.text('This needs an IPv4 address.'), findsOneWidget);
      expect(h.ubus.sent('uci.set'), isEmpty);
    });

    testWidgets('ports and addresses are checked', (t) async {
      await open(t);
      await type(t, 1, '0');
      await type(t, 2, 'nope');
      await type(t, 4, '70000');
      await press(t, 'Save');
      expect(find.text('Use ports from 1 to 65535.'), findsNWidgets(2));
      expect(find.text('Use an address like 203.0.113.50.'), findsOneWidget);
    });

    testWidgets('a management port towards the router is refused', (t) async {
      await open(t);
      await type(t, 3, '127.0.0.1');
      await type(t, 4, '22');
      await press(t, 'Save');
      expect(
        find.text(
          "The router uses this port for its own settings page, so it can't be opened to the internet.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('a new forward by hand reports a conflict with its reason', (
      t,
    ) async {
      await open(t, edit: false);
      expect(find.text('Open a port by hand'), findsOneWidget);
      await type(t, 0, 'Other');
      await type(t, 1, '2222');
      await type(t, 3, '192.168.1.9');
      await press(t, 'Add');
      expect(
        find.text(
          'External port 2222 (TCP) in zone "wan" conflicts with existing '
          'rule "SSH Forward".',
        ),
        findsOneWidget,
      );
      expect(h.ubus.sent('uci.add'), isEmpty);
    });

    testWidgets('a new forward by hand is added', (t) async {
      await open(t, edit: false);
      await type(t, 0, 'Web');
      await type(t, 1, '8088');
      await type(t, 3, '192.168.1.9');
      await press(t, 'Add');
      final values = h.ubus.sent('uci.add').single['values'] as Map;
      expect(values['src_dport'], '8088');
      expect(values['dest_ip'], '192.168.1.9');
      expect(find.text('Port forward "Web" created.'), findsOneWidget);
    });
  });

  group('Change the rule', () {
    FirewallRule rule(String name) =>
        cfg().rules.firstWhere((r) => r.name == name);

    Future<void> open(WidgetTester t, {FirewallRule? r}) =>
        openForm(t, (ctx) => CustomRuleEditor.show(ctx, cfg(), initialRule: r));

    testWidgets('device addresses are checked', (t) async {
      await open(t);
      expect(find.text('Write a rule'), findsOneWidget);
      await type(t, 0, 'x');
      await type(t, 2, 'AA:BB:CC:DD:EE:FF, zz');
      await press(t, 'Add');
      expect(find.text('"zz" isn\'t a device address.'), findsOneWidget);
      expect(h.ubus.sent('uci.add'), isEmpty);
    });

    testWidgets('a rule that would lock the phone out is refused', (t) async {
      await open(
        t,
        r: const FirewallRule(name: 'x', src: 'lan', dest: 'lan'),
      );
      await press(t, 'Save');
      expect(
        find.text(
          'Safety guard blocked rule: This DROP/REJECT rule affects the '
          'managing device or router management path and would cause network '
          'lockout.',
        ),
        findsOneWidget,
      );
      expect(h.ubus.sent('uci.set'), isEmpty);
    });

    testWidgets('saving keeps what is there and writes the form', (t) async {
      await open(t, r: rule('Block cam'));
      expect(find.text('Change the rule'), findsOneWidget);
      await press(t, 'Save');
      final set = h.ubus.sent('uci.set').single;
      expect(set['section'], 'u2');
      expect(set['values'], {
        'name': 'Block cam',
        'src': 'lan',
        'target': 'DROP',
        'enabled': '1',
        'src_mac': 'AA:BB:CC:DD:EE:FF',
      });
      expect(h.ubus.sent('uci.delete'), isEmpty);
      expect(find.text('Security rule "Block cam" updated.'), findsOneWidget);
    });

    testWidgets('a rule to the router itself keeps no destination', (t) async {
      await open(
        t,
        r: const FirewallRule(
          section: 'u9',
          name: 'Allow-Ping',
          src: 'wan',
          target: 'ACCEPT',
        ),
      );
      expect(find.text('The router itself'), findsOneWidget);
      await press(t, 'Save');
      final values = h.ubus.sent('uci.set').single['values'] as Map;
      expect(values.containsKey('dest'), isFalse);
    });

    testWidgets('several device addresses are written as a list', (t) async {
      await open(t, r: rule('Block cam'));
      await type(t, 2, 'aa-bb-cc-dd-ee-ff 11:22:33:44:55:66');
      await press(t, 'Save');
      final values = h.ubus.sent('uci.set').single['values'] as Map;
      expect(values['src_mac'], ['AA:BB:CC:DD:EE:FF', '11:22:33:44:55:66']);
    });

    testWidgets('cleared options are deleted', (t) async {
      await open(t, r: rule('Allow-DHCP-Renew'));
      await type(t, 4, '');
      await press(t, 'Save');
      final values = h.ubus.sent('uci.set').single['values'] as Map;
      expect(values.containsKey('dest_port'), isFalse);
      expect(h.ubus.sent('uci.delete').single['options'], ['dest_port']);
    });

    testWidgets('a new rule is added', (t) async {
      await open(t);
      await type(t, 0, 'Block old camera');
      await press(t, 'Add');
      final add = h.ubus.sent('uci.add').single;
      expect(add['type'], 'rule');
      final values = add['values'] as Map;
      expect(values['src'], 'wan');
      expect(values['dest'], 'lan');
      expect(values['target'], 'DROP');
      expect(
        find.text('Security rule "Block old camera" created.'),
        findsOneWidget,
      );
    });
  });
}
