// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

class MtdPart {
  const MtdPart(this.device, this.size, this.erase, this.name);

  final String device;
  final int size;
  final int erase;
  final String name;
}

class BootFacts {
  const BootFacts({
    this.board = '',
    this.model = '',
    this.release = '',
    this.target = '',
    this.parts = const <MtdPart>[],
    this.env = const <String, String>{},
    this.printenv = false,
    this.setenv,
    this.active,
    this.other,
    this.otherOs,
    this.failed = false,
  });

  factory BootFacts.demo(Json status) => BootFacts(
    board: _text(status['board']) ?? '',
    model: _text(status['model']) ?? '',
    active: _text(status['active']),
    other: _text(status['other']),
    otherOs: _text(status['other_os']),
  );

  final String board;
  final String model;
  final String release;
  final String target;
  final List<MtdPart> parts;
  final Map<String, String> env;
  final bool printenv;
  final String? setenv;
  final String? active;
  final String? other;
  final String? otherOs;
  final bool failed;

  BootFacts withOtherOs(String? os) => BootFacts(
    board: board,
    model: model,
    release: release,
    target: target,
    parts: parts,
    env: env,
    printenv: printenv,
    setenv: setenv,
    active: active,
    other: other,
    otherOs: os,
    failed: failed,
  );
}

const bootVariables = <String>[
  'boot_part',
  'boot_part_ready',
  'DualImageFlag',
  'active',
  'boot_bank',
];

final _mtdLine = RegExp(
  r'^(mtd\d+):\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)\s+"([^"]+)"',
);

List<MtdPart> parseMtd(String text) {
  final parts = <MtdPart>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (!line.startsWith('mtd')) continue;
    final m = _mtdLine.firstMatch(line);
    if (m == null) continue;
    parts.add(
      MtdPart(
        m.group(1)!,
        int.parse(m.group(2)!, radix: 16),
        int.parse(m.group(3)!, radix: 16),
        m.group(4)!,
      ),
    );
  }
  return parts;
}

Map<String, String> parseEnv(String text) {
  final env = <String, String>{};
  for (final line in text.split('\n')) {
    final at = line.indexOf('=');
    if (at <= 0) continue;
    final key = line.substring(0, at).trim();
    final value = line.substring(at + 1).trim();
    if (bootVariables.contains(key) && value.isNotEmpty) env[key] = value;
  }
  return env;
}

(String?, String?) slotsFromEnv(Map<String, String> env) {
  const chain = <(String, String, String)>[
    ('boot_part', '1', '2'),
    ('DualImageFlag', '0', '1'),
    ('active', '0', '1'),
    ('boot_bank', '0', '1'),
  ];
  for (final (key, a, b) in chain) {
    if (!env.containsKey(key)) continue;
    final value = env[key];
    if (value == a) return (a, b);
    if (value == b) return (b, a);
    return (null, null);
  }
  return (null, null);
}

String _unquote(String value) {
  var v = value.trim();
  if (v.length >= 2 &&
      ((v.startsWith('"') && v.endsWith('"')) ||
          (v.startsWith("'") && v.endsWith("'")))) {
    v = v.substring(1, v.length - 1);
  }
  return v.trim();
}

String? osName(String text) {
  final lines = text.split('\n').map((l) => l.trim()).toList();
  String? value(String key) {
    for (final line in lines) {
      if (!line.startsWith(key)) continue;
      final v = _unquote(line.substring(key.length));
      if (v.isNotEmpty) return v;
    }
    return null;
  }

  final pretty = value('PRETTY_NAME=') ?? value('DISTRIB_DESCRIPTION=');
  if (pretty != null) return pretty;
  final name = value('NAME=');
  if (name != null) {
    final version = value('VERSION=');
    return version == null ? name : '$name $version';
  }
  for (final line in lines) {
    if (RegExp(r'^\d+\.\d+\.\d+').hasMatch(line)) {
      return 'Stock Firmware v${_unquote(line)}';
    }
  }
  final openwrt = RegExp(r'OpenWrt\s+[0-9.\-A-Za-z]+', caseSensitive: false);
  for (final line in lines) {
    if (line.isEmpty || line.startsWith('#')) continue;
    final m = openwrt.firstMatch(line);
    if (m != null) return m.group(0);
    if (line.toLowerCase().contains('stock')) return line;
    if (!line.contains('=') && !line.contains(':') && line.length < 50) {
      return line;
    }
  }
  return null;
}

MtdPart? inactiveRootfs(List<MtdPart> parts, String? active) {
  MtdPart? named(List<String> names) {
    for (final name in names) {
      for (final part in parts) {
        if (part.name.toLowerCase() == name) return part;
      }
    }
    return null;
  }

  List<MtdPart> roots() => <MtdPart>[
    for (final part in parts)
      if (part.name.toLowerCase().contains('rootfs') ||
          part.name.toLowerCase().contains('firmware'))
        part,
  ];

  switch (active) {
    case '1':
      final hit = named(const [
        'alt_rootfs',
        'rootfs2',
        'rootfs_1',
        'rootfs_b',
        'image1',
        'firmware2',
      ]);
      if (hit != null) return hit;
      final all = roots();
      return all.length >= 2 ? all[1] : null;
    case '2':
      final hit = named(const [
        'rootfs',
        'rootfs1',
        'rootfs_0',
        'rootfs_a',
        'image0',
        'firmware',
        'firmware1',
        'pri_rootfs',
      ]);
      if (hit != null) return hit;
      final all = roots();
      return all.length >= 2 ? all[0] : null;
    case '0':
      return named(const [
        'rootfs_1',
        'rootfs1',
        'rootfs2',
        'image1',
        'alt_rootfs',
      ]);
  }
  return null;
}

const _oldMountDir = '/tmp/.yala_alt_os';

String mountScript(MtdPart part) {
  const dir = '/tmp/.keystone_alt_os';
  final n = part.device.substring(3);
  final numeric = RegExp(r'^\d+$').hasMatch(n);
  final block = numeric ? '/dev/mtdblock$n' : '/dev/${part.device}';
  final ubi = numeric
      ? '(ubiattach -m $n -d 1 2>/dev/null && '
            '(ls /dev/ubiblock1_0 >/dev/null 2>&1 || ubiblock -c /dev/ubi1_0 2>/dev/null) && '
            '(mount -t squashfs -o ro /dev/ubiblock1_0 $dir 2>/dev/null || '
            'mount -t ubifs -o ro /dev/ubi1_0 $dir 2>/dev/null || '
            'mount -t ubifs -o ro ubi1:rootfs $dir 2>/dev/null))'
      : 'false';
  return 'umount $_oldMountDir 2>/dev/null ; rmdir $_oldMountDir 2>/dev/null ; '
      'mkdir -p $dir ; '
      '(mount -o ro $block $dir 2>/dev/null || $ubi) && '
      '(cat $dir/etc/os-release $dir/usr/lib/os-release $dir/etc/openwrt_release '
      '$dir/etc/version $dir/etc/build_version 2>/dev/null) ; '
      'umount $dir 2>/dev/null ; ubiblock -r /dev/ubi1_0 2>/dev/null ; '
      'ubidetach -d 1 2>/dev/null ; rmdir $dir 2>/dev/null';
}

class BootReader {
  BootReader(this.ubus);

  final Ubus ubus;

  Future<Json?> _call(String object, String method, Json params) async {
    try {
      return await ubus.call(object, method, params);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _read(String path) async {
    final data = (await _call('file', 'read', {'path': path}))?['data'];
    return data is String ? data : null;
  }

  Future<Json?> _exec(String command, List<String> params) =>
      _call('file', 'exec', {'command': command, 'params': params});

  Future<String?> _stdout(String command, List<String> params) async {
    final out = (await _exec(command, params))?['stdout'];
    return out is String ? out : null;
  }

  Future<bool> _exists(String path) async =>
      await _call('file', 'stat', {'path': path}) != null;

  Future<String?> _first(List<String> paths) async {
    for (final path in paths) {
      if (await _exists(path)) return path;
    }
    return null;
  }

  Future<BootFacts> read() async {
    Json? board;
    Object? boardError;
    try {
      board = await ubus.call('system', 'board', const <String, Object?>{});
    } catch (e) {
      boardError = e;
    }
    final release = readMap(board?['release']);
    var name = _text(board?['board_name']) ?? _text(board?['boardname']) ?? '';
    var model = _text(board?['model']) ?? '';
    if (name.isEmpty || name.toLowerCase().contains('generic')) {
      final file = (await _read('/tmp/sysinfo/board_name'))?.trim() ?? '';
      if (file.isNotEmpty) name = file;
    }
    if (model.isEmpty) {
      model = (await _read('/tmp/sysinfo/model'))?.trim() ?? '';
    }
    if (name.isEmpty && boardError != null) throw boardError;

    var mtd = await _read('/proc/mtd');
    if (mtd == null || mtd.trim().isEmpty) {
      mtd = await _stdout('/bin/cat', const ['/proc/mtd']);
    }

    var env = <String, String>{};
    var printenv = false;
    final printPath = await _first(const [
      '/usr/sbin/fw_printenv',
      '/sbin/fw_printenv',
    ]);
    if (printPath != null) {
      final whole = await _exec(printPath, const []);
      if (whole != null) {
        printenv = true;
        final out = whole['stdout'];
        env = parseEnv(out is String ? out : '');
      } else {
        for (final key in bootVariables) {
          final reply = await _exec(printPath, ['-n', key]);
          if (reply == null) continue;
          printenv = true;
          final out = reply['stdout'];
          final value = out is String ? out.trim() : '';
          if (value.isNotEmpty && !value.contains('not found')) {
            env[key] = value;
          }
        }
      }
    }

    var setenv = await _first(const ['/usr/sbin/fw_setenv', '/sbin/fw_setenv']);
    if (setenv == null) {
      final found = await _stdout('/bin/sh', const [
        '-c',
        'command -v fw_setenv',
      ]);
      if (found != null && found.contains('fw_setenv')) setenv = found.trim();
    }

    var (active, other) = slotsFromEnv(env);
    String? otherOs;
    final info = await _call('luci.advanced-reboot', 'obtain_device_info', {});
    if (info != null) {
      final infoActive = _text(readMap(info['device'])?['partition_active']);
      active ??= infoActive;
      final partitions = info['partitions'];
      if (partitions is List) {
        for (final entry in partitions) {
          final p = readMap(entry);
          final number = _text(p?['number']);
          if (p == null || number == null || number == (infoActive ?? active)) {
            continue;
          }
          other ??= number;
          final label = _text(p['label']);
          final os = _text(p['os']);
          otherOs ??=
              (label == null ? null : osName(label)) ??
              (os == null ? null : osName(os)) ??
              label;
        }
      }
    }

    return BootFacts(
      board: name,
      model: model,
      release:
          _text(release?['description']) ?? _text(release?['version']) ?? '',
      target: _text(release?['target']) ?? '',
      parts: parseMtd(mtd ?? ''),
      env: env,
      printenv: printenv,
      setenv: setenv,
      active: active,
      other: other,
      otherOs: otherOs,
    );
  }

  Future<String?> otherOsFromPartition(BootFacts facts) async {
    const files = [
      '/alt/alt_rom/etc/os-release',
      '/alt/etc/os-release',
      '/rom_alt/etc/os-release',
      '/alt/alt_rom/etc/openwrt_release',
      '/alt/etc/openwrt_release',
    ];
    for (final path in files) {
      final text = await _read(path);
      final os = text == null ? null : osName(text);
      if (os != null) return os;
    }
    final part = inactiveRootfs(facts.parts, facts.active);
    if (part == null) return null;
    final out = await _stdout('/bin/sh', ['-c', mountScript(part)]);
    return out == null ? null : osName(out);
  }
}

String? _text(Object? value) {
  final text = readString(value)?.trim();
  return text == null || text.isEmpty ? null : text;
}
