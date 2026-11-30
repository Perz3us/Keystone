// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/l10n/app_localizations.dart';

Map<String, dynamic> _english() =>
    jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
        as Map<String, dynamic>;

Iterable<String> _keys(Map<String, dynamic> arb) =>
    arb.keys.where((k) => !k.startsWith('@'));

String _libSource() => [
  for (final f in Directory('lib').listSync(recursive: true))
    if (f is File && f.path.endsWith('.dart') && !f.path.contains('l10n'))
      f.readAsStringSync(),
].join('\n');

void main() {
  test('English is the only language offered', () {
    expect(AppLocalizations.supportedLocales, [const Locale('en')]);
    final arbs = Directory('lib/l10n')
        .listSync()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.endsWith('.arb'));
    expect(arbs, ['app_en.arb']);
    final config = File(
      'android/app/src/main/res/xml/locales_config.xml',
    ).readAsStringSync();
    expect(RegExp(r'<locale ').allMatches(config).length, 1);
    expect(config, contains('android:name="en"'));
  });

  test('every text is used by the app and none is blank', () {
    final src = _libSource();
    final en = _english();
    for (final k in _keys(en)) {
      expect(src, contains('.$k'), reason: k);
      expect((en[k] as String).trim(), isNotEmpty, reason: k);
    }
  });

  test('placeholders are declared for every text that has one', () {
    final en = _english();
    for (final k in _keys(en)) {
      final slots = {
        for (final m in RegExp(r'\{(\w+)\}').allMatches(en[k] as String)) m[1]!,
      };
      final declared =
          ((en['@$k'] as Map?)?['placeholders'] as Map?)?.keys.toSet() ??
          <Object?>{};
      expect(declared, slots, reason: k);
    }
  });

  test('the generated getters return the ARB text', () async {
    final l = await AppLocalizations.delegate.load(const Locale('en'));
    final en = _english();
    expect(l.tabHome, en['tabHome']);
    expect(l.tabWifi, en['tabWifi']);
    expect(l.leaveTitle, 'Exit Keystone?');
    expect(l.fileSize('2 MB'), 'Size: 2 MB');
    expect(l.importDone(3), 'Imported 3 command(s)');
    expect(
      l.portOpened('8080', 'Plex', 'nas'),
      'Port 8080 now reaches Plex on nas.',
    );
  });
}
