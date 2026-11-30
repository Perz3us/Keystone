// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/design/breakpoints.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/screens/main_screen.dart';
import 'package:keystone/screens/splash_screen.dart';
import 'package:keystone/utils/os_platform_integration.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/static_lease_form.dart';
import 'package:keystone/widgets/ban_sheet.dart';

import '../support/reviewer.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void _window(WidgetTester tester, Size size, {FakeViewPadding? padding}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  if (padding != null) tester.view.padding = padding;
  addTearDown(tester.view.reset);
}

Future<(bool, bool)> _layout(WidgetTester tester) async {
  late (bool, bool) seen;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          seen = (
            KsBreakpoints.isTablet(context),
            KsBreakpoints.isExpanded(context),
          );
          return const SizedBox();
        },
      ),
    ),
  );
  return seen;
}

Widget _clampedApp(double asked, void Function(BuildContext) open) =>
    ProviderScope(
      child: MaterialApp(
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
              textScaler: mq.textScaler.clamp(
                minScaleFactor: 0.85,
                maxScaleFactor: 1.45,
              ),
            ),
            child: child!,
          );
        },
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(asked)),
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => open(context),
                child: const Text('show'),
              ),
            ),
          ),
        ),
      ),
    );

void _banSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder: (_) => BanSheet(
    macAddress: '0A:0B:0C:0D:0E:0F',
    clientName: 'Hallway-Tablet',
    onBan: (_) async {},
  ),
);

Future<void> _show(WidgetTester tester) async {
  await tester.tap(find.text('show'));
  await tester.pumpAndSettle();
}

Widget _demoApp(Widget home) => ProviderScope(
  overrides: [reviewerAs(true)],
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});

  setUp(() => fakePhoneAddresses({'192.168.1.50'}));
  tearDown(() => fakePhoneAddresses(null));

  group('breakpoints', () {
    for (final (size, tablet, expanded) in [
      (const Size(360, 360), false, false),
      (const Size(720, 340), false, false),
      (const Size(800, 600), true, false),
      (const Size(1280, 800), true, true),
      (const Size(411, 891), false, null),
      (const Size(891, 411), false, null),
      (const Size(485, 1040), false, null),
      (const Size(1040, 485), false, null),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}', (
        tester,
      ) async {
        _window(tester, size);
        final (isTablet, isExpanded) = await _layout(tester);
        expect(isTablet, tablet);
        if (expanded != null) expect(isExpanded, expanded);
      });
    }

    testWidgets('a flat hinge spans to tablet, a half-open fold does not', (
      tester,
    ) async {
      _window(tester, const Size(580, 900));
      addTearDown(tester.view.resetDisplayFeatures);
      expect((await _layout(tester)).$1, isFalse);

      tester.view.displayFeatures = const [
        DisplayFeature(
          bounds: Rect.fromLTWH(285, 0, 10, 900),
          type: DisplayFeatureType.hinge,
          state: DisplayFeatureState.postureFlat,
        ),
      ];
      expect((await _layout(tester)).$1, isTrue);

      tester.view.displayFeatures = const [
        DisplayFeature(
          bounds: Rect.fromLTWH(0, 440, 580, 20),
          type: DisplayFeatureType.fold,
          state: DisplayFeatureState.postureHalfOpened,
        ),
      ];
      expect((await _layout(tester)).$1, isFalse);
    });
  });

  group('sheets and dialogs in small windows', () {
    testWidgets('the block sheet fits a 320x500 pop-up window', (tester) async {
      _window(tester, const Size(320, 500));
      await tester.pumpWidget(_clampedApp(1, _banSheet));
      await _show(tester);
      expect(find.text('Block Hallway-Tablet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the block sheet fits at the 1.45x text cap', (tester) async {
      _window(tester, const Size(360, 640));
      await tester.pumpWidget(_clampedApp(2, _banSheet));
      await _show(tester);
      expect(find.text('Block Hallway-Tablet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the fixed address dialog fits at the 1.45x text cap', (
      tester,
    ) async {
      _window(tester, const Size(360, 640));
      await tester.pumpWidget(
        _clampedApp(
          2,
          (c) =>
              showDialog(context: c, builder: (_) => const StaticLeaseForm()),
        ),
      );
      await _show(tester);
      expect(find.text('Give a fixed address'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the file saved prompt fits 320x480 at 1.45x', (tester) async {
      _window(tester, const Size(320, 480));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async {
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      const saved = SavedFile(
        path: '/storage/emulated/0/Download/router-backup-2026-03-14.tar.gz',
        inDownloads: true,
        where: 'Downloads folder',
      );
      await tester.pumpWidget(
        _clampedApp(
          1.45,
          (c) => showSavedFileDialog(
            c,
            saved,
            title: 'Backup saved',
            pathLabel: 'Backup path',
            icon: LucideIcons.circleCheck,
            accent: Colors.teal,
          ),
        ),
      );
      await _show(tester);
      expect(find.text('Backup saved'), findsOneWidget);
      expect(find.text('Downloads folder'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('safe areas', () {
    testWidgets('the splash title sits below a Dynamic Island', (tester) async {
      _window(
        tester,
        const Size(393, 852),
        padding: const FakeViewPadding(top: 59, bottom: 34),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(_demoApp(const SplashScreen()));
        await Future<void>.delayed(const Duration(milliseconds: 600));
      });
      expect(tester.takeException(), isNull);
      final title = find.text('Keystone');
      expect(title, findsOneWidget);
      expect(tester.getTopLeft(title).dy, greaterThanOrEqualTo(59));
    });

    testWidgets('the More tab fits a small phone at 1.4x text', (tester) async {
      _window(
        tester,
        const Size(375, 667),
        padding: const FakeViewPadding(top: 20),
      );
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(375, 667),
            padding: EdgeInsets.only(top: 20),
            textScaler: TextScaler.linear(1.4),
          ),
          child: _demoApp(const MainScreen(initialTab: 4)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.byType(MainScreen), findsOneWidget);
    });

    testWidgets('the More tab fits a 320 wide slide-over', (tester) async {
      _window(
        tester,
        const Size(320, 1024),
        padding: const FakeViewPadding(top: 24, bottom: 20),
      );
      await tester.pumpWidget(_demoApp(const MainScreen(initialTab: 4)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.byType(MainScreen), findsOneWidget);
    });
  });
}
