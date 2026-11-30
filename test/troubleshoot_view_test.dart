import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/diagnostics/screens/diagnostics_screen.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';

Widget _app(Widget w) => MaterialApp(
  theme: keystoneLight(),
  home: Scaffold(body: ListView(children: [w])),
);

void main() {
  testWidgets('before the check: what it does, and the button', (t) async {
    var ran = 0;
    await t.pumpWidget(_app(CheckView(running: false, onRun: () => ran++)));
    expect(find.textContaining('changes nothing'), findsOneWidget);
    await t.tap(find.text('Check everything'));
    expect(ran, 1);
  });

  testWidgets('while checking: progress and the step', (t) async {
    await t.pumpWidget(
      _app(const CheckView(running: true, progress: 0.4, step: 'Names')),
    );
    expect(find.text('Names'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
  });

  testWidgets('after: the summary and each problem with its steps', (t) async {
    await t.pumpWidget(
      _app(
        const CheckView(
          running: false,
          report: CheckReport(
            verdict: CheckStatus.failureConfirmed,
            headline: 'Names are not working.',
            findings: [
              Finding(
                'The DNS server is not answering',
                'Websites by name fail; addresses work.',
                CheckStatus.failureConfirmed,
                ['Restart the address service'],
              ),
              Finding('The cable is fine', '', CheckStatus.healthy, []),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Names are not working.'), findsOneWidget);
    expect(find.text('The DNS server is not answering'), findsOneWidget);
    expect(find.text('1. Restart the address service'), findsOneWidget);
    expect(find.text('The cable is fine'), findsNothing);
    expect(find.text('Check again'), findsOneWidget);
  });

  test('ping in plain words', () {
    PingResult p(int got, {String? err}) => PingResult(
      target: '1.1.1.1',
      success: got > 0,
      sent: 5,
      received: got,
      avg: got > 0 ? 12.4 : null,
      max: got > 0 ? 30 : null,
      error: err,
    );
    expect(pingLine(p(5)), '5 of 5 answered · 12 ms on average, slowest 30 ms');
    expect(pingLine(p(0)), "1.1.1.1 didn't answer.");
  });

  test('checks in plain words; problems keep what the engine saw', () {
    expect(plainCheck('dns_resolution', CheckStatus.healthy, 'x'), (
      'Website names',
      'Names turn into addresses.',
    ));
    expect(
      plainCheck('dns_resolution', CheckStatus.failureConfirmed, 'NXDOMAIN'),
      ('Website names', 'NXDOMAIN'),
    );
    expect(plainCheck('new_check', CheckStatus.healthy, 'ok').$1, 'new_check');
  });
}
