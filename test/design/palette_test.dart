// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/device_network_access_card.dart';

import '../support/device_of.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

ThemeData _light([PaletteChoice p = PaletteChoice.dynamicTheme]) =>
    keystoneLight(palette: p);

ThemeData _dark([PaletteChoice p = PaletteChoice.dynamicTheme]) =>
    keystoneDark(palette: p);

Future<void> _openAccessSheet(
  WidgetTester tester, {
  required String name,
  double scale = 1,
  double height = 640,
}) async {
  tester.view.physicalSize = Size(360, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final device = deviceOf(
    macAddress: '02:1A:2B:3C:4D:5E',
    ipAddress: '192.168.1.77',
    hostname: name,
  );
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: _light(),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    DeviceNetworkAccessCard.present(context, device: device),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Material You palette', () {
    test('is Material 3 with every colour role filled in', () {
      for (final t in [_light(), _dark()]) {
        expect(t.useMaterial3, isTrue);
        final s = t.colorScheme;
        final roles = [
          s.primary,
          s.onPrimary,
          s.primaryContainer,
          s.onPrimaryContainer,
          s.secondary,
          s.onSecondary,
          s.secondaryContainer,
          s.onSecondaryContainer,
          s.tertiary,
          s.onTertiary,
          s.tertiaryContainer,
          s.onTertiaryContainer,
          s.error,
          s.onError,
          s.errorContainer,
          s.onErrorContainer,
          s.surface,
          s.onSurface,
          s.onSurfaceVariant,
          s.surfaceContainerLowest,
          s.surfaceContainerLow,
          s.surfaceContainer,
          s.surfaceContainerHigh,
          s.surfaceContainerHighest,
          s.outline,
          s.outlineVariant,
          s.inverseSurface,
          s.onInverseSurface,
          s.inversePrimary,
        ];
        expect(roles.where((c) => c.a == 0), isEmpty);
      }
    });

    test('places page, card, dialog and sheet on the right surfaces', () {
      final l = _light(), d = _dark();
      final ls = l.colorScheme, ds = d.colorScheme;
      expect(
        [
          l.scaffoldBackgroundColor,
          l.cardTheme.color,
          l.dialogTheme.backgroundColor,
          l.bottomSheetTheme.backgroundColor,
        ],
        [
          ls.surfaceContainerLowest,
          ls.surface,
          ls.surfaceContainerHigh,
          ls.surfaceContainerLow,
        ],
      );
      expect(
        [
          d.scaffoldBackgroundColor,
          d.cardTheme.color,
          d.dialogTheme.backgroundColor,
          d.bottomSheetTheme.backgroundColor,
        ],
        [
          ds.surfaceContainerLowest,
          ds.surfaceContainer,
          ds.surfaceContainerHigh,
          ds.surfaceContainer,
        ],
      );
    });

    test('text on its colours meets WCAG AA', () {
      for (final t in [_light(), _dark()]) {
        final s = t.colorScheme;
        expect(_contrast(s.onPrimary, s.primary), greaterThanOrEqualTo(3));
        for (final (fg, bg) in [
          (s.onPrimaryContainer, s.primaryContainer),
          (s.onSecondaryContainer, s.secondaryContainer),
          (s.onErrorContainer, s.errorContainer),
          (s.onSurface, s.surface),
          (s.onInverseSurface, s.inverseSurface),
        ]) {
          expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5));
        }
      }
    });

    test('takes the phone colours when it gets them', () {
      for (final (b, seed) in [
        (Brightness.light, const Color(0xFF2E7D5B)),
        (Brightness.dark, const Color(0xFF9ED8BC)),
      ]) {
        final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: b);
        final t = b == Brightness.light
            ? keystoneLight(
                dynamicColorScheme: scheme,
                palette: PaletteChoice.dynamicTheme,
              )
            : keystoneDark(
                dynamicColorScheme: scheme,
                palette: PaletteChoice.dynamicTheme,
              );
        expect(t.brightness, b);
        expect(t.colorScheme.primary, scheme.primary);
        expect(t.scaffoldBackgroundColor, scheme.surfaceContainerLowest);
        expect(
          t.cardTheme.color,
          b == Brightness.light ? scheme.surface : scheme.surfaceContainer,
        );
        expect(t.appBarTheme.titleTextStyle?.color, scheme.onSurface);
      }
    });

    test('has a light and a dark fallback scheme', () {
      expect(wallpaperFallbackLight.brightness, Brightness.light);
      expect(wallpaperFallbackDark.brightness, Brightness.dark);
    });
  });

  group('Keystone palette', () {
    test('the picker offers Keystone Indigo and Material You only', () {
      expect(PaletteChoice.values, [
        PaletteChoice.amber,
        PaletteChoice.dynamicTheme,
      ]);
      expect(PaletteChoice.amber.label, 'Keystone Indigo');
      expect(PaletteChoice.dynamicTheme.label, 'Material You');
    });

    test('the amber palette keeps its fixed colours', () {
      final l = _light(PaletteChoice.amber), d = _dark(PaletteChoice.amber);
      expect(l.colorScheme.primary, brandBlueLight);
      expect(l.scaffoldBackgroundColor, lightPaper);
      expect(l.cardTheme.color, lightCard);
      expect(d.colorScheme.primary, brandBlueDark);
      expect(d.scaffoldBackgroundColor, darkPaper);
      expect(d.cardTheme.color, darkCard);
    });

    test('the default build uses neutral surfaces and flat cards', () {
      final l = keystoneLight(dynamicColorScheme: null);
      final d = keystoneDark(dynamicColorScheme: null);
      expect(l.brightness, Brightness.light);
      expect(d.brightness, Brightness.dark);
      expect(l.colorScheme.primary, brandBlueLight);
      expect(d.colorScheme.primary, brandBlueDark);
      expect(l.scaffoldBackgroundColor, lightPaper);
      expect(d.scaffoldBackgroundColor, darkPaper);
      expect(l.cardTheme.color, lightCard);
      expect(d.cardTheme.color, darkCard);
      expect([l.cardTheme.elevation, d.cardTheme.elevation], [0, 0]);
      for (final s in [l.colorScheme, d.colorScheme]) {
        expect(
          _contrast(s.onPrimaryContainer, s.primaryContainer),
          greaterThan(7),
        );
        expect(
          _contrast(s.onSecondaryContainer, s.secondaryContainer),
          greaterThan(7),
        );
      }
    });

    test('switches show a paper thumb on the primary track', () {
      for (final t in [
        keystoneLight(dynamicColorScheme: null),
        keystoneDark(dynamicColorScheme: null),
      ]) {
        final sw = t.switchTheme, on = {WidgetState.selected};
        final s = t.colorScheme;
        expect(sw.thumbColor?.resolve(on), KeystoneColors.paper);
        expect(sw.trackColor?.resolve(on), s.primary);
        expect(s.primary, isNot(KeystoneColors.paper));
        expect(sw.trackOutlineColor?.resolve(on), Colors.transparent);
        expect(sw.thumbColor?.resolve({}), s.onSurfaceVariant);
        expect(sw.trackColor?.resolve({}), s.surfaceContainerHighest);
      }
    });

    testWidgets('an on switch draws in the dark theme', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: keystoneDark(dynamicColorScheme: null),
          home: Scaffold(body: Switch(value: true, onChanged: (_) {})),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Switch), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('titles fall back to Noto Sans and Roboto for other scripts', () {
    final fallback = _light().textTheme.titleMedium?.fontFamilyFallback;
    expect(fallback, containsAll(['Noto Sans', 'Roboto']));
  });

  testWidgets('a long device name wraps instead of being cut', (tester) async {
    await _openAccessSheet(
      tester,
      name: 'Upstairs Media Box With A Very Long Given Name',
    );
    final name = find.byWidgetPredicate(
      (w) => w is Text && (w.data?.contains('Upstairs Media Box') ?? false),
    );
    expect(name, findsOneWidget);
    expect(tester.widget<Text>(name).maxLines ?? 2, greaterThan(1));
  });

  testWidgets('the access sheet copes with 2x text', (tester) async {
    await _openAccessSheet(
      tester,
      name: 'Study Desktop',
      scale: 2,
      height: 800,
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Study Desktop'), findsOneWidget);
  });
}
