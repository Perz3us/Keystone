// SPDX-License-Identifier: GPL-3.0-or-later

enum FirmwareFamily {
  openWrt,
  immortalWrt,
  glInet,
  iStoreOS,
  xWrt,
  ddWrt,
  tomato,
  pandoraBox,
  lede,
  custom,
}

class FirmwareIdentity {
  const FirmwareIdentity({
    required this.family,
    required this.familyName,
    required this.version,
    required this.channel,
    required this.description,
    this.openWrtBase,
  });

  final FirmwareFamily family;
  final String familyName;
  final String version;
  final String channel;
  final String description;
  final String? openWrtBase;

  String get label {
    if (version.isEmpty || version == 'N/A') return familyName;
    return version.toLowerCase().startsWith(familyName.toLowerCase())
        ? version
        : '$familyName $version';
  }
}

String _lowerText(Object input) {
  if (input is! Map) return input.toString().toLowerCase().trim();
  final out = StringBuffer();
  input.forEach((key, value) {
    if (value == null) return;
    out.write(' ${'$key'.toLowerCase()}=${'$value'.toLowerCase()}');
  });
  return out.toString();
}

final _dottedVersion = RegExp(r'\b\d+\.\d+');
final _buildRevision = RegExp(r'\b[rR]\d{4,6}-');
final _rcWord = RegExp(
  r'(^|[^a-z0-9])rc(\d|[-_.]|$)|release.?candidate',
  caseSensitive: false,
);

String releaseChannelOf(Object? release) {
  if (release == null) return 'stable';
  final text = _lowerText(release);
  if (text.isEmpty) return 'stable';
  final looksLikeBuild =
      const [
        'snapshot',
        'git-',
        'dev',
        'master',
        'nightly',
      ].any(text.contains) ||
      (_buildRevision.hasMatch(text) && !_dottedVersion.hasMatch(text));
  if (looksLikeBuild) return 'snapshot';
  final rcMarked =
      const ['-rc', '_rc', '.rc'].any(text.contains) || _rcWord.hasMatch(text);
  if (rcMarked && !const ['source', 'search', 'arch'].any(text.contains)) {
    return 'rc';
  }
  return const [
    'beta',
    'alpha',
    'testing',
  ].firstWhere(text.contains, orElse: () => 'stable');
}

const _knownFamilies = <(FirmwareFamily, String, List<String>)>[
  (FirmwareFamily.immortalWrt, 'ImmortalWrt', ['immortalwrt']),
  (FirmwareFamily.glInet, 'GL.iNet', ['gl.inet', 'gl-inet', 'glinet']),
  (FirmwareFamily.iStoreOS, 'iStoreOS', ['istoreos']),
  (FirmwareFamily.xWrt, 'X-WRT', ['x-wrt', 'xwrt']),
  (FirmwareFamily.ddWrt, 'DD-WRT', ['dd-wrt', 'ddwrt']),
  (FirmwareFamily.tomato, 'Tomato', ['tomato']),
  (FirmwareFamily.pandoraBox, 'PandoraBox', ['pandorabox']),
  (FirmwareFamily.lede, 'LEDE', ['lede']),
];

(FirmwareFamily, String) _familyOf(String text, String named, String board) {
  for (final (family, name, words) in _knownFamilies) {
    final glBoard = family == FirmwareFamily.glInet && board.startsWith('gl-');
    if (!glBoard && !words.any(text.contains)) continue;
    final fresh =
        family == FirmwareFamily.tomato && text.contains('freshtomato');
    return (family, fresh ? 'FreshTomato' : name);
  }
  if (named.isNotEmpty && named != 'OpenWrt') {
    return (FirmwareFamily.custom, named);
  }
  return (FirmwareFamily.openWrt, 'OpenWrt');
}

final _openWrtBaseRe = RegExp(
  r'openwrt\s+([0-9]+[.][0-9]+([.][0-9]+)?)',
  caseSensitive: false,
);
final _anyVersion = RegExp(r'\b\d+\.\d+(?:\.\d+)?(?:-[\w.-]+)?');

FirmwareIdentity identifyFirmware(Object? release, {String? model}) {
  final fields = release is Map
      ? {for (final e in release.entries) '${e.key}': e.value}
      : const <String, Object?>{};
  final plain = release is Map || release == null ? '' : '$release';
  String field(String key) => '${fields[key] ?? ''}'.trim();

  final named = field('distribution');
  final reported = field('version');
  final description = '${fields['description'] ?? plain}'.trim();
  final board = (model ?? '').trim();
  final (family, name) = _familyOf(
    '$named $reported $description $board'.toLowerCase(),
    named,
    board.toLowerCase(),
  );

  var version = reported.isEmpty ? 'N/A' : reported;
  if (version == 'N/A' && plain.isNotEmpty) {
    version = _anyVersion.firstMatch(plain)?.group(0) ?? plain;
  }
  final base = _openWrtBaseRe.firstMatch(description);
  return FirmwareIdentity(
    family: family,
    familyName: name,
    version: version,
    channel: releaseChannelOf(fields.isNotEmpty ? fields : description),
    description: description.isEmpty ? '$name $version' : description,
    openWrtBase: base != null && family != FirmwareFamily.openWrt
        ? 'OpenWrt ${base.group(1)}'
        : null,
  );
}
