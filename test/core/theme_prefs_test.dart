// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/theme_prefs.dart';

class _Kv implements KeyValueStore {
  _Kv([Map<String, String>? values]) : values = values ?? {};
  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  test('reads the cached mode and palette first', () async {
    SharedPreferences.setMockInitialValues({
      'themeMode': 'dark',
      'appThemePalette': 'dynamicTheme',
    });
    final t = await loadThemePrefs(_Kv());
    expect(t, (mode: ThemeMode.dark, wallpaper: true));
  });

  test('falls back to secure storage and caches the result', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final t = await loadThemePrefs(
      _Kv({'themeMode': 'light', 'useDynamicTheme': 'true'}),
    );
    expect(t, (mode: ThemeMode.light, wallpaper: true));
    expect(prefs.getString('themeMode'), 'light');
    expect(prefs.getString('appThemePalette'), 'dynamicTheme');
    expect(prefs.getBool('useDynamicTheme'), isTrue);
  });

  test('defaults to system and the Keystone palette', () async {
    SharedPreferences.setMockInitialValues({});
    final t = await loadThemePrefs(_Kv());
    expect(t, (mode: ThemeMode.system, wallpaper: false));
  });

  test('setMode saves to both stores and keeps the palette', () async {
    SharedPreferences.setMockInitialValues({});
    final kv = _Kv();
    final c = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        themePrefsAt((mode: ThemeMode.system, wallpaper: true)),
      ],
    );
    addTearDown(c.dispose);
    await c.read(themePrefsProvider.notifier).setMode(ThemeMode.dark);
    expect(c.read(themePrefsProvider), (mode: ThemeMode.dark, wallpaper: true));
    expect(
      (await SharedPreferences.getInstance()).getString('themeMode'),
      'dark',
    );
    expect(kv.values['themeMode'], 'dark');
  });
}
