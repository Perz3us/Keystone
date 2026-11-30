// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/modules/package_manager/package_models.dart';
import 'package:keystone/modules/package_manager/package_parse.dart';

void main() {
  test('opkg status blocks keep only installed packages', () {
    const text = '''
Package: htop
Version: 3.3.0-1
Depends: libc, libncurses6
Status: install ok installed
Installed-Size: 81920
Description: Interactive process viewer
 with colours

Package: gone
Version: 1
Status: deinstall ok not-installed
''';
    final list = parseAny(text, installed: true);
    expect(list.single.name, 'htop');
    expect(list.single.description, 'Interactive process viewer with colours');
    expect(list.single.installedSize, '81920');
    expect(list.single.depends, 'libc, libncurses6');
  });

  test('apk short-letter blocks read the same', () {
    const text = 'P:curl\nV:8.10.1-r1\nT:URL tool\nL:MIT\n\nP:jq\nV:1.7\n';
    final list = parseAny(text, installed: false);
    expect(list.map((p) => (p.name, p.version, p.license)), [
      ('curl', '8.10.1-r1', 'MIT'),
      ('jq', '1.7', null),
    ]);
  });

  test('helper JSON lists read names, versions and status', () {
    final text = jsonEncode([
      {'name': 'adb', 'version': '5', 'status': 'installed', 'size': 12},
      {
        'package': 'jq',
        'version': '1.7',
        'depends': ['libc'],
      },
      'junk',
      {'version': 'no name'},
    ]);
    final list = parseAny(text, installed: false);
    expect(list.map((p) => (p.name, p.installed, p.size, p.depends)), [
      ('adb', true, '12', null),
      ('jq', false, null, 'libc'),
    ]);
    expect(parseJsonList('[oops', installed: false), isEmpty);
  });

  test('opkg list lines split on dashes, keeping dashes in descriptions', () {
    final list = parseListLines(
      'WARNING: stale\nhtop - 3.3.0-1 - Viewer - fast\n\nbare 1.0 Some words\n',
    );
    expect(list.map((p) => (p.name, p.version, p.description)), [
      ('htop', '3.3.0-1', 'Viewer - fast'),
      ('bare', '1.0', 'Some words'),
    ]);
  });

  test('installed packages learn their newer version from the repo', () {
    final lists = buildLists(
      base: const [PackageEntry(name: 'htop', version: '3.2', raw: {})],
      available: const [
        Pkg(name: 'htop', version: '3.3', description: 'Viewer'),
        Pkg(name: 'jq', version: '1.7'),
      ],
      free: 1024,
    );
    final htop = lists.installed.single;
    expect(htop.newVersion, '3.3');
    expect(htop.description, 'Viewer');
    expect(lists.updates.single.name, 'htop');
    expect(lists.available.map((p) => (p.name, p.installed)), [
      ('htop', true),
      ('jq', false),
    ]);
    expect(lists.free, 1024);
  });

  test('the full list wins over the module list when it came back', () {
    final lists = buildLists(
      base: const [PackageEntry(name: 'old', version: '1', raw: {})],
      installed: const [Pkg(name: 'new', version: '2')],
    );
    expect(lists.installed.map((p) => p.name), ['new']);
  });

  test('a cached package round-trips through JSON', () {
    const p = Pkg(
      name: 'htop',
      version: '3',
      description: 'd',
      size: '1',
      newVersion: '4',
      installed: true,
    );
    final back = Pkg.fromJson(jsonDecode(jsonEncode(p.toJson())));
    expect(back.toJson(), p.toJson());
  });
}
