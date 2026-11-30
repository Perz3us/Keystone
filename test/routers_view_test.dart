import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/routers/routers_view.dart';

Widget _app(Widget child) => MaterialApp(
  theme: keystoneDark(),
  home: Scaffold(body: child),
);

void semanticsTest(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      final handle = t.ensureSemantics();
      await body(t);
      handle.dispose();
    });

void main() {
  const routers = [
    RouterEntry(
      id: 'a',
      name: 'AW1000',
      line: '192.168.1.1 · root',
      selected: true,
    ),
    RouterEntry(id: 'b', name: 'Office', line: '10.0.0.1 · admin'),
  ];

  semanticsTest('lists routers, marks the current one, switches on tap', (
    t,
  ) async {
    final calls = <String>[];
    await t.pumpWidget(
      _app(
        RoutersView(
          routers: routers,
          onSelect: (id) => calls.add('select $id'),
          onAction: (id, a) => calls.add('$a $id'),
          onAdd: () => calls.add('add'),
        ),
      ),
    );
    expect(find.text('192.168.1.1 · root'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Current router')), findsOneWidget);
    await t.tap(find.text('Office'));
    await t.tap(find.text('Add a router'));
    expect(calls, ['select b', 'add']);
  });

  semanticsTest('each router has rename, edit and remove', (t) async {
    final calls = <String>[];
    await t.pumpWidget(
      _app(
        RoutersView(
          routers: routers,
          onSelect: (_) {},
          onAction: (id, a) => calls.add('${a.name} $id'),
          onAdd: () {},
        ),
      ),
    );
    await t.tap(find.byTooltip('Options for Office'));
    await t.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Change address or password'), findsOneWidget);
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    expect(calls, ['remove b']);
  });

  semanticsTest('while connecting, the row says so and taps wait', (t) async {
    final calls = <String>[];
    await t.pumpWidget(
      _app(
        RoutersView(
          routers: routers,
          switchingId: 'b',
          error: null,
          onSelect: (id) => calls.add(id),
          onAction: (_, _) {},
          onAdd: () => calls.add('add'),
        ),
      ),
    );
    expect(find.text('Connecting…'), findsOneWidget);
    await t.tap(find.text('AW1000'));
    await t.tap(find.text('Add a router'));
    expect(calls, isEmpty);
  });

  semanticsTest('the form needs an address and shows what failed', (t) async {
    RouterFormValues? got;
    await t.pumpWidget(
      _app(
        RouterForm(
          title: 'Add a router',
          saveLabel: 'Connect',
          onSave: (v) async {
            got = v;
            return 'Wrong password.';
          },
        ),
      ),
    );
    await t.tap(find.text('Connect'));
    await t.pump();
    expect(find.textContaining("router's address"), findsOneWidget);
    expect(got, isNull);

    await t.enterText(_field('Address'), '10.0.0.1');
    await t.enterText(_field('Password'), 'pw');
    await t.tap(find.text('Connect'));
    await t.pump();
    expect(got!.address, '10.0.0.1');
    expect(got!.user, 'root');
    expect(got!.password, 'pw');
    expect(find.text('Wrong password.'), findsOneWidget);
  });

  group('connection row', () {
    Future<List<RouterFormValues>> open(
      WidgetTester t, {
      RouterFormValues? initial,
      bool worked = false,
    }) async {
      final saved = <RouterFormValues>[];
      t.view.physicalSize = const Size(390, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        _app(
          RouterForm(
            title: 'Change router',
            saveLabel: 'Save',
            initial: initial,
            httpsWorked: worked,
            onSave: (v) async {
              saved.add(v);
              return null;
            },
          ),
        ),
      );
      return saved;
    }

    String address(WidgetTester t) =>
        t.widget<TextField>(_field('Address')).controller!.text;

    semanticsTest('starts on http with its caption', (t) async {
      await open(t);
      expect(find.text('Connection'), findsOneWidget);
      expect(find.text('Not encrypted on your network.'), findsOneWidget);
    });

    semanticsTest('typing the https prefix moves the choice, and back', (
      t,
    ) async {
      final saved = await open(t);
      await t.enterText(_field('Address'), 'https://router.lan');
      await t.pump();
      expect(
        find.text('Secure. Use this when the router has https.'),
        findsOneWidget,
      );
      await t.enterText(_field('Address'), 'router.lan');
      await t.pump();
      expect(find.text('Not encrypted on your network.'), findsOneWidget);
      await t.tap(find.text('Save'));
      await t.pump();
      expect(saved.single.https, isFalse);
    });

    semanticsTest('picking a choice rewrites the prefix', (t) async {
      final saved = await open(t);
      await t.enterText(_field('Address'), '10.0.0.1');
      await t.tap(find.text('https'));
      await t.pump();
      expect(address(t), 'https://10.0.0.1');
      await t.tap(find.text('http'));
      await t.pump();
      expect(address(t), '10.0.0.1');
      await t.tap(find.text('https'));
      await t.pump();
      await t.tap(find.text('Save'));
      await t.pump();
      expect(saved.single.https, isTrue);
      expect(saved.single.address, 'https://10.0.0.1');
    });

    semanticsTest('says when https worked before', (t) async {
      await open(
        t,
        worked: true,
        initial: const RouterFormValues(
          address: 'https://10.0.0.1',
          user: 'root',
          password: '',
          https: true,
        ),
      );
      expect(find.text('https worked on this router before.'), findsOneWidget);
    });
  });
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(KsLabelled, label),
  matching: find.byType(TextField),
);
