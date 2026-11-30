// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/modules/system_backup_upgrade/readiness.dart';

enum Family { openwrt, immortalwrt, glinet, gargoyle, lede, unknown }

class Partition {
  const Partition(this.device, this.name, this.size);

  final String device;
  final String name;
  final int? size;

  String get path => '/dev/$device';

  String get label =>
      size == null ? '$name ($device)' : '$name ($device, ${shortSize(size!)})';
}

class BackupFacts {
  const BackupFacts({
    required this.readAt,
    this.model,
    this.board,
    this.boardVerified = false,
    this.release = const {},
    this.family = Family.unknown,
    this.familyLabel,
    this.tmpFree,
    this.tmpTotal,
    this.partitions = const [],
    this.sysupgrade,
    this.partial,
  });

  final DateTime readAt;
  final String? model;
  final String? board;
  final bool boardVerified;
  final Map<String, String> release;
  final Family family;
  final String? familyLabel;
  final int? tmpFree;
  final int? tmpTotal;
  final List<Partition> partitions;
  final bool? sysupgrade;
  final String? partial;

  String? get distribution => release['DISTRIB_ID'];
  String? get version => release['DISTRIB_RELEASE'];
  String? get target => release['DISTRIB_TARGET'];
  String? get description => release['DISTRIB_DESCRIPTION'];

  String get firmware {
    final d = description;
    if (d != null && d.isNotEmpty) return d;
    final v = version;
    if (v == null || v.isEmpty) return 'OpenWrt Linux';
    final dist = distribution;
    return dist == null || dist.isEmpty ? 'OpenWrt $v' : '$dist $v';
  }

  String get flavor => familyLabel ?? 'OpenWrt';
}

String? _text(Object? v) {
  final s = readString(v)?.trim();
  return s == null || s.isEmpty ? null : s;
}

Map<String, String> parseRelease(String text) {
  final out = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    var value = line.substring(eq + 1).trim();
    if (value.length >= 2 &&
        (value[0] == '"' || value[0] == "'") &&
        value[value.length - 1] == value[0]) {
      value = value.substring(1, value.length - 1);
    }
    out[line.substring(0, eq).trim()] = value;
  }
  return out;
}

Map<String, String> boardRelease(Json? board) {
  final r = readMap(board?['release']);
  return {
    'DISTRIB_ID': ?_text(r?['distribution']),
    'DISTRIB_RELEASE': ?_text(r?['version']),
    'DISTRIB_REVISION': ?_text(r?['revision']),
    'DISTRIB_TARGET': ?_text(r?['target']),
    'DISTRIB_DESCRIPTION': ?_text(r?['description']),
  };
}

List<Partition> parseMtd(String text) {
  final out = <Partition>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (!line.startsWith('mtd')) continue;
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    final device = line.substring(0, colon);
    final rest = line.substring(colon + 1).trim();
    final quoted = RegExp(r'"([^"]*)"').firstMatch(rest);
    final hex = RegExp(r'^([0-9a-fA-F]+)').firstMatch(rest);
    out.add(
      Partition(
        device,
        quoted?.group(1) ?? device,
        hex == null ? null : int.tryParse(hex.group(1)!, radix: 16),
      ),
    );
  }
  return out;
}

(int?, int?) parseDf(String text) {
  final lines = const LineSplitter()
      .convert(text)
      .where((l) => l.trim().isNotEmpty)
      .toList();
  if (lines.isEmpty) return (null, null);
  final cols = lines.last.trim().split(RegExp(r'\s+'));
  if (cols.length < 4) return (null, null);
  return (int.tryParse(cols[1]), int.tryParse(cols[3]));
}

(Family, String?) familyFromRelease(Map<String, String> release) {
  final dist = (release['DISTRIB_ID'] ?? '').toLowerCase();
  final desc = (release['DISTRIB_DESCRIPTION'] ?? '').toLowerCase();
  bool has(String s) => dist.contains(s) || desc.contains(s);
  if (has('immortal')) return (Family.immortalwrt, 'ImmortalWrt');
  if (dist.contains('gl') || desc.contains('gl.inet')) {
    final v = release['DISTRIB_RELEASE'] ?? release['DISTRIB_ID'] ?? '';
    return (Family.glinet, 'GL.iNet Firmware ($v)');
  }
  if (has('gargoyle')) return (Family.gargoyle, 'Gargoyle Router OS');
  if (has('lede')) return (Family.lede, 'LEDE Reboot');
  if (has('openwrt')) return (Family.openwrt, 'OpenWrt');
  return (Family.unknown, null);
}

BackupFacts factsFrom({
  required DateTime readAt,
  Json? board,
  Json? info,
  String? mtd,
}) {
  final release = boardRelease(board);
  final (family, label) = familyFromRelease(release);
  final tmp = readMap(info?['tmp']);
  final kib = readInt(tmp?['avail']) ?? readInt(tmp?['free']);
  final total = readInt(tmp?['total']);
  final boardName = _text(board?['board_name']);
  return BackupFacts(
    readAt: readAt,
    model: _text(board?['model']),
    board: boardName,
    boardVerified: boardName != null,
    release: release,
    family: family,
    familyLabel: label,
    tmpFree: kib == null ? null : kib * 1024,
    tmpTotal: total == null ? null : total * 1024,
    partitions: mtd == null ? const [] : parseMtd(mtd),
  );
}

BackupFacts demoFacts(Map<String, Object?> status, DateTime now) => factsFrom(
  readAt: now,
  board: readMap(status['board']),
  info: readMap(status['info']),
  mtd: readString(status['mtd']),
);

class FactsReader {
  FactsReader(this.ubus, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Ubus ubus;
  final DateTime Function() _clock;
  String? _partial;

  Future<Json?> _call(String object, String method, Json params) async {
    try {
      return await ubus.call(object, method, params);
    } on CoreError catch (e) {
      _partial ??= e.message;
      return null;
    } catch (e) {
      _partial ??= '$e';
      return null;
    }
  }

  Future<String?> _read(String path) async {
    try {
      return _text((await ubus.call('file', 'read', {'path': path}))['data']);
    } catch (_) {
      return null;
    }
  }

  Future<Json?> _exec(String command, List<String> params) async {
    try {
      return await ubus.call('file', 'exec', {
        'command': command,
        'params': params,
      });
    } catch (_) {
      return null;
    }
  }

  Future<String?> _out(String command, List<String> params) async {
    final reply = await _exec(command, params);
    if (reply == null || readInt(reply['code']) != 0) return null;
    return _text(reply['stdout']);
  }

  Future<bool> _exists(String path) async {
    try {
      await ubus.call('file', 'stat', {'path': path});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<BackupFacts> read() async {
    final at = _clock();
    final replies = await Future.wait<Object?>([
      _call('system', 'board', const {}),
      _call('system', 'info', const {}),
      _read('/proc/mtd'),
      _exists('/sbin/sysupgrade'),
    ]);
    final board = replies[0] as Json?;
    final info = replies[1] as Json?;
    final base = factsFrom(
      readAt: at,
      board: board,
      info: info,
      mtd: (replies[2] as String?) ?? await _out('/bin/cat', ['/proc/mtd']),
    );

    final boardJson = base.model == null || base.board == null
        ? await _boardJson()
        : null;
    final model =
        base.model ??
        await _read('/tmp/sysinfo/model') ??
        _text(readMap(boardJson?['model'])?['name']);
    final boardName =
        base.board ??
        await _read('/tmp/sysinfo/board_name') ??
        _text(readMap(boardJson?['model'])?['id']);

    var release = base.release;
    if (release.isEmpty) {
      final file = await _read('/etc/openwrt_release');
      if (file != null) release = {...release, ...parseRelease(file)};
    }

    var (family, label) = familyFromRelease(release);
    if (family == Family.unknown) (family, label) = await _familyFromFiles();

    var tmpFree = base.tmpFree;
    var tmpTotal = base.tmpTotal;
    if (tmpFree == null) {
      final df = await _out('/bin/sh', ['-c', 'df -k /tmp | tail -n 1']);
      if (df != null) {
        final (total, free) = parseDf(df);
        if (free != null) tmpFree = free * 1024;
        if (total != null) tmpTotal = total * 1024;
      }
    }

    return BackupFacts(
      readAt: at,
      model: model,
      board: boardName,
      boardVerified: base.boardVerified,
      release: release,
      family: family,
      familyLabel: label,
      tmpFree: tmpFree,
      tmpTotal: tmpTotal,
      partitions: base.partitions,
      sysupgrade: replies[3] == true
          ? true
          : await _sysupgrade(release['DISTRIB_ID']),
      partial: _partial,
    );
  }

  Future<Json?> _boardJson() async {
    final text = await _read('/etc/board.json');
    if (text == null) return null;
    try {
      return readMap(jsonDecode(text));
    } catch (_) {
      return null;
    }
  }

  Future<(Family, String?)> _familyFromFiles() async {
    if (await _read('/etc/immortalwrt_release') != null) {
      return (Family.immortalwrt, 'ImmortalWrt');
    }
    final gl = await _read('/etc/glversion');
    if (gl != null) return (Family.glinet, 'GL.iNet Firmware ($gl)');
    if (await _read('/etc/gargoyle_release') != null) {
      return (Family.gargoyle, 'Gargoyle Router OS');
    }
    if ((await _read('/etc/os-release'))?.contains('LEDE') ?? false) {
      return (Family.lede, 'LEDE Reboot');
    }
    if (await _read('/etc/openwrt_release') != null) {
      return (Family.openwrt, 'OpenWrt');
    }
    return (Family.unknown, null);
  }

  Future<bool?> _sysupgrade(String? distribution) async {
    if (await _exists('/usr/sbin/sysupgrade') ||
        await _exists('/bin/sysupgrade')) {
      return true;
    }
    if (await _exec('/sbin/sysupgrade', ['--list-backup']) != null) {
      return true;
    }
    const known = {'openwrt', 'immortalwrt', 'lede'};
    return known.contains(distribution?.toLowerCase()) ? true : null;
  }
}
