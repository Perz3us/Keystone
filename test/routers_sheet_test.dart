import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/routers/routers_sheet.dart';
import 'support/reviewer.dart';

class _Session extends SessionNotifier {
  static int signedOut = 0;

  @override
  SessionState build() => const SessionSignedOut();

  @override
  Future<void> signOut() async => signedOut++;
}

Map<String, Object?> _stored(
  String id,
  String host, {
  String user = 'root',
  bool https = false,
  bool worked = false,
  String? name,
}) => {
  'id': id,
  'ipAddress': host,
  'username': user,
  'password': 'pw',
  'useHttps': https,
  'httpsWorked': worked,
  'name': name,
  'futureKey': 5,
};

void semanticsTest(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      final handle = t.ensureSemantics();
      await body(t);
      handle.dispose();
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});

  late MemoryKeyValueStore kv;
  late Directory dir;

  setUp(() {
    kv = MemoryKeyValueStore();
    dir = Directory.systemTemp.createTempSync('sheet');
    _Session.signedOut = 0;
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> open(
    WidgetTester t,
    List<Map<String, Object?>> routers, {
    String? selected,
  }) async {
    await kv.write('routers', jsonEncode(routers));
    if (selected != null) await kv.write('selectedRouterId', selected);
    t.view.physicalSize = const Size(390, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          replyCacheProvider.overrideWithValue(
            ReplyCache(root: () async => dir),
          ),
          sessionProvider.overrideWith(_Session.new),
          reviewerAs(false),
        ],
        child: MaterialApp(
          theme: keystoneLight(),
          routes: {'/login': (_) => const Scaffold(body: Text('login page'))},
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () => showRoutersSheet(c),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  Future<List<Map<String, Object?>>> saved() async =>
      (jsonDecode((await kv.read('routers'))!) as List)
          .cast<Map<String, Object?>>();

  Future<void> choose(WidgetTester t, String router, String action) async {
    await t.tap(find.byTooltip('Options for $router'));
    await t.pumpAndSettle();
    await t.tap(find.text(action));
    await t.pumpAndSettle();
  }

  semanticsTest('lists the saved routers with their address and user', (
    t,
  ) async {
    await open(t, [
      _stored('a', '192.168.1.1', name: 'Office'),
      _stored('b', 'router.lan', user: 'admin', https: true),
    ], selected: 'a');
    expect(find.text('Office'), findsOneWidget);
    expect(find.text('192.168.1.1 · root'), findsOneWidget);
    expect(find.text('https://router.lan · admin'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Current router')), findsOneWidget);
  });

  semanticsTest('editing keeps the id and the unknown keys', (t) async {
    await open(t, [_stored('a', '192.168.1.1', name: 'Office')], selected: 'x');
    await choose(t, 'Office', 'Change address or password');
    expect(find.text('Change Office'), findsOneWidget);
    await t.enterText(_field('Address'), '10.1.1.1');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    final routers = await saved();
    expect(routers, hasLength(1));
    expect(routers.single['id'], 'a');
    expect(routers.single['ipAddress'], '10.1.1.1');
    expect(routers.single['futureKey'], 5);
  });

  semanticsTest('the same address and user is refused when editing', (t) async {
    await open(t, [
      _stored('a', '192.168.1.1', name: 'Office'),
      _stored('b', '10.0.0.1', name: 'Den'),
    ], selected: 'x');
    await choose(t, 'Den', 'Change address or password');
    await t.enterText(_field('Address'), '192.168.1.1');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(
      find.text('You already have a router with that address and username.'),
      findsOneWidget,
    );
    expect((await saved())[1]['ipAddress'], '10.0.0.1');
  });

  semanticsTest('adding a router already in the list is refused', (t) async {
    await open(t, [_stored('a', '192.168.1.1', name: 'Office')]);
    await t.tap(find.text('Add a router'));
    await t.pumpAndSettle();
    await t.enterText(_field('Address'), '192.168.1.1');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('That router is already in your list.'), findsOneWidget);
    expect(await saved(), hasLength(1));
  });

  semanticsTest('choosing http clears that https worked', (t) async {
    await open(t, [
      _stored('a', '192.168.1.1', name: 'Office', https: true, worked: true),
    ], selected: 'x');
    await choose(t, 'Office', 'Change address or password');
    expect(find.text('https worked on this router before.'), findsOneWidget);
    await t.tap(find.text('http'));
    await t.pump();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    final router = (await saved()).single;
    expect(router['useHttps'], false);
    expect(router['httpsWorked'], false);
  });

  semanticsTest('the form keeps an https choice and its worked flag', (
    t,
  ) async {
    await open(t, [
      _stored('a', '192.168.1.1', name: 'Office', https: true, worked: true),
    ], selected: 'x');
    await choose(t, 'Office', 'Change address or password');
    await t.enterText(_field('Name (optional)'), 'Lab');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    final router = (await saved()).single;
    expect(router['useHttps'], true);
    expect(router['httpsWorked'], true);
    expect(router['name'], 'Lab');
  });

  semanticsTest('removing the current router signs out and opens sign-in', (
    t,
  ) async {
    await open(t, [
      _stored('a', '192.168.1.1', name: 'Office'),
      _stored('b', '10.0.0.1', name: 'Den'),
    ], selected: 'a');
    await choose(t, 'Office', 'Remove');
    await t.tap(find.text('Remove').last);
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await t.pumpAndSettle();
    expect((await saved()).map((r) => r['id']), ['b']);
    expect(_Session.signedOut, 1);
    expect(find.text('login page'), findsOneWidget);
  });

  semanticsTest('removing another router stays on the list', (t) async {
    await open(t, [
      _stored('a', '192.168.1.1', name: 'Office'),
      _stored('b', '10.0.0.1', name: 'Den'),
    ], selected: 'a');
    await choose(t, 'Den', 'Remove');
    await t.tap(find.text('Remove').last);
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await t.pumpAndSettle();
    expect((await saved()).map((r) => r['id']), ['a']);
    expect(_Session.signedOut, 0);
    expect(find.text('Routers'), findsOneWidget);
  });

  semanticsTest('renaming with nothing typed clears the name', (t) async {
    await open(t, [_stored('a', '192.168.1.1', name: 'Office')]);
    await choose(t, 'Office', 'Rename');
    expect(find.text('Rename router'), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect((await saved()).single['name'], isNull);
  });
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(KsLabelled, label),
  matching: find.byType(TextField),
);
