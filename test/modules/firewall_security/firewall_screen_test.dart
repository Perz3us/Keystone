import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/modules/firewall_security/screens/firewall_security_screen.dart';

import 'harness.dart';
import 'support.dart';

void main() {
  late Harness h;

  setUp(() {
    h = Harness()..setUp();
  });

  tearDown(() => h.tearDown());

  Future<void> open(WidgetTester t) =>
      h.pump(t, const FirewallSecurityScreen());

  testWidgets('protected page with rows and lines', (t) async {
    await open(t);
    expect(find.text('Firewall'), findsWidgets);
    expect(
      find.text(
        'Protected. Nothing from the internet gets in unless you open it.',
      ),
      findsOneWidget,
    );
    expect(find.text('SSH Forward'), findsOneWidget);
    expect(
      find.text('Port 2222 (TCP) goes to 192.168.1.50 port 22'),
      findsOneWidget,
    );
    expect(find.text('Allow-DHCP-Renew'), findsOneWidget);
    expect(find.text('Allows port 68 (UDP) from the internet'), findsOneWidget);
    expect(
      find.text('Blocks everything from your home network AA:BB:CC:DD:EE:FF'),
      findsOneWidget,
    );
    expect(find.text('Your home network'), findsOneWidget);
    expect(
      find.text(
        'Incoming blocked · passing through blocked · shares one address',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Your home network can reach the internet'),
      findsOneWidget,
    );
    expect(find.text('Flood protection is on.'), findsOneWidget);
    expect(find.text('Open a port'), findsOneWidget);
    expect(find.text('Block something'), findsOneWidget);
    expect(find.text('Write a rule by hand'), findsOneWidget);
  });

  testWidgets('an open wan zone says the internet can reach the router', (
    t,
  ) async {
    h.setUp({
      'z': sec('zone', 'z', 0, {'name': 'wan', 'input': 'ACCEPT'}),
    });
    await open(t);
    expect(
      find.text('The internet can reach this router directly.'),
      findsOneWidget,
    );
  });

  testWidgets('empty lists say what to do', (t) async {
    h.setUp({
      'z': sec('zone', 'z', 0, {'name': 'wan', 'input': 'REJECT'}),
    });
    await open(t);
    expect(
      find.text(
        'Nothing. Open a port only for something like a game server or '
        'camera that must be reached from outside.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'No rules of your own. The defaults below already block the internet '
        'from coming in.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('unreadable firewall shows a note and Try again reloads', (
    t,
  ) async {
    h.setUp({});
    await open(t);
    expect(
      find.textContaining("Keystone couldn't read the firewall settings."),
      findsOneWidget,
    );
    final before = h.source.moduleCalls;
    await t.tap(find.text('Try again'));
    await settleReal(t);
    expect(h.source.moduleCalls, greaterThan(before));
  });

  testWidgets('a read-only sign-in gets no edit controls', (t) async {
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
    expect(
      find.text("This sign-in can't change the firewall."),
      findsOneWidget,
    );
    expect(find.text('Open a port'), findsNothing);
    expect(find.text('Block something'), findsNothing);
    expect(find.text('Write a rule by hand'), findsNothing);
    expect(find.byTooltip('More'), findsNothing);
    final switches = t.widgetList<Switch>(find.byType(Switch));
    expect(switches, isNotEmpty);
    expect(switches.every((s) => s.onChanged == null), isTrue);
  });

  testWidgets('toggling a rule writes it and reloads', (t) async {
    await open(t);
    final before = h.source.moduleCalls;
    await t.tap(find.byType(Switch).first);
    await settleReal(t);
    final set = h.ubus.sent('uci.set').single;
    expect(set['section'], 'u1');
    expect(set['values'], {'enabled': '0'});
    expect(h.ubus.sent('uci.apply').single['rollback'], isTrue);
    expect(h.source.moduleCalls, greaterThan(before));
  });

  testWidgets('a failed write says nothing was changed and still reloads', (
    t,
  ) async {
    h.ubus.failures['uci.set'] = CoreError.denied();
    await open(t);
    final before = h.source.moduleCalls;
    await t.tap(find.byType(Switch).first);
    await settleReal(t);
    expect(
      find.text("The router didn't take that. Nothing was changed."),
      findsOneWidget,
    );
    expect(h.ubus.sent('uci.apply'), isEmpty);
    expect(h.source.moduleCalls, greaterThan(before));
  });

  testWidgets('Remove asks first', (t) async {
    await open(t);
    await t.tap(find.byTooltip('More').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    expect(find.text('Remove SSH Forward?'), findsOneWidget);
    expect(
      find.text(
        'The firewall reloads; connections through it may drop for a moment.',
      ),
      findsOneWidget,
    );
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(h.ubus.sent('uci.delete'), isEmpty);
    await t.tap(find.byTooltip('More').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Remove'),
      ),
    );
    await settleReal(t);
    expect(h.ubus.sent('uci.delete').single['section'], 'r1');
  });

  testWidgets('moving a rule sends the new order', (t) async {
    h.ubus.configs['firewall'] = {
      'u1': {'.type': 'rule', '.name': 'u1', '.index': 5},
      'u2': {'.type': 'rule', '.name': 'u2', '.index': 6},
    };
    await open(t);
    await t.tap(find.byTooltip('More').at(2));
    await t.pumpAndSettle();
    expect(find.text('Move down'), findsNothing);
    await t.tap(find.text('Move up'));
    await settleReal(t);
    expect(h.ubus.sent('uci.order').single['sections'], ['u2', 'u1']);
  });

  testWidgets('fast path switches', (t) async {
    await open(t);
    expect(find.text('Hardware fast path'), findsNothing);
    await t.tap(find.text('Fast path (software offloading)'));
    await settleReal(t);
    expect(h.ubus.sent('uci.set').single['values'], {
      'flow_offloading': '1',
      'flow_offloading_hw': '0',
    });
  });

  testWidgets('hardware fast path shows only when software is on', (t) async {
    final s = sample();
    s['cfg01'] = sec('defaults', 'cfg01', 0, {
      'flow_offloading': '1',
      'flow_offloading_hw': '1',
    });
    h.setUp(s);
    await open(t);
    expect(find.text('Hardware fast path'), findsOneWidget);
    await t.tap(find.text('Fast path (software offloading)'));
    await settleReal(t);
    expect(h.ubus.sent('uci.set').single['values'], {
      'flow_offloading': '0',
      'flow_offloading_hw': '0',
    });
  });

  testWidgets('a port can be opened by hand', (t) async {
    await open(t);
    await t.tap(find.text('Open a port by hand'));
    await t.pumpAndSettle();
    expect(find.text('Open a port by hand'), findsWidgets);
    expect(find.text('Change the open port'), findsNothing);
  });

  test('hardware fast path is offered only on chips that have it', () {
    expect(hasHardwareOffload('mediatek/filogic'), isTrue);
    expect(hasHardwareOffload('ramips/mt7621'), isTrue);
    expect(hasHardwareOffload('qualcommax/ipq807x'), isFalse);
    expect(hasHardwareOffload('x86/64'), isFalse);
    expect(hasHardwareOffload(null), isFalse);
  });
}
