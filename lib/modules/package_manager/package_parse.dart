// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';

import 'package_models.dart';

const _fields = {
  'Package': 'name',
  'P': 'name',
  'Version': 'version',
  'V': 'version',
  'Description': 'description',
  'T': 'description',
  'Installed-Size': 'installed_size',
  'I': 'installed_size',
  'Size': 'size',
  'Depends': 'depends',
  'D': 'depends',
  'License': 'license',
  'L': 'license',
  'Status': 'status',
};

final _apkLine = RegExp(
  r'^(\S+?)-(\d\S*)\s+\S+\s+\{[^}]*\}\s+\(([^)]*)\)(.*)$',
);

bool _isInstalled(String status) =>
    status.split(RegExp(r'\s+')).contains('installed');

List<Pkg> parseBlocks(String text, {required bool installed}) {
  final out = <Pkg>[];
  for (final block in text.replaceAll('\r', '').split(RegExp(r'\n\s*\n'))) {
    final f = <String, String>{};
    String? last;
    for (final line in block.split('\n')) {
      if (last == 'description' &&
          (line.startsWith(' ') || line.startsWith('\t'))) {
        f['description'] = '${f['description']} ${line.trim()}';
        continue;
      }
      final colon = line.indexOf(':');
      last = colon > 0 ? _fields[line.substring(0, colon)] : null;
      if (last != null) f[last] = line.substring(colon + 1).trim();
    }
    final name = f['name'];
    if (name == null || name.isEmpty) continue;
    final status = f['status'];
    if (installed && status != null && !_isInstalled(status)) continue;
    out.add(
      Pkg(
        name: name,
        version: f['version'] ?? '',
        description: f['description'] ?? '',
        size: f['size'],
        installedSize: f['installed_size'],
        depends: f['depends'],
        license: f['license'],
        installed: installed,
      ),
    );
  }
  return out;
}

String? _text(Object? v) {
  if (v is List) return v.map((e) => '$e').join(', ');
  final s = readString(v) ?? (v is num ? '$v' : null);
  return s == null || s.isEmpty ? null : s;
}

List<Pkg> parseJsonList(String text, {required bool installed}) {
  Object? list;
  try {
    list = jsonDecode(text);
  } on FormatException {
    return const [];
  }
  if (list is! List) return const [];
  return [
    for (final item in list)
      if (readMap(item) case final m?)
        if (_text(m['name'] ?? m['package']) case final name?)
          Pkg(
            name: name,
            version: _text(m['version']) ?? '',
            description: _text(m['description']) ?? '',
            size: _text(m['size']),
            installedSize: _text(m['installed_size'] ?? m['installed-size']),
            depends: _text(m['depends']),
            license: _text(m['license']),
            installed: switch (_text(m['status'])) {
              final st? => _isInstalled(st),
              null => installed,
            },
          ),
  ];
}

List<Pkg> parseListLines(String text) {
  final out = <Pkg>[];
  for (final raw in text.replaceAll('\r', '').split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('WARNING')) {
      continue;
    }
    if (line.contains(' - ')) {
      final parts = line.split(' - ');
      out.add(
        Pkg(
          name: parts[0].trim(),
          version: parts.length > 1 ? parts[1].trim() : '',
          description: parts.length > 2 ? parts.sublist(2).join(' - ') : '',
        ),
      );
    } else if (_apkLine.firstMatch(line) case final m?) {
      out.add(
        Pkg(
          name: m.group(1)!,
          version: m.group(2)!,
          license: m.group(3)!.isEmpty ? null : m.group(3),
          installed: m.group(4)!.contains('[installed]'),
        ),
      );
    } else {
      final parts = line.split(RegExp(r'\s+'));
      out.add(
        Pkg(
          name: parts[0],
          version: parts.length > 1 ? parts[1] : '',
          description: parts.length > 2 ? parts.sublist(2).join(' ') : '',
        ),
      );
    }
  }
  return out;
}

List<Pkg> parseAny(String text, {required bool installed}) {
  final t = text.trim();
  if (t.startsWith('[')) return parseJsonList(t, installed: installed);
  if (RegExp(r'^(Package|P):', multiLine: true).hasMatch(t)) {
    return parseBlocks(t, installed: installed);
  }
  final lines = parseListLines(t);
  return installed ? [for (final p in lines) p.copy(installed: true)] : lines;
}

PackageLists buildLists({
  required List<PackageEntry> base,
  List<Pkg>? installed,
  List<Pkg> available = const [],
  int? free,
}) {
  final repo = {for (final p in available) p.name: p};
  final mine = installed != null && installed.isNotEmpty
      ? installed
      : [
          for (final e in base)
            if (e.name case final name? when name.isNotEmpty)
              Pkg(name: name, version: e.version ?? '', installed: true),
        ];
  final names = {for (final p in mine) p.name};
  return PackageLists(
    installed: [
      for (final p in mine) _merge(p.copy(installed: true), repo[p.name]),
    ],
    available: [
      for (final p in available)
        p.installed || names.contains(p.name) ? p.copy(installed: true) : p,
    ],
    free: free,
  );
}

Pkg _merge(Pkg mine, Pkg? repo) {
  if (repo == null) return mine;
  final newer =
      repo.version.isNotEmpty &&
          mine.version.isNotEmpty &&
          repo.version != mine.version
      ? repo.version
      : null;
  return mine.copy(
    description: mine.description.isEmpty ? repo.description : null,
    size: mine.size ?? repo.size,
    depends: mine.depends ?? repo.depends,
    license: mine.license ?? repo.license,
    newVersion: newer,
  );
}
