// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/read.dart';

class Pkg {
  const Pkg({
    required this.name,
    this.version = '',
    this.description = '',
    this.size,
    this.installedSize,
    this.depends,
    this.license,
    this.newVersion,
    this.installed = false,
  });

  factory Pkg.fromJson(Map<String, Object?> j) => Pkg(
    name: readString(j['name']) ?? '',
    version: readString(j['version']) ?? '',
    description: readString(j['description']) ?? '',
    size: readString(j['size']),
    installedSize: readString(j['installed_size']),
    depends: readString(j['depends']),
    license: readString(j['license']),
    newVersion: readString(j['new_version']),
    installed: j['installed'] == true,
  );

  final String name;
  final String version;
  final String description;
  final String? size;
  final String? installedSize;
  final String? depends;
  final String? license;
  final String? newVersion;
  final bool installed;

  bool get hasUpdate => newVersion != null;

  Pkg copy({
    String? description,
    String? size,
    String? depends,
    String? license,
    String? newVersion,
    bool? installed,
  }) => Pkg(
    name: name,
    version: version,
    description: description ?? this.description,
    size: size ?? this.size,
    installedSize: installedSize,
    depends: depends ?? this.depends,
    license: license ?? this.license,
    newVersion: newVersion ?? this.newVersion,
    installed: installed ?? this.installed,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'version': version,
    if (description.isNotEmpty) 'description': description,
    'size': ?size,
    'installed_size': ?installedSize,
    'depends': ?depends,
    'license': ?license,
    'new_version': ?newVersion,
    if (installed) 'installed': true,
  };
}

class PackageLists {
  const PackageLists({
    this.installed = const [],
    this.available = const [],
    this.free,
  });

  final List<Pkg> installed;
  final List<Pkg> available;
  final int? free;

  List<Pkg> get updates => [
    for (final p in installed)
      if (p.hasUpdate) p,
  ];
}
