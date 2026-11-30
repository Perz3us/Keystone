// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/design/keystone_tokens.dart';

void main() {
  test('indigo light and dark keep their fixed colours', () {
    final light = keystoneLight();
    final dark = keystoneDark();
    expect(light.scaffoldBackgroundColor, const Color(0xFFF5F7F9));
    expect(dark.scaffoldBackgroundColor, const Color(0xFF0B0E13));
    expect(light.cardTheme.color, const Color(0xFFFDFDFF));
    expect(dark.cardTheme.color, const Color(0xFF1C222B));
    expect(light.inputDecorationTheme.fillColor, const Color(0xFFF0F3F6));
    expect(dark.inputDecorationTheme.fillColor, const Color(0xFF101419));
    expect(light.colorScheme.primary, const Color(0xFF276ED2));
    expect(dark.colorScheme.primary, const Color(0xFF70A6F5));
    expect(light.extension<KeystoneColors>(), KeystoneColors.light);
    expect(dark.extension<KeystoneColors>(), KeystoneColors.dark);
    expect(
      light.appBarTheme.systemOverlayStyle!.statusBarIconBrightness,
      Brightness.dark,
    );
    expect(
      dark.appBarTheme.systemOverlayStyle!.statusBarIconBrightness,
      Brightness.light,
    );
    expect(
      light.switchTheme.thumbColor!.resolve({WidgetState.selected}),
      KeystoneColors.paper,
    );
  });

  test('wallpaper colours take the surfaces from the scheme', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.green);
    final t = keystoneLight(dynamicColorScheme: scheme);
    final cs = t.colorScheme;
    expect(t.scaffoldBackgroundColor, cs.surfaceContainerLowest);
    expect(t.cardTheme.color, cs.surface);
    expect(t.bottomSheetTheme.backgroundColor, cs.surfaceContainerLow);
    expect(
      t.switchTheme.thumbColor!.resolve({WidgetState.selected}),
      cs.onPrimary,
    );
    final d = keystoneDark(palette: PaletteChoice.dynamicTheme);
    expect(d.cardTheme.color, d.colorScheme.surfaceContainer);
    expect(d.bottomSheetTheme.backgroundColor, d.colorScheme.surfaceContainer);
  });

  test('buttons are pills with the same padding', () {
    final t = keystoneLight();
    for (final s in [
      t.filledButtonTheme.style!,
      t.elevatedButtonTheme.style!,
      t.outlinedButtonTheme.style!,
    ]) {
      expect(s.shape!.resolve({}), const StadiumBorder());
      expect(
        s.padding!.resolve({}),
        const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      );
    }
    expect(t.elevatedButtonTheme.style!.elevation!.resolve({}), 1);
  });
}
