import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:keystone/core/log.dart';
import 'package:keystone/core/source/source.dart';

class CachedReply {
  CachedReply({
    String? text,
    this.raw,
    required this.rev,
    required this.at,
    required this.origin,
  }) : _text = text;

  final String? _text;
  final Map<String, Object?>? raw;

  late final String text = _text ?? jsonEncode(raw);
  final String? rev;
  final DateTime at;
  final Origin origin;

  CachedReply withAt(DateTime value, {String? rev}) => CachedReply(
    text: _text,
    raw: raw,
    rev: rev ?? this.rev,
    at: value,
    origin: origin,
  );
}

class _Slot {
  _Slot(this.entry);

  CachedReply entry;
  DateTime? writtenAt;
  bool dirty = false;
}

class ReplyCache {
  ReplyCache({
    required Future<Directory> Function() root,
    DateTime Function() clock = DateTime.now,
    this.writeEvery = const Duration(seconds: 60),
    this.maxAge = const Duration(days: 7),
    this.maxBytes = 2 * 1024 * 1024,
  }) : _root = root,
       _clock = clock;

  final Future<Directory> Function() _root;
  final DateTime Function() _clock;
  final Duration writeEvery;
  final Duration maxAge;
  final int maxBytes;

  final Map<String, Map<String, _Slot>> _memory =
      <String, Map<String, _Slot>>{};
  final Map<String, int> _generations = <String, int>{};

  static const Set<String> _neverCached = <String>{'wifi_key', 'diag'};

  static String key(String method, [Map<String, Object?> params = const {}]) {
    final names = params.keys.where((name) => name != 'rev').toList()..sort();
    if (names.isEmpty) return method;
    final ordered = <String, Object?>{for (final n in names) n: params[n]};
    return '$method ${jsonEncode(ordered)}';
  }

  static bool cacheable(
    String method,
    Map<String, Object?> params,
    Origin origin,
  ) {
    if (origin == Origin.demo) return false;
    if (_neverCached.contains(method)) return false;
    if (method == 'module' && params['id'] == 'logs') return false;
    return true;
  }

  int generation(String routerId) => _generations[routerId] ?? 0;

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  Future<Directory> _routerDir(String routerId) async {
    final root = await _root();
    return Directory('${root.path}/${_hash(routerId)}');
  }

  bool _fresh(CachedReply entry) => _clock().difference(entry.at) <= maxAge;

  Future<CachedReply?> read(String routerId, String key) async {
    final slot = _memory[routerId]?[key];
    if (slot != null) return _fresh(slot.entry) ? slot.entry : null;
    final born = generation(routerId);
    final dir = await _routerDir(routerId);
    final file = File('${dir.path}/${_hash(key)}.json');
    CachedReply? entry;
    try {
      if (!await file.exists()) return null;
      entry = _parse(await file.readAsString());
    } catch (_) {
      entry = null;
    }
    if (entry == null) {
      await _delete(file);
      return null;
    }
    if (!_fresh(entry)) {
      await _delete(file);
      return null;
    }
    if (born != generation(routerId)) return entry;
    final routerSlots = _memory.putIfAbsent(routerId, () => <String, _Slot>{});
    routerSlots.putIfAbsent(key, () => _Slot(entry!)..writtenAt = entry.at);
    return entry;
  }

  CachedReply? _parse(String content) {
    final split = content.indexOf('\n');
    if (split < 0) return null;
    final header = jsonDecode(content.substring(0, split));
    if (header is! Map) return null;
    final at = DateTime.tryParse('${header['at']}');
    final originName = header['origin'];
    final origin = Origin.values.where((o) => o.name == originName);
    if (at == null || origin.isEmpty) return null;
    final rev = header['rev'];
    return CachedReply(
      text: content.substring(split + 1),
      rev: rev is String ? rev : null,
      at: at,
      origin: origin.first,
    );
  }

  Future<void> put(
    String routerId,
    String key,
    CachedReply entry, {
    int? generation,
  }) async {
    if (generation != null && generation != this.generation(routerId)) return;
    final routerSlots = _memory.putIfAbsent(routerId, () => <String, _Slot>{});
    final slot = routerSlots[key];
    if (slot == null) {
      final created = _Slot(entry)..dirty = true;
      routerSlots[key] = created;
      await _write(routerId, key, created);
      return;
    }
    slot.entry = entry;
    slot.dirty = true;
    final last = slot.writtenAt;
    if (last == null || _clock().difference(last) >= writeEvery) {
      await _write(routerId, key, slot);
    }
  }

  void touch(
    String routerId,
    String key,
    DateTime at, {
    String? rev,
    int? generation,
  }) {
    if (generation != null && generation != this.generation(routerId)) return;
    final slot = _memory[routerId]?[key];
    if (slot == null) return;
    slot.entry = slot.entry.withAt(at, rev: rev);
    slot.dirty = true;
  }

  Future<void> flush() async {
    for (final routerEntry in _memory.entries.toList()) {
      for (final slotEntry in routerEntry.value.entries.toList()) {
        if (slotEntry.value.dirty) {
          await _write(routerEntry.key, slotEntry.key, slotEntry.value);
        }
      }
    }
  }

  Future<void> _write(String routerId, String key, _Slot slot) async {
    slot.dirty = false;
    slot.writtenAt = _clock();
    final entry = slot.entry;
    final born = generation(routerId);
    try {
      final dir = await _routerDir(routerId);
      if (born != generation(routerId)) return;
      await dir.create(recursive: true);
      final name = '${dir.path}/${_hash(key)}.json';
      final temp = File('$name.tmp');
      final header = jsonEncode(<String, Object?>{
        'rev': entry.rev,
        'at': entry.at.toUtc().toIso8601String(),
        'origin': entry.origin.name,
      });
      await temp.writeAsString('$header\n${entry.text}', flush: true);
      if (born != generation(routerId)) {
        await _delete(temp);
        return;
      }
      await temp.rename(name);
      await _trim(dir);
    } catch (error) {
      coreLog('cache write failed: ${error.runtimeType}');
    }
  }

  Future<void> _trim(Directory dir) async {
    final files = <File, FileStat>{};
    await for (final item in dir.list()) {
      if (item is File && item.path.endsWith('.json')) {
        files[item] = await item.stat();
      }
    }
    var total = files.values.fold<int>(0, (sum, stat) => sum + stat.size);
    if (total <= maxBytes) return;
    final oldest = files.keys.toList()
      ..sort((a, b) => files[a]!.modified.compareTo(files[b]!.modified));
    for (final file in oldest) {
      if (total <= maxBytes) break;
      total -= files[file]!.size;
      await _delete(file);
    }
  }

  Future<void> _pruneDir(Directory dir) async {
    await for (final item in dir.list()) {
      if (item is! File) continue;
      if (item.path.endsWith('.tmp')) {
        final age = DateTime.now().difference((await item.stat()).modified);
        if (age > const Duration(minutes: 1)) await _delete(item);
        continue;
      }
      CachedReply? entry;
      try {
        entry = _parse(await item.readAsString());
      } catch (_) {
        entry = null;
      }
      if (entry == null || !_fresh(entry)) await _delete(item);
    }
    await _trim(dir);
    if (await dir.list().isEmpty) await dir.delete();
  }

  Future<void> prune() async {
    try {
      final root = await _root();
      if (!await root.exists()) return;
      await for (final dir in root.list()) {
        if (dir is! Directory) continue;
        try {
          await _pruneDir(dir);
        } catch (error) {
          coreLog('cache prune folder failed: ${error.runtimeType}');
        }
      }
    } catch (error) {
      coreLog('cache prune failed: ${error.runtimeType}');
    }
  }

  Future<void> clear(String routerId) async {
    _memory.remove(routerId);
    _generations[routerId] = generation(routerId) + 1;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final dir = await _routerDir(routerId);
        if (await dir.exists()) await dir.delete(recursive: true);
        return;
      } catch (error) {
        coreLog('cache clear failed: ${error.runtimeType}');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  Future<void> _delete(FileSystemEntity entity) async {
    try {
      await entity.delete();
    } catch (_) {}
  }
}
