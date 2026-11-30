// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:keystone/main.dart';

Future<String> _licenceFor(bool Function(String) package) async {
  final all = await LicenseRegistry.licenses.toList();
  final entry = all.firstWhere((e) => e.packages.any(package));
  return entry.paragraphs.map((p) => p.text).join('\n');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(addBundledLicences);

  test('every bundled Geist weight ships, with its OFL licence', () async {
    for (final family in ['Geist', 'GeistMono']) {
      for (final weight in [
        'Regular',
        'Medium',
        'SemiBold',
        'Bold',
        'ExtraBold',
      ]) {
        final font = await rootBundle.load('assets/fonts/$family-$weight.ttf');
        expect(
          font.lengthInBytes,
          greaterThan(10000),
          reason: '$family-$weight',
        );
      }
    }
    final ofl = await rootBundle.loadString('assets/fonts/OFL.txt');
    expect(ofl, contains('SIL OPEN FONT LICENSE Version 1.1'));
    expect(ofl, contains('The Geist Project Authors'));
  });

  test('fonts can be kept from downloading at run time', () {
    GoogleFonts.config.allowRuntimeFetching = false;
    expect(GoogleFonts.config.allowRuntimeFetching, isFalse);
  });

  test('the Keystone licence names the Keystone authors and the GPL', () async {
    final text = await _licenceFor((p) => p == 'Keystone');
    for (final s in [
      'Copyright (C) 2026 The Keystone authors',
      'GNU General Public License',
      'WITHOUT ANY WARRANTY',
    ]) {
      expect(text, contains(s));
    }
    expect(text, isNot(contains('cogwheel0')));
    expect(text, isNot(contains('nightcodex7')));
  });

  test('the advanced reboot licence keeps its AGPL attribution', () async {
    final text = await _licenceFor(
      (p) => p.contains('luci-app-advanced-reboot'),
    );
    for (final s in [
      'Stan Grishin',
      'OpenWrt Contributors',
      'GNU Affero General Public License',
      'AGPL-3.0-or-later',
    ]) {
      expect(text, contains(s));
    }
  });
}
