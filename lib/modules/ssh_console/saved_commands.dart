// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/routers/kv.dart';

const maxSaved = 50;
const maxNameLength = 80;
const maxCommandLength = 500;

class SavedCommand {
  const SavedCommand({
    required this.id,
    required this.name,
    required this.command,
    required this.createdAt,
    this.lastRunAt,
  });

  final String id;
  final String name;
  final String command;
  final DateTime createdAt;
  final DateTime? lastRunAt;

  static SavedCommand? read(Object? raw, String Function() newId) {
    final m = readMap(raw);
    if (m == null) return null;
    final name = '${m['name'] ?? ''}'.trim();
    final command = '${m['command'] ?? ''}'.trim();
    if (!fits(name, command)) return null;
    final id = '${m['id'] ?? ''}';
    return SavedCommand(
      id: id.isEmpty ? newId() : id,
      name: name,
      command: command,
      createdAt: DateTime.tryParse('${m['createdAt']}') ?? DateTime.now(),
      lastRunAt: DateTime.tryParse('${m['lastRunAt']}'),
    );
  }

  Map<String, Object?> toJson(String routerId) => {
    'id': id,
    'routerId': routerId,
    'name': name,
    'command': command,
    'createdAt': createdAt.toIso8601String(),
    if (lastRunAt case final t?) 'lastRunAt': t.toIso8601String(),
  };
}

bool fits(String name, String command) =>
    name.isNotEmpty &&
    command.isNotEmpty &&
    name.length <= maxNameLength &&
    command.length <= maxCommandLength;

int _seq = 0;

String newCommandId(String routerId) =>
    '${routerId}_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';

List<Object?>? importItems(String text) {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (decoded is List) return decoded;
  final top = readMap(decoded);
  if (top == null) return null;
  if (top['data'] case final List l) return l;
  final cats = readMap(top['categories']);
  final ssh = readMap(cats?['sshSavedCommands']);
  if (ssh?['data'] case final List l) return l;
  return null;
}

({List<SavedCommand> list, int added}) mergeImport(
  List<SavedCommand> current,
  List<Object?> items,
  String Function() newId,
) {
  final out = [...current];
  var added = 0;
  for (final raw in items) {
    final c = SavedCommand.read(raw, newId);
    if (c == null) continue;
    final at = out.indexWhere(
      (o) => o.id == c.id || (o.name == c.name && o.command == c.command),
    );
    if (at < 0) {
      if (out.length >= maxSaved) break;
      out.add(c);
      added++;
      continue;
    }
    final old = out[at];
    if (old.name == c.name && old.command == c.command) continue;
    out[at] = SavedCommand(
      id: old.id,
      name: c.name,
      command: c.command,
      createdAt: c.createdAt,
      lastRunAt: c.lastRunAt,
    );
    added++;
  }
  return (list: out, added: added);
}

class SavedStore {
  SavedStore(this.kv);

  final KeyValueStore kv;

  static String keyFor(String routerId) => 'ssh_saved_commands_$routerId';

  Future<List<SavedCommand>> load(String routerId) async {
    String? raw;
    try {
      raw = await kv.read(keyFor(routerId));
    } catch (_) {
      return const [];
    }
    if (raw == null || raw.isEmpty) return const [];
    final items = importItems(raw) ?? const [];
    return [
      for (final i in items)
        ?SavedCommand.read(i, () => newCommandId(routerId)),
    ];
  }

  Future<void> store(String routerId, List<SavedCommand> list) => kv.write(
    keyFor(routerId),
    jsonEncode([for (final c in list) c.toJson(routerId)]),
  );
}

enum CommandRisk { normal, elevated, destructive }

final _destructive = [
  RegExp(r'\brm\s+-\w*r'),
  RegExp(r'\b(sysupgrade|firstboot|mkfs)\b'),
  RegExp(r'\bmtd\s+(erase|write)\b'),
  RegExp(r'\bdd\s+if=.*of=/dev/'),
];

final _elevated = [
  RegExp(r'\b(reboot|poweroff|halt|passwd)\b'),
  RegExp(r'\buci\s+commit\b'),
  RegExp(r'\bopkg\s+(remove|install)\b'),
  RegExp(r'\bip6?tables\s+-f\b'),
  RegExp(r'\bnft\s+flush\b'),
  RegExp(r'/etc/init\.d/\S+\s+(stop|restart|reload)\b'),
];

CommandRisk commandRisk(String command) {
  final c = command.trim().toLowerCase();
  if (_destructive.any((r) => r.hasMatch(c))) return CommandRisk.destructive;
  if (_elevated.any((r) => r.hasMatch(c))) return CommandRisk.elevated;
  return CommandRisk.normal;
}
