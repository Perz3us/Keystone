// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/design/keystone_tokens.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum PaletteChoice {
  amber('Keystone Indigo', 'Indigo with a violet edge', LucideIcons.palette),
  dynamicTheme(
    'Material You',
    'Colours taken from your wallpaper',
    LucideIcons.sparkles,
  );

  const PaletteChoice(this.label, this.subtitle, this.icon);

  final String label;
  final String subtitle;
  final IconData icon;
}

const Color brandBlueLight = Color(0xFF276ED2);
const Color brandBlueDark = Color(0xFF70A6F5);

const Color lightPaper = Color(0xFFF5F7F9);
const Color lightCard = Color(0xFFFDFDFF);
const Color darkPaper = Color(0xFF0B0E13);
const Color darkCard = Color(0xFF1C222B);

const _wallpaperSeed = Color(0xFF3B82F6);

final ColorScheme wallpaperFallbackLight = ColorScheme.fromSeed(
  seedColor: _wallpaperSeed,
);

final ColorScheme wallpaperFallbackDark = ColorScheme.fromSeed(
  seedColor: _wallpaperSeed,
  brightness: Brightness.dark,
);

class _Shade {
  const _Shade({
    required this.scaffold,
    required this.surface,
    required this.fieldFill,
    required this.colors,
    required this.icons,
  });

  final Color scaffold;
  final Color surface;
  final Color fieldFill;
  final KeystoneColors colors;
  final Brightness icons;
}

const _lightShade = _Shade(
  scaffold: lightPaper,
  surface: lightCard,
  fieldFill: Color(0xFFF0F3F6),
  colors: KeystoneColors.light,
  icons: Brightness.dark,
);

const _darkShade = _Shade(
  scaffold: darkPaper,
  surface: darkCard,
  fieldFill: Color(0xFF101419),
  colors: KeystoneColors.dark,
  icons: Brightness.light,
);

const _indigoLight = ColorScheme.light(
  primary: brandBlueLight,
  onPrimary: Color(0xFFFDFDFF),
  primaryContainer: Color(0xFFD8E9FF),
  onPrimaryContainer: Color(0xFF0B3F86),
  secondary: brandBlueLight,
  onSecondary: Color(0xFFFDFDFF),
  secondaryContainer: Color(0xFFE6ECF3),
  onSecondaryContainer: Color(0xFF2D333D),
  tertiary: Color(0xFF219761),
  onTertiary: Color(0xFFFDFDFF),
  tertiaryContainer: Color(0xFFDDF2E7),
  onTertiaryContainer: Color(0xFF0F5535),
  error: Color(0xFFC93B3B),
  onError: Color(0xFFFDFDFF),
  errorContainer: Color(0xFFFBE4E4),
  onErrorContainer: Color(0xFF8E2424),
  surface: lightCard,
  onSurface: Color(0xFF151B24),
  surfaceContainerLowest: Color(0xFFFDFDFF),
  surfaceContainerLow: Color(0xFFF0F3F6),
  surfaceContainer: Color(0xFFE9EDF2),
  surfaceContainerHigh: Color(0xFFE3E8EE),
  surfaceContainerHighest: Color(0xFFDBDEE3),
  onSurfaceVariant: Color(0xFF626A75),
  outline: Color(0xFFC2C7CE),
  outlineVariant: Color(0xFFDBDEE3),
  inverseSurface: Color(0xFF151B24),
  onInverseSurface: Color(0xFFECEFF3),
  inversePrimary: brandBlueLight,
);

const _indigoDark = ColorScheme.dark(
  primary: brandBlueDark,
  onPrimary: Color(0xFF0A0D12),
  primaryContainer: Color(0xFF16273F),
  onPrimaryContainer: Color(0xFFB9D3FA),
  secondary: brandBlueDark,
  onSecondary: Color(0xFF0A0D12),
  secondaryContainer: Color(0xFF1B2129),
  onSecondaryContainer: Color(0xFFCED1D6),
  tertiary: Color(0xFF58C38B),
  onTertiary: Color(0xFF0A0D12),
  tertiaryContainer: Color(0xFF13291E),
  onTertiaryContainer: Color(0xFFB8E8CD),
  error: Color(0xFFF2716A),
  onError: Color(0xFF0A0D12),
  errorContainer: Color(0xFF3A1A1A),
  onErrorContainer: Color(0xFFFBC9C6),
  surface: darkCard,
  onSurface: Color(0xFFE6E9EE),
  surfaceContainerLowest: Color(0xFF0B0E13),
  surfaceContainerLow: Color(0xFF11151B),
  surfaceContainer: Color(0xFF161B22),
  surfaceContainerHigh: Color(0xFF1F252E),
  surfaceContainerHighest: Color(0xFF2D343E),
  onSurfaceVariant: Color(0xFF8E95A0),
  outline: Color(0xFF3B434E),
  outlineVariant: Color(0xFF2D343E),
  inverseSurface: Color(0xFFE6E9EE),
  onInverseSurface: Color(0xFF151B24),
  inversePrimary: brandBlueDark,
);

TextStyle _ui({double? fontSize, FontWeight? fontWeight, Color? color}) =>
    KeystoneType.ui(
      TextStyle(fontSize: fontSize, fontWeight: fontWeight, color: color),
    );

WidgetStateProperty<T> _picked<T>(T on, T off) =>
    WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.selected) ? on : off,
    );

RoundedRectangleBorder _round(double r) =>
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));

OutlineInputBorder _edge(Color color, [double width = 1.0]) =>
    OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: color, width: width),
    );

ButtonStyle _pill(ButtonStyle style) => style.copyWith(
  shape: const WidgetStatePropertyAll(StadiumBorder()),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 20, vertical: 12),
  ),
  textStyle: WidgetStatePropertyAll(
    _ui(fontWeight: FontWeight.w600, fontSize: 14),
  ),
);

ThemeData _build(Brightness b, ColorScheme cs, bool dynamic) {
  final light = b == Brightness.light;
  final shade = light ? _lightShade : _darkShade;
  Color pick(Color fromScheme, Color fixed) => dynamic ? fromScheme : fixed;
  final soft = cs.outlineVariant.withValues(alpha: 0.5);
  final menuShape = WidgetStatePropertyAll(_round(16));
  const clear = WidgetStatePropertyAll(Colors.transparent);

  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: cs,
    canvasColor: cs.surfaceContainerHigh,
    textTheme: ThemeData(brightness: b).textTheme.apply(
      fontFamily: KeystoneType.ui(const TextStyle()).fontFamily,
      fontFamilyFallback: const ['Noto Sans', 'Roboto', 'Arial', 'sans-serif'],
    ),
    extensions: [shade.colors],
    scaffoldBackgroundColor: pick(cs.surfaceContainerLowest, shade.scaffold),
    focusColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    splashFactory: InkRipple.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: shade.icons,
        statusBarBrightness: b,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: shade.icons,
        systemNavigationBarContrastEnforced: false,
      ),
      titleTextStyle: _ui(
        fontSize: 20,
        fontWeight: FontWeight.bold,
        color: cs.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.25)),
      ),
      color: pick(light ? cs.surface : cs.surfaceContainer, shade.surface),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.disabled)) {
          return cs.onSurface.withValues(alpha: 0.38);
        }
        if (s.contains(WidgetState.selected)) {
          return pick(cs.onPrimary, KeystoneColors.paper);
        }
        return cs.onSurfaceVariant;
      }),
      trackColor: WidgetStateProperty.resolveWith((s) {
        final on = s.contains(WidgetState.selected);
        if (s.contains(WidgetState.disabled)) {
          return (on ? cs.onSurface : cs.surfaceContainerHighest).withValues(
            alpha: 0.12,
          );
        }
        return on ? cs.primary : cs.surfaceContainerHighest;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.selected)) return Colors.transparent;
        if (s.contains(WidgetState.disabled)) {
          return cs.onSurface.withValues(alpha: 0.12);
        }
        return cs.outline.withValues(alpha: 0.5);
      }),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: cs.surfaceContainerHigh,
      selectedColor: cs.primaryContainer,
      labelStyle: TextStyle(color: cs.onSurface),
      shape: _round(8),
      side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.3)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: pick(cs.surfaceContainer, shade.surface),
      indicatorColor: cs.primaryContainer,
      iconTheme: _picked(
        IconThemeData(color: cs.onPrimaryContainer),
        IconThemeData(color: cs.onSurfaceVariant),
      ),
      labelTextStyle: _picked(
        _ui(fontSize: 11, fontWeight: FontWeight.bold, color: cs.primary),
        _ui(
          fontSize: 11,
          fontWeight: FontWeight.normal,
          color: cs.onSurfaceVariant,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: pick(cs.surfaceContainerLowest, shade.scaffold),
      indicatorColor: cs.primaryContainer,
      selectedIconTheme: IconThemeData(color: cs.onPrimaryContainer),
      unselectedIconTheme: IconThemeData(color: cs.onSurfaceVariant),
      selectedLabelTextStyle: _ui(
        color: cs.primary,
        fontWeight: FontWeight.bold,
        fontSize: 12,
      ),
      unselectedLabelTextStyle: _ui(color: cs.onSurfaceVariant, fontSize: 12),
    ),
    navigationDrawerTheme: NavigationDrawerThemeData(
      backgroundColor: pick(cs.surfaceContainerLow, shade.surface),
      indicatorColor: cs.primaryContainer,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: pick(cs.surfaceContainerLow, shade.fieldFill),
      border: _edge(soft),
      enabledBorder: _edge(soft),
      focusedBorder: _edge(cs.primary, 1.8),
      errorBorder: _edge(cs.error, 1.5),
      focusedErrorBorder: _edge(cs.error, 2.0),
      hintStyle: TextStyle(
        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
        fontSize: 14,
      ),
      labelStyle: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
      prefixIconColor: cs.onSurfaceVariant,
      suffixIconColor: cs.onSurfaceVariant,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: _pill(ElevatedButton.styleFrom(elevation: 1)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: _pill(FilledButton.styleFrom()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: _pill(
        OutlinedButton.styleFrom(side: BorderSide(color: cs.outlineVariant)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: _round(16),
      backgroundColor: cs.primaryContainer,
      foregroundColor: cs.onPrimaryContainer,
      elevation: 3,
      focusElevation: 3,
      hoverElevation: 4,
      highlightElevation: 6,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: _round(12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        textStyle: _ui(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
    ),
    dividerTheme: DividerThemeData(
      color: cs.outlineVariant.withValues(alpha: 0.3),
      thickness: 1.0,
      space: 1.0,
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: cs.primary,
      labelColor: cs.primary,
      unselectedLabelColor: cs.onSurfaceVariant,
      dividerColor: Colors.transparent,
      labelStyle: _ui(fontWeight: FontWeight.bold, fontSize: 14),
      unselectedLabelStyle: _ui(fontWeight: FontWeight.normal, fontSize: 14),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: cs.onSurfaceVariant,
      textColor: cs.onSurface,
      titleTextStyle: _ui(
        fontWeight: FontWeight.w600,
        fontSize: 15,
        color: cs.onSurface,
      ),
      subtitleTextStyle: _ui(fontSize: 12, color: cs.onSurfaceVariant),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: cs.error,
      textColor: cs.onError,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: cs.inverseSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: TextStyle(color: cs.onInverseSurface, fontSize: 12),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shape: _round(16),
      textStyle: _ui(fontSize: 14, color: cs.onSurface),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(cs.surfaceContainerHigh),
        surfaceTintColor: clear,
        shape: menuShape,
        elevation: const WidgetStatePropertyAll(4),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(cs.surfaceContainerHigh),
        surfaceTintColor: clear,
        shape: menuShape,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: cs.inverseSurface,
      contentTextStyle: TextStyle(color: cs.onInverseSurface),
      shape: _round(12),
      behavior: SnackBarBehavior.floating,
    ),
    searchBarTheme: SearchBarThemeData(
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStatePropertyAll(
        cs.surfaceContainerHighest.withValues(alpha: 0.65),
      ),
      hintStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
      ),
      textStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 13, color: cs.onSurface),
      ),
      shape: menuShape,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: _picked(cs.secondaryContainer, cs.surfaceContainerLow),
        foregroundColor: _picked(cs.onSecondaryContainer, cs.onSurfaceVariant),
        side: WidgetStatePropertyAll(BorderSide(color: soft)),
        shape: menuShape,
      ),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: _round(28),
      titleTextStyle: _ui(
        fontSize: 18,
        fontWeight: FontWeight.bold,
        color: cs.onSurface,
      ),
      contentTextStyle: _ui(fontSize: 14, color: cs.onSurfaceVariant),
      actionsPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: pick(
        light ? cs.surfaceContainerLow : cs.surfaceContainer,
        shade.surface,
      ),
      surfaceTintColor: Colors.transparent,
      elevation: 1,
      showDragHandle: true,
      dragHandleColor: cs.onSurfaceVariant.withValues(alpha: 0.4),
      dragHandleSize: const Size(32, 4),
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
  );
}

ThemeData _themeFor(
  Brightness brightness,
  ColorScheme? fromWallpaper,
  PaletteChoice palette,
) {
  final wallpaper = palette == PaletteChoice.dynamicTheme;
  final light = brightness == Brightness.light;
  final scheme =
      fromWallpaper?.harmonized() ??
      (wallpaper
          ? (light ? wallpaperFallbackLight : wallpaperFallbackDark)
          : (light ? _indigoLight : _indigoDark));
  return _build(brightness, scheme, fromWallpaper != null || wallpaper);
}

ThemeData keystoneLight({
  ColorScheme? dynamicColorScheme,
  PaletteChoice palette = PaletteChoice.amber,
}) => _themeFor(Brightness.light, dynamicColorScheme, palette);

ThemeData keystoneDark({
  ColorScheme? dynamicColorScheme,
  PaletteChoice palette = PaletteChoice.amber,
}) => _themeFor(Brightness.dark, dynamicColorScheme, palette);
