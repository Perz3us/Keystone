// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/screens/main_screen.dart';

import '../support/reviewer.dart';

const _ask = 'Exit Keystone?';

Future<void> _start(WidgetTester tester, int tab) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [reviewerAs(true)],
      child: MaterialApp(home: MainScreen(initialTab: tab)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<bool> _back(WidgetTester tester) async {
  final handled = await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  return handled;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  setUp(() => HomePrefsStore.instance.value = const HomePrefs(flow: false));

  testWidgets('back on another tab goes home and keeps the app open', (
    tester,
  ) async {
    await _start(tester, 3);
    expect(await _back(tester), isTrue);
    expect(find.text(_ask), findsNothing);
  });

  testWidgets('back on home asks before leaving, and Cancel stays', (
    tester,
  ) async {
    await _start(tester, 0);
    expect(await _back(tester), isTrue);
    expect(find.text(_ask), findsOneWidget);
    expect(find.text('Close Keystone now?'), findsOneWidget);
    expect(find.text('Exit'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text(_ask), findsNothing);
  });

  testWidgets('back walks through the tabs visited before asking', (
    tester,
  ) async {
    await _start(tester, 0);
    for (final tab in ['Devices', 'Wi-Fi']) {
      await tester.tap(find.text(tab).first);
      await tester.pumpAndSettle();
    }
    await _back(tester);
    expect(find.text(_ask), findsNothing);
    await _back(tester);
    expect(find.text(_ask), findsNothing);
    await _back(tester);
    expect(find.text(_ask), findsOneWidget);
  });
}
