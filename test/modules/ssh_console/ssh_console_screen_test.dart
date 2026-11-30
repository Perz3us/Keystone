// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/modules/ssh_console/screens/ssh_console_screen.dart';
import 'package:keystone/modules/ssh_console/terminal_provider.dart';

import 'support.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Widget _app(ProviderContainer c, Widget home) => UncontrolledProviderScope(
  container: c,
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ),
);

void main() {
  testWidgets('reviewer mode shows the demo terminal and the key bar', (
    tester,
  ) async {
    final c = container(MemoryKeyValueStore(), reviewer: true);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const SshConsoleScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(TerminalView), findsOneWidget);
    expect(find.text('Terminal · Connected'), findsOneWidget);
    for (final label in ['Ctrl+C', 'Esc', 'Tab']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
    expect(find.byIcon(LucideIcons.chevronLeft), findsOneWidget);
    expect(find.textContaining('This is one session'), findsOneWidget);
    expect(find.text('Reconnect'), findsNothing);
  });

  testWidgets('a missing password shows the password strip', (tester) async {
    final c = container(routerKv(password: ''));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const SshConsoleScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Terminal · Needs the password'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.textContaining('used for this session only'), findsOneWidget);
  });

  testWidgets('leaving the screen ends the session', (tester) async {
    final c = container(routerKv());
    addTearDown(c.dispose);
    final link = FakeLink();
    final sub = c.listen(terminalProvider('r1'), (_, _) {});
    c.read(terminalProvider('r1').notifier).linkFor = () => link;
    await tester.pumpWidget(_app(c, const SshConsoleScreen()));
    sub.close();
    await tester.pumpAndSettle();
    expect(find.text('Terminal · Connected'), findsOneWidget);
    await tester.pumpWidget(_app(c, const SizedBox()));
    await tester.pumpAndSettle();
    expect(link.closed, isTrue);
  });
}
