import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/router/logs_screen.dart';

LogLine _e(int i, String msg, String level, {String source = 'dnsmasq'}) =>
    LogLine(
      ts: 1800000000 + i,
      level: level,
      source: source,
      text: msg,
      raw: const {},
    );

Future<List<bool>> _pump(WidgetTester t, {String? problem}) async {
  final asked = <bool>[];
  await t.pumpWidget(
    MaterialApp(
      theme: keystoneLight(),
      home: Scaffold(
        body: LogsView(
          kernel: false,
          entries: [
            _e(1, 'DHCPACK to phone', 'info'),
            _e(2, 'link down', 'err', source: 'netifd'),
            _e(3, 'retrying', 'warn', source: 'netifd'),
          ],
          problem: problem,
          onKernel: asked.add,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return asked;
}

void main() {
  testWidgets('newest first, with what wrote each line', (t) async {
    await _pump(t);
    double y(String s) => t.getTopLeft(find.text(s)).dy;
    expect(y('retrying'), lessThan(y('DHCPACK to phone')));
    expect(find.textContaining('netifd'), findsWidgets);
  });

  testWidgets('search narrows the lines', (t) async {
    await _pump(t);
    await t.enterText(find.byType(TextField), 'phone');
    await t.pumpAndSettle();
    expect(find.text('DHCPACK to phone'), findsOneWidget);
    expect(find.text('link down'), findsNothing);
  });

  testWidgets('problems only keeps errors and warnings', (t) async {
    await _pump(t);
    await t.tap(find.text('Problems'));
    await t.pumpAndSettle();
    expect(find.text('DHCPACK to phone'), findsNothing);
    expect(find.text('link down'), findsOneWidget);
    expect(find.text('retrying'), findsOneWidget);
  });

  testWidgets('says when there is nothing to show', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keystoneLight(),
        home: Scaffold(
          body: LogsView(kernel: false, entries: const [], onKernel: (_) {}),
        ),
      ),
    );
    expect(find.text('The log is empty.'), findsOneWidget);
    await _pump(t);
    await t.enterText(find.byType(TextField), 'zzz');
    await t.pumpAndSettle();
    expect(find.text('Nothing matches.'), findsOneWidget);
  });

  testWidgets('switching to the kernel log asks for it', (t) async {
    final asked = await _pump(t);
    await t.tap(find.text('Kernel'));
    expect(asked, [true]);
  });

  testWidgets("says why when the log can't be read", (t) async {
    await _pump(t, problem: "This sign-in isn't allowed to read logs.");
    expect(
      find.text("This sign-in isn't allowed to read logs."),
      findsOneWidget,
    );
  });
}
