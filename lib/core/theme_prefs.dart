// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/secure_kv.dart';
import 'package:keystone/design/keystone_theme.dart';

typedef ThemePrefs = ({ThemeMode mode, bool wallpaper});

const _modeKey = 'themeMode';
const _paletteKey = 'appThemePalette';
const _dynamicKey = 'useDynamicTheme';

Future<ThemePrefs> loadThemePrefs([KeyValueStore? secure]) async {
  final prefs = await SharedPreferences.getInstance();
  final store = secure ?? SecureKeyValueStore();
  Future<String?> read(String key) async {
    try {
      return await store.read(key);
    } catch (_) {
      return null;
    }
  }

  var modeName = prefs.getString(_modeKey);
  if (modeName == null) {
    modeName = switch (await read(_modeKey)) {
      'dark' => 'dark',
      'light' => 'light',
      _ => 'system',
    };
    await prefs.setString(_modeKey, modeName);
  }
  final mode = ThemeMode.values.firstWhere(
    (m) => m.name == modeName,
    orElse: () => ThemeMode.system,
  );

  var palette = prefs.getString(_paletteKey);
  if (palette == null) {
    palette =
        await read(_paletteKey) ??
        (await read(_dynamicKey) == 'true'
            ? PaletteChoice.dynamicTheme.name
            : PaletteChoice.amber.name);
    await prefs.setString(_paletteKey, palette);
    await prefs.setBool(
      _dynamicKey,
      palette == PaletteChoice.dynamicTheme.name,
    );
  }
  return (mode: mode, wallpaper: palette == PaletteChoice.dynamicTheme.name);
}

class ThemePrefsNotifier extends Notifier<ThemePrefs> {
  @override
  ThemePrefs build() => (mode: ThemeMode.system, wallpaper: false);

  Future<void> setMode(ThemeMode mode) async {
    state = (mode: mode, wallpaper: state.wallpaper);
    try {
      await (await SharedPreferences.getInstance()).setString(
        _modeKey,
        mode.name,
      );
    } catch (_) {}
    try {
      await ref.read(keyValueStoreProvider).write(_modeKey, mode.name);
    } catch (_) {}
  }
}

final themePrefsProvider = NotifierProvider<ThemePrefsNotifier, ThemePrefs>(
  ThemePrefsNotifier.new,
);

Override themePrefsAt(ThemePrefs initial) =>
    themePrefsProvider.overrideWith(() => _Seeded(initial));

class _Seeded extends ThemePrefsNotifier {
  _Seeded(this._initial);

  final ThemePrefs _initial;

  @override
  ThemePrefs build() => _initial;
}
