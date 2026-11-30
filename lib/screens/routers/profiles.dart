// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/utils/os_platform_integration.dart';

class ImportReport {
  const ImportReport.problem(String this.problem, {this.notes = const []})
    : added = 0,
      updated = 0;

  const ImportReport.done({
    required this.added,
    required this.updated,
    this.notes = const [],
  }) : problem = null;

  final int added;
  final int updated;
  final String? problem;
  final List<String> notes;

  bool get ok => problem == null;
}

const _demoIds = {'reviewer-mock-router', 'http://192.168.1.1-root-mock'};

bool _demoId(String id) =>
    _demoIds.contains(id) || id.startsWith('reviewer://');

bool _demoEntry(RouterTarget r) =>
    r.id == demoRouter.id ||
    r.id.startsWith('reviewer://') ||
    (r.hostname == demoRouter.hostname && r.id == 'http://192.168.1.1-root');

String profileId(String host, String user, bool https) =>
    '${https ? 'https' : 'http'}://$host-$user';

String? exportProfilesJson(List<RouterTarget> routers, DateTime now) {
  final kept = routers.where((r) => !_demoEntry(r)).toList();
  if (kept.isEmpty) return null;
  return const JsonEncoder.withIndent('  ').convert({
    'version': 1,
    'exportedAt': now.toUtc().toIso8601String(),
    'app': 'Keystone',
    'profiles': [
      for (final r in kept)
        {
          'id': r.id,
          'ipAddress': r.host,
          'username': r.username,
          'password': r.password,
          'useHttps': r.https,
          'lastKnownHostname': ?r.hostname,
          'name': ?r.name,
          'lastKnownModel': ?r.model,
        },
    ],
  });
}

String _two(int n) => n.toString().padLeft(2, '0');

String profileFileName(DateTime t) =>
    'keystone_routers_${t.year}${_two(t.month)}${_two(t.day)}_'
    '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}.json';

Future<SavedFile?> exportProfiles(
  RouterStore store, {
  required bool demo,
}) async {
  if (demo) return null;
  final now = DateTime.now();
  final text = exportProfilesJson(await store.list(), now);
  if (text == null) return null;
  return saveToDevice(
    bytes: Uint8List.fromList(utf8.encode(text)),
    fileName: profileFileName(now),
  );
}

String? _trimmed(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;

({Map<String, Object?>? entry, String? note}) _readEntry(Object? item, int n) {
  if (item is! Map) {
    return (entry: null, note: 'Item $n isn’t a router entry.');
  }
  final address = _trimmed(item['ipAddress']);
  if (address == null) {
    return (entry: null, note: 'Entry $n has no address.');
  }
  final bare = address
      .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
      .split('/')
      .first
      .split(':')
      .first
      .trim();
  if (bare.isEmpty || bare.contains(RegExp(r'\s'))) {
    return (
      entry: null,
      note: 'Entry $n has an address that can’t be used: "$address".',
    );
  }
  final user = _trimmed(item['username']);
  if (user == null) {
    return (entry: null, note: 'Entry $n ($address) has no username.');
  }
  final https = item['useHttps'] == true || item['useHttps'] == 'true';
  final hostname = _trimmed(item['lastKnownHostname']);
  final id = _trimmed(item['id']) ?? profileId(address, user, https);
  if (_demoId(id) || hostname == demoRouter.hostname) {
    return (
      entry: null,
      note: 'Entry $n ($address) is a demo router, so it was skipped.',
    );
  }
  return (
    entry: {
      'id': id,
      'ipAddress': address,
      'username': user,
      'password': item['password'] is String ? item['password'] : '',
      'useHttps': https,
      'name': ?_trimmed(item['name']),
      'lastKnownHostname': ?hostname,
    },
    note: null,
  );
}

typedef _ParsedFile = ({
  List<Map<String, Object?>> entries,
  List<String> notes,
});

Object _parseFile(String text) {
  var body = text.trim();
  if (body.startsWith('﻿')) body = body.substring(1).trim();
  if (body.isEmpty) return const ImportReport.problem('That file is empty.');
  Object? json;
  try {
    json = jsonDecode(body);
  } on FormatException catch (e) {
    return ImportReport.problem('That isn’t valid JSON: ${e.message}');
  } catch (e) {
    return ImportReport.problem('Couldn’t read that file: $e');
  }
  final List<Object?> items;
  if (json is List) {
    items = json;
  } else if (json is Map && json['profiles'] is List) {
    items = json['profiles'] as List;
  } else if (json is Map &&
      json.containsKey('ipAddress') &&
      json.containsKey('username')) {
    items = [json];
  } else if (json is Map) {
    return const ImportReport.problem(
      'Expected a "profiles" list or a single router entry.',
    );
  } else {
    return const ImportReport.problem(
      'The file should hold a list or an object.',
    );
  }
  if (items.isEmpty) {
    return const ImportReport.problem('There are no routers in that file.');
  }
  final entries = <Map<String, Object?>>[];
  final notes = <String>[];
  for (var i = 0; i < items.length; i++) {
    final read = _readEntry(items[i], i + 1);
    if (read.entry != null) entries.add(read.entry!);
    if (read.note != null) notes.add(read.note!);
  }
  if (entries.isEmpty) {
    return ImportReport.problem(
      'No usable routers: ${notes.join('; ')}',
      notes: notes,
    );
  }
  return (entries: entries, notes: notes);
}

Future<ImportReport> importProfiles(
  RouterStore store,
  String text, {
  required bool demo,
}) async {
  if (demo) {
    return const ImportReport.problem(
      'Routers can’t be imported in reviewer mode.',
    );
  }
  final parsed = _parseFile(text);
  if (parsed is ImportReport) return parsed;
  final (:entries, :notes) = parsed as _ParsedFile;
  final existing = {for (final r in await store.list()) r.id: r};
  var added = 0, updated = 0;
  for (final entry in entries) {
    final old = existing[entry['id']];
    if (old == null) {
      await store.add(RouterTarget.fromJson(entry));
      added++;
      continue;
    }
    await store.update(
      RouterTarget.fromJson({
        ...old.toJson(),
        'password': entry['password'],
        'useHttps': entry['useHttps'],
        'name': entry['name'] ?? old.name,
        'lastKnownHostname': entry['lastKnownHostname'] ?? old.hostname,
      }),
    );
    updated++;
  }
  if (await store.selected() == null) {
    final all = await store.list();
    if (all.isNotEmpty) await store.select(all.first.id);
  }
  return ImportReport.done(added: added, updated: updated, notes: notes);
}

Future<ImportReport> importProfilesFromFile(
  RouterStore store, {
  required bool demo,
}) async {
  PlatformFile? file;
  var asked = false;
  try {
    file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    asked = true;
  } catch (_) {}
  if (!asked) {
    try {
      file = await FilePicker.pickFile(type: FileType.any);
    } catch (e) {
      return ImportReport.problem('Couldn’t open the file picker: $e');
    }
  }
  if (file == null) return const ImportReport.problem('No file was chosen.');
  if (!file.name.toLowerCase().endsWith('.json')) {
    return const ImportReport.problem('Choose a .json file.');
  }
  String text;
  try {
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) throw const FormatException('empty');
    text = utf8.decode(bytes);
  } catch (_) {
    try {
      text = await file.xFile.readAsString();
    } catch (e) {
      final path = file.path;
      if (path == null || path.isEmpty) {
        return ImportReport.problem('Couldn’t read the file: $e');
      }
      final f = File(path);
      if (!await f.exists()) {
        return const ImportReport.problem('That file can’t be found.');
      }
      text = await f.readAsString();
    }
  }
  if (text.trim().isEmpty) {
    return const ImportReport.problem('That file is empty.');
  }
  return importProfiles(store, text, demo: demo);
}
