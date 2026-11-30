// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _names = RegExp(
  r'cogwheel0|nightcodex7|luci[-_ ]mobile|github\.com/(cogwheel0|nightcodex7)|yala',
  caseSensitive: false,
);

const _migrationData = {
  'lib/screens/devices/device_controls.dart': ['yala_policy_schedule_'],
  'lib/screens/devices/device_writer.dart': ['Yala_Block_'],
  'lib/screens/devices/qos_script.dart': [
    '/usr/sbin/yala-qos',
    '/etc/init.d/yala-qos',
    '10-yala-qos.nft',
    'yala_qos',
    'YALA_QOS_FWD',
  ],
  'lib/modules/advanced_reboot/boot_facts.dart': ['/tmp/.yala_alt_os'],
};

const _binary = {'.png', '.ttf', '.jar', '.keystore', '.jks', '.webp'};

Iterable<File> _filesIn(String dir) {
  final out = Process.runSync('git', ['ls-files', '-z', dir]).stdout as String;
  return out
      .split('\x00')
      .where((p) => p.isNotEmpty && !_binary.any(p.endsWith))
      .map(File.new);
}

String _rel(File f) => f.path.replaceAll(r'\', '/');

String? _hit(String path, String text) {
  var rest = text;
  for (final allowed in _migrationData[path] ?? const <String>[]) {
    rest = rest.replaceAll(allowed, '');
  }
  return _names.firstMatch(rest)?[0];
}

void main() {
  test('no upstream name or URL in lib, android, assets or README', () {
    final found = <String>[];
    for (final f in [
      for (final d in ['lib', 'android', 'assets']) ..._filesIn(d),
      ..._filesIn('README.md'),
    ]) {
      final path = _rel(f);
      if (path.startsWith('lib/l10n/app_localizations')) continue;
      final hit = _hit(path, f.readAsStringSync());
      if (hit != null) found.add('$path: $hit');
    }
    expect(found, isEmpty);
  });

  test('no upstream name in any file header', () {
    final found = <String>[];
    final roots = ['lib', 'test', 'android', '.github', 'scripts'];
    final files = [
      for (final d in roots) ..._filesIn(d),
      ..._filesIn('pubspec.yaml'),
      ..._filesIn('analysis_options.yaml'),
    ];
    for (final f in files) {
      final head = const LineSplitter()
          .convert(f.readAsStringSync())
          .take(5)
          .join('\n');
      final hit = _names.firstMatch(head);
      if (hit != null) found.add('${_rel(f)}: ${hit[0]}');
    }
    expect(found, isEmpty);
  });

  test('migration data stays only where the migrations need it', () {
    for (final MapEntry(key: path, value: allowed) in _migrationData.entries) {
      final text = File(path).readAsStringSync();
      for (final s in allowed) {
        expect(text, contains(s), reason: '$path should still clean up $s');
      }
    }
  });
}
