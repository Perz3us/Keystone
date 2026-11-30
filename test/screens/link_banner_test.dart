// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/poll/link.dart';
import 'package:keystone/core/theme_prefs.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/screens/main_screen.dart';
import 'package:keystone/utils/error_words.dart';

import '../support/reviewer.dart';

class _Link extends LinkNotifier {
  @override
  LinkState build() => LinkState.connected;

  void set(LinkState s) => state = s;
}

Future<_Link> _mainScreen(WidgetTester tester, {ThemeData? theme}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        reviewerAs(true),
        linkProvider.overrideWith(_Link.new),
        if (theme != null)
          themePrefsAt((mode: ThemeMode.dark, wallpaper: true)),
      ],
      child: MaterialApp(
        theme: theme,
        darkTheme: theme,
        themeMode: theme == null ? ThemeMode.system : ThemeMode.dark,
        home: const MainScreen(initialTab: 0),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
        tester.element(find.byType(MainScreen)),
      ).read(linkProvider.notifier)
      as _Link;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  setUp(() => HomePrefsStore.instance.value = const HomePrefs(flow: false));
  setUp(forgetTaps);

  test('a repeated action inside its cooldown is held back and counted', () {
    const wait = Duration(seconds: 2);
    expect(tapTooSoon('reboot', window: wait), isFalse);
    expect(tapTooSoon('reboot', window: wait), isTrue);
    expect(tapsHeldBack('reboot'), 1);
    forgetTaps('reboot');
    expect(tapTooSoon('reboot', window: wait), isFalse);
  });

  testWidgets('the banner follows the router link', (tester) async {
    final link = await _mainScreen(tester);

    link.set(LinkState.reconnecting);
    await tester.pumpAndSettle();
    expect(find.text('Reconnecting to the router…'), findsOneWidget);

    link.set(LinkState.disconnected);
    await tester.pumpAndSettle();
    expect(find.text('Router disconnected'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    link.set(LinkState.connected);
    await tester.pumpAndSettle();
    expect(find.text('Router disconnected'), findsNothing);
    expect(find.text('Reconnecting to the router…'), findsNothing);
  });

  testWidgets('the banner text uses the wallpaper theme colours', (
    tester,
  ) async {
    final theme = keystoneDark(
      dynamicColorScheme: wallpaperFallbackDark,
      palette: PaletteChoice.dynamicTheme,
    );
    final link = await _mainScreen(tester, theme: theme);
    link.set(LinkState.reconnecting);
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.text('Reconnecting to the router…'));
    expect(text.style?.color, theme.colorScheme.onPrimaryContainer);
  });
}
