// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:keystone/background/background_check.dart';
import 'package:keystone/background/notifier.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/theme_prefs.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/screens/main_screen.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/screens/splash_screen.dart';
import 'package:keystone/utils/error_words.dart';
import 'package:keystone/utils/logger.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LucideIcons.forceCompileTimeTreeShaking();
  GoogleFonts.config.allowRuntimeFetching = false;
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  addBundledLicences();
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 30 * 1024 * 1024
    ..maximumSize = 100;
  ErrorWidget.builder = _brokenWidget;
  final theme = await _restore();
  runApp(
    ProviderScope(
      overrides: [if (theme != null) themePrefsAt(theme)],
      child: const KeystoneApp(),
    ),
  );
  unawaited(startBackground());
  if (Platform.isAndroid) unawaited(listenForAlertTaps());
}

Future<ThemePrefs?> _restore() async {
  try {
    await loadKeystoneFont();
    return await loadThemePrefs();
  } catch (e, st) {
    Logger.exception('Startup restore failed', e, st);
    return null;
  }
}

Widget _brokenWidget(FlutterErrorDetails d) {
  Logger.exception(
    'Widget build failed',
    d.exception,
    d.stack ?? StackTrace.current,
  );
  if (!kDebugMode) return const SizedBox.shrink();
  final e = d.exception;
  return ErrorWidget.withDetails(
    message: '$e',
    error: e is FlutterError ? e : null,
  );
}

class _Scroll extends MaterialScrollBehavior {
  const _Scroll();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => super
      .getScrollPhysics(context)
      .applyTo(const AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(_, Widget child, _) => child;
}

final _pages = <String, WidgetBuilder>{
  '/splash': (_) => const SplashScreen(),
  '/login': (_) => const SignInScreen(),
  '/': (_) => const MainScreen(),
};

class KeystoneApp extends ConsumerWidget {
  const KeystoneApp({super.key});

  Widget _frame(BuildContext context, Widget? page) =>
      MediaQuery.withClampedTextScaling(
        minScaleFactor: 0.85,
        maxScaleFactor: 2.5,
        child: KeystoneFontScope(child: page ?? const SizedBox.shrink()),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themePrefsProvider.select((t) => t.mode));
    return ValueListenableBuilder(
      valueListenable: KeystoneType.font,
      builder: (_, _, _) => MaterialApp(
        title: 'Keystone',
        debugShowCheckedModeBanner: false,
        navigatorKey: appNavigatorKey,
        navigatorObservers: [coreRouteObserver],
        theme: keystoneLight(),
        darkTheme: keystoneDark(),
        themeMode: mode,
        scrollBehavior: const _Scroll(),
        locale: const Locale('en'),
        supportedLocales: const [Locale('en')],
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: _frame,
        routes: _pages,
        initialRoute: '/splash',
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/splash'),
            builder: _pages['/splash']!,
          ),
        ],
      ),
    );
  }
}

const _licenses = {
  'assets/fonts/OFL.txt': ['google_fonts', 'Geist', 'Geist Mono'],
  'assets/fonts/OFL-Onest.txt': ['Onest'],
  'assets/fonts/OFL-SchibstedGrotesk.txt': ['Schibsted Grotesk'],
  'assets/licenses/keystone.txt': ['Keystone'],
  'assets/licenses/advanced_reboot.txt': ['luci-app-advanced-reboot (OpenWrt)'],
  'assets/licenses/dartssh2.txt': ['dartssh2'],
  'assets/licenses/xterm.txt': ['xterm'],
  'assets/licenses/dynamic_color.txt': ['dynamic_color'],
};

void addBundledLicences() {
  LicenseRegistry.addLicense(() async* {
    for (final MapEntry(key: asset, value: names) in _licenses.entries) {
      yield LicenseEntryWithLineBreaks(
        names,
        await rootBundle.loadString(asset),
      );
    }
  });
}
