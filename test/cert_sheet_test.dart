import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/sign_in/cert_sheet.dart';

CoreError _error({required bool changed}) => CoreError(
  kind: changed ? CoreErrorKind.certChanged : CoreErrorKind.certUntrusted,
  message: 'cert',
  oldFingerprint: changed ? '1122' : null,
  certInfo: CertInfo(
    host: '192.168.8.1',
    port: 443,
    subject: 'CN=my router',
    issuer: 'CN=my ca',
    validFrom: DateTime(2025, 3, 4),
    validTo: DateTime(2030, 1, 20),
    fingerprint: 'abcd',
  ),
);

Future<List<bool>> _open(WidgetTester t, CoreError error) async {
  final answers = <bool>[];
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keystoneLight(),
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () async => answers.add(await showCertSheet(c, error)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return answers;
}

void main() {
  testWidgets('an unknown certificate shows who made it', (t) async {
    await _open(t, _error(changed: false));
    expect(find.text('Trust this router?'), findsOneWidget);
    expect(
      find.textContaining('192.168.8.1:443 uses a certificate'),
      findsOneWidget,
    );
    expect(find.text('Made for'), findsOneWidget);
    expect(find.text('CN=my router'), findsOneWidget);
    expect(find.text('Made by'), findsOneWidget);
    expect(find.text('Good from'), findsOneWidget);
    expect(find.text('4 Mar 2025 to 20 Jan 2030'), findsOneWidget);
    expect(find.text('Fingerprint'), findsOneWidget);
    expect(find.text('AB:CD'), findsOneWidget);
    expect(find.text('Before'), findsNothing);
  });

  testWidgets('a changed certificate shows both fingerprints', (t) async {
    await _open(t, _error(changed: true));
    expect(find.text("The router's certificate changed"), findsOneWidget);
    expect(
      find.textContaining('shows a different certificate'),
      findsOneWidget,
    );
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('11:22'), findsOneWidget);
    expect(find.text('AB:CD'), findsOneWidget);
  });

  testWidgets('Trust it answers yes', (t) async {
    final answers = await _open(t, _error(changed: false));
    await t.tap(find.text('Trust it'));
    await t.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('Cancel answers no', (t) async {
    final answers = await _open(t, _error(changed: true));
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(answers, [false]);
  });
}
