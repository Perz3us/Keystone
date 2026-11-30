// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/services.dart';

class Fingerprints {
  Fingerprints._();

  static final instance = Fingerprints._();

  final Map<String, String> _byPrefix = {};
  final List<(RegExp, String)> _byName = [];
  Future<void>? _loading;
  bool ready = false;

  Future<void> load({AssetBundle? bundle}) =>
      _loading ??= _read(bundle ?? rootBundle);

  Future<void> _read(AssetBundle bundle) async {
    for (final file in const ['advanced', 'default']) {
      try {
        final text = await bundle.loadString('assets/fingerprints/$file.json');
        if (text.isEmpty) continue;
        use(text);
        break;
      } catch (_) {}
    }
    ready = true;
  }

  void use(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map) return;
      for (final rule in [...?(json['oui_rules'] as List?)]) {
        if (rule is! Map) continue;
        final prefix = _bare('${rule['prefix'] ?? ''}');
        if (prefix.isNotEmpty) {
          _byPrefix.putIfAbsent(prefix, () => '${rule['icon_hint'] ?? ''}');
        }
      }
      for (final rule in [...?(json['hostname_rules'] as List?)]) {
        if (rule is! Map) continue;
        final pattern = '${rule['pattern'] ?? ''}';
        if (pattern.isEmpty) continue;
        try {
          _byName.add((
            RegExp(pattern, caseSensitive: false),
            '${rule['icon_hint'] ?? ''}',
          ));
        } catch (_) {}
      }
    } catch (_) {}
  }

  static String _bare(String mac) =>
      mac.replaceAll(RegExp('[:-]'), '').toUpperCase();

  String? iconHint(String mac, String? hostname) {
    final bare = _bare(mac);
    if (bare.length >= 6) {
      final hit = _byPrefix[bare.substring(0, 6)];
      if (hit != null) return hit;
    }
    final name = hostname?.trim() ?? '';
    if (name.isEmpty) return null;
    for (final (pattern, hint) in _byName) {
      if (pattern.hasMatch(name)) return hint;
    }
    return null;
  }
}
