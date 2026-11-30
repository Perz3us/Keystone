import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/router/router_lights.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/widgets/keystone/keystone_mark.dart';

class _Backend implements SignInBackend {
  _Backend({this.router, this.result = const SignInResult.ok()});

  RouterTarget? router;
  SignInResult result;
  final passwords = <String>[];
  final httpFor = <String>[];
  Completer<SignInResult>? hold;
  String? gateway = '192.168.1.1';
  var reviewer = 0;

  @override
  RouterTarget? get savedRouter => router;
  @override
  Future<String?> detectGatewayIp() async => gateway;
  @override
  Future<SignInResult> signIn(String address, String user, String password) {
    passwords.add(password);
    final wait = hold;
    if (wait != null) return wait.future;
    return Future.value(result);
  }

  @override
  Future<void> useHttp(String routerId) async {
    httpFor.add(routerId);
    result = const SignInResult.ok();
  }

  @override
  Future<void> enableReviewerMode() async => reviewer++;

  @override
  Future<RouterLights> readLights() async => const RouterLights([
    LightColor.green,
    LightColor.red,
    LightColor.green,
    LightColor.green,
    LightColor.green,
    LightColor.off,
  ]);
}

RouterTarget _router({String? model, String? hostname, String? name}) =>
    RouterTarget(
      id: 'r',
      host: '192.168.1.1',
      username: 'root',
      password: '',
      https: false,
      model: model,
      hostname: hostname,
      name: name,
    );

CoreError _cert({bool changed = false}) => CoreError(
  kind: changed ? CoreErrorKind.certChanged : CoreErrorKind.certUntrusted,
  message: 'cert',
  oldFingerprint: changed ? 'aabb' : null,
  certInfo: CertInfo(
    host: '192.168.1.1',
    port: 443,
    subject: 'CN=router',
    issuer: 'CN=router',
    validFrom: DateTime(2025),
    validTo: DateTime(2030),
    fingerprint: 'ccdd',
  ),
);

const _unreachable = "Couldn't reach the router. Check you're on its Wi-Fi.";

class _Home {
  int count = 0;
}

Future<_Home> _pump(
  WidgetTester t,
  _Backend b, {
  bool autoConnect = false,
  double textScale = 1,
  Future<bool> Function(BuildContext)? permission,
}) async {
  final home = _Home();
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keystoneLight(),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(
          c,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: SignInScreen(
        backend: b,
        autoConnect: autoConnect,
        lightStep: const Duration(milliseconds: 10),
        onSignedIn: (_) => home.count++,
        askPermission: permission,
      ),
    ),
  );
  await t.pumpAndSettle();
  return home;
}

void main() {
  testWidgets('Ready shows the router by its model', (t) async {
    await _pump(t, _Backend(router: _router(model: 'Arcadyan AW1000')));
    expect(find.text('On this Wi-Fi'), findsOneWidget);
    expect(find.text('AW1000'), findsOneWidget);
    expect(find.text('192.168.1.1'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Use a password'), findsOneWidget);
    expect(find.text('Other router'), findsOneWidget);
  });

  testWidgets('a router away from this Wi-Fi is not called local', (t) async {
    await _pump(t, _Backend(router: _router())..gateway = '10.0.0.1');
    expect(find.text('On this Wi-Fi'), findsNothing);
  });

  testWidgets('a firmware hostname is never the name', (t) async {
    await _pump(t, _Backend(router: _router(hostname: 'NoobWRT')));
    expect(find.text('Your router'), findsOneWidget);
    expect(find.text('NoobWRT'), findsNothing);
  });

  testWidgets('a name the user gave wins', (t) async {
    await _pump(
      t,
      _Backend(
        router: _router(model: 'Arcadyan AW1000', name: 'Home'),
      ),
    );
    expect(find.text('Home'), findsOneWidget);
  });

  test('both name helpers share one rule', () {
    expect(targetDisplayName(_router(model: 'Arcadyan AW1000')), 'AW1000');
    expect(targetDisplayName(_router(name: ' Den ', model: 'X1')), 'Den');
    expect(targetDisplayName(_router(model: 'Generic router')), 'Your router');
    expect(targetDisplayName(null), 'Your router');
  });

  testWidgets('a router that did not answer says so', (t) async {
    await _pump(
      t,
      _Backend(
        router: _router(),
        result: SignInResult.unreachable(CoreError.unreachable()),
      ),
      autoConnect: true,
    );
    expect(find.text('On this Wi-Fi'), findsNothing);
    expect(find.text("Can't reach it"), findsOneWidget);
    expect(find.text(_unreachable), findsOneWidget);
  });

  testWidgets('Connect signs in, lights up, then goes home', (t) async {
    final b = _Backend(router: _router(model: 'Arcadyan AW1000'))
      ..hold = Completer<SignInResult>();
    final home = await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pump();
    expect(find.text('Connecting'), findsOneWidget);
    expect(find.text('Signing in'), findsOneWidget);
    b.hold!.complete(const SignInResult.ok());
    await t.pump();
    await t.pump();
    expect(find.text('Signed in. Checking the internet'), findsOneWidget);
    expect(home.count, 0);
    await t.pump(const Duration(milliseconds: 200));
    expect(home.count, 1);
    expect(b.passwords, ['']);
  });

  testWidgets('the lights come on one slot at a time', (t) async {
    final b = _Backend(router: _router(model: 'Arcadyan AW1000'));
    final home = await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 25));
    expect(home.count, 0);
    await t.pump(const Duration(milliseconds: 100));
    expect(home.count, 1);
  });

  testWidgets('a wrong password opens the password sheet', (t) async {
    await _pump(
      t,
      _Backend(router: _router(), result: const SignInResult.wrongPassword()),
    );
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('Router password'), findsOneWidget);
  });

  testWidgets('not an OpenWrt router shows the message, not the sheet', (
    t,
  ) async {
    await _pump(
      t,
      _Backend(router: _router(), result: const SignInResult.notOpenWrt()),
    );
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.textContaining("doesn't look like an OpenWrt"), findsOneWidget);
    expect(find.text('Router password'), findsNothing);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('a failure with a message shows that message', (t) async {
    await _pump(
      t,
      _Backend(
        router: _router(),
        result: const SignInResult.failed('Nothing answered.'),
      ),
    );
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('Nothing answered.'), findsOneWidget);
    expect(find.text('Router password'), findsNothing);
  });

  testWidgets('an https router that went quiet offers http, once', (t) async {
    final b = _Backend(
      router: _router(),
      result: SignInResult.unreachable(
        CoreError.unreachable(),
        httpsOnly: true,
      ),
    );
    final home = await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(
      find.textContaining("won't switch to the less safe http"),
      findsOneWidget,
    );
    await t.tap(find.text('Use http for this router'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(b.httpFor, ['r']);
    expect(b.passwords.length, 2);
    expect(home.count, 1);
    expect(find.text('Use http for this router'), findsNothing);
  });

  testWidgets('an untrusted certificate asks first, and Cancel stops', (
    t,
  ) async {
    final b = _Backend(router: _router(), result: SignInResult.cert(_cert()));
    final home = await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('Trust this router?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(find.text('Trust this router?'), findsNothing);
    expect(find.text('Connect'), findsOneWidget);
    expect(home.count, 0);
    expect(b.passwords.length, 1);
  });

  testWidgets('Trust it signs in again and goes home', (t) async {
    final b = _Backend(router: _router(), result: SignInResult.cert(_cert()));
    final home = await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    b.result = const SignInResult.ok();
    await t.tap(find.text('Trust it'));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 500));
    expect(home.count, 1);
  });

  testWidgets('Cancel goes back, and a late success is ignored', (t) async {
    final b = _Backend(router: _router())..hold = Completer<SignInResult>();
    final home = await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pump();
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(find.text('Connect'), findsOneWidget);
    b.hold!.complete(const SignInResult.ok());
    await t.pumpAndSettle();
    expect(home.count, 0);
  });

  testWidgets('a late wrong password after Cancel opens nothing', (t) async {
    final b = _Backend(router: _router())..hold = Completer<SignInResult>();
    await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pump();
    await t.tap(find.text('Cancel'));
    await t.pump();
    b.hold!.complete(const SignInResult.wrongPassword());
    await t.pumpAndSettle();
    expect(find.text('Router password'), findsNothing);
  });

  testWidgets('a refused local network permission says how to allow it', (
    t,
  ) async {
    final b = _Backend(router: _router());
    await _pump(t, b, permission: (_) async => false);
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.textContaining('local network access'), findsOneWidget);
    expect(b.passwords, isEmpty);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('large text fits on a real phone', (t) async {
    await _pump(
      t,
      _Backend(router: _router(model: 'Arcadyan AW1000')),
      textScale: 1.3,
    );
    expect(t.takeException(), isNull);
    await t.tap(find.text('Use a password'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('the button grows with the largest text', (t) async {
    final b = _Backend(router: _router())..hold = Completer<SignInResult>();
    await _pump(t, b, textScale: 2.5);
    await t.tap(find.text('Connect'));
    await t.pump();
    final button = t.getSize(find.byType(FilledButton)).height;
    final label = t
        .renderObject<RenderBox>(find.text('Connecting'))
        .getMaxIntrinsicHeight(double.infinity);
    expect(button, greaterThanOrEqualTo(label + 16));
    b.hold!.complete(const SignInResult.failed('x'));
    await t.pumpAndSettle();
  });

  testWidgets('closing the sheet mid sign-in still goes home', (t) async {
    final b = _Backend(
      router: _router(),
      result: const SignInResult.wrongPassword(),
    );
    final home = await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    b.hold = Completer<SignInResult>();
    await t.enterText(find.byType(TextField), 'right');
    await t.tap(find.text('Sign in'));
    await t.pump();
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pump(const Duration(milliseconds: 400));
    b.hold!.complete(const SignInResult.ok());
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(home.count, 1);
  });

  testWidgets('a failure that is not the password closes the sheet', (t) async {
    final b = _Backend(
      router: _router(),
      result: const SignInResult.wrongPassword(),
    );
    await _pump(t, b);
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    b.result = const SignInResult.failed('Nothing answered.');
    await t.enterText(find.byType(TextField), 'pw');
    await t.tap(find.text('Sign in'));
    await t.pumpAndSettle();
    expect(find.text('Router password'), findsNothing);
    expect(find.text('Nothing answered.'), findsOneWidget);
  });

  testWidgets('back leaves the app', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (c) async {
        calls.add(c.method);
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pump(t, _Backend(router: _router()));
    await t.binding.handlePopRoute();
    await t.pump();
    expect(calls, contains('SystemNavigator.pop'));
  });

  testWidgets('holding the logo 5 s opens the demo', (t) async {
    final b = _Backend(router: _router());
    final home = await _pump(t, b);
    final hold = await t.startGesture(t.getCenter(find.byType(KeystoneMark)));
    await t.pump(const Duration(seconds: 6));
    await hold.up();
    await t.pumpAndSettle();
    expect(find.text('Open the demo?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Open the demo'));
    await t.pumpAndSettle();
    expect(b.reviewer, 1);
    expect(home.count, 1);
  });

  testWidgets('a short hold does nothing', (t) async {
    final b = _Backend(router: _router());
    await _pump(t, b);
    final hold = await t.startGesture(t.getCenter(find.byType(KeystoneMark)));
    await t.pump(const Duration(seconds: 2));
    await hold.up();
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Open the demo?'), findsNothing);
  });

  testWidgets('autoConnect starts straight away', (t) async {
    final b = _Backend(router: _router())..hold = Completer<SignInResult>();
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: keystoneLight(),
        home: SignInScreen(backend: b, autoConnect: true, onSignedIn: (_) {}),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.text('Connecting'), findsOneWidget);
    b.hold!.complete(const SignInResult.failed('x'));
    await t.pumpAndSettle();
  });
}
