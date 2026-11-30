// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/utils/fingerprints.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundled list loads and a MAC prefix gives its icon', () async {
    final prints = Fingerprints.instance;
    await prints.load();
    expect(prints.ready, isTrue);
    expect(prints.iconHint('B8:27:EB:11:22:33', null), 'developer_board');
    expect(prints.iconHint('b8-27-eb-11-22-33', null), 'developer_board');
  });

  test('a hostname rule answers when the MAC is unknown', () async {
    final prints = Fingerprints.instance;
    await prints.load();
    expect(prints.iconHint('02:00:00:00:00:01', 'espressif-32890a'), 'memory');
    expect(prints.iconHint('02:00:00:00:00:01', '  '), isNull);
  });

  test('both shipped lists carry the keys the app reads, and agree', () {
    Map<String, String> rules(String file, String list, String key) {
      final json = jsonDecode(
        File('assets/fingerprints/$file.json').readAsStringSync(),
      );
      return {
        for (final r in json[list] as List)
          r[key] as String: r['icon_hint'] as String,
      };
    }

    for (final (list, key) in [
      ('oui_rules', 'prefix'),
      ('hostname_rules', 'pattern'),
    ]) {
      final main = rules('advanced', list, key);
      final fallback = rules('default', list, key);
      expect(main, isNotEmpty);
      expect(main.values.every((h) => h.isNotEmpty), isTrue);
      fallback.forEach((k, hint) => expect(main[k], hint, reason: k));
    }
  });
}
