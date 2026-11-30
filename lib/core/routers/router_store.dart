import 'dart:convert';

import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/routers/kv.dart';

class RouterTarget {
  const RouterTarget({
    required this.id,
    required this.host,
    required this.username,
    required this.password,
    required this.https,
    this.httpsWorked = false,
    this.name,
    this.hostname,
    this.model,
    this.raw = const <String, Object?>{},
  });

  factory RouterTarget.fromJson(Map<String, Object?> json) {
    return RouterTarget(
      id: _string(json['id']) ?? '',
      host: cleanHost(_string(json['ipAddress']) ?? ''),
      username: _string(json['username']) ?? 'root',
      password: _string(json['password']) ?? '',
      https: json['useHttps'] == true || json['useHttps'] == 'true',
      httpsWorked: json['httpsWorked'] == true || json['httpsWorked'] == 'true',
      name: _string(json['name']),
      hostname: _string(json['lastKnownHostname']),
      model: _string(json['lastKnownModel']),
      raw: Map<String, Object?>.from(json),
    );
  }

  final String id;
  final String host;
  final String username;
  final String password;
  final bool https;
  final bool httpsWorked;
  final String? name;
  final String? hostname;
  final String? model;
  final Map<String, Object?> raw;

  static String cleanHost(String value) {
    var host = value.trim();
    final lower = host.toLowerCase();
    if (lower.startsWith('http://')) {
      host = host.substring(7);
    } else if (lower.startsWith('https://')) {
      host = host.substring(8);
    }
    while (host.endsWith('/')) {
      host = host.substring(0, host.length - 1);
    }
    return host;
  }

  static String? _string(Object? value) {
    if (value is String) return value;
    if (value is int || value is double || value is bool) {
      return value.toString();
    }
    return null;
  }

  (String, int?) _split() {
    final value = host;
    final end = value.indexOf(']');
    if (value.startsWith('[') && end != -1) {
      final rest = value.substring(end + 1);
      final port = rest.startsWith(':')
          ? int.tryParse(rest.substring(1))
          : null;
      return (value.substring(1, end), port);
    }
    final colon = value.indexOf(':');
    if (colon != -1 && colon == value.lastIndexOf(':')) {
      final port = int.tryParse(value.substring(colon + 1));
      if (port != null) return (value.substring(0, colon), port);
    }
    return (value, null);
  }

  String get hostOnly => _split().$1;

  int get port => _split().$2 ?? (https ? 443 : 80);

  Map<String, Object?> toJson() {
    final out = Map<String, Object?>.from(raw);
    out['id'] = id;
    out['ipAddress'] = host;
    out['username'] = username;
    out['password'] = password;
    out['useHttps'] = https;
    out['httpsWorked'] = httpsWorked;
    out['lastKnownHostname'] = hostname;
    out['name'] = name;
    out['lastKnownModel'] = model;
    return out;
  }
}

class RouterStore {
  RouterStore(this.store, this.pins);

  static const String routersKey = 'routers';
  static const String selectedKey = 'selectedRouterId';

  final KeyValueStore store;
  final PinStore pins;

  final SerialQueue _queue = SerialQueue();

  Future<List<RouterTarget>> list() async {
    try {
      return await _read();
    } catch (_) {
      return <RouterTarget>[];
    }
  }

  Future<List<RouterTarget>> _read() async {
    final raw = await store.read(routersKey);
    if (raw == null || raw.isEmpty) return <RouterTarget>[];
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return <RouterTarget>[];
    }
    if (decoded is! List) return <RouterTarget>[];
    final routers = <RouterTarget>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final map = Map<String, Object?>.from(entry);
      final id = map['id'];
      if (id is! String || id.isEmpty) continue;
      routers.add(RouterTarget.fromJson(map));
    }
    return routers;
  }

  Future<RouterTarget?> selected() async {
    final id = await store.read(selectedKey);
    if (id == null || id.isEmpty) return null;
    final routers = await list();
    for (final router in routers) {
      if (router.id == id) return router;
    }
    return null;
  }

  Future<void> select(String id) async {
    await _queue.run(() => store.write(selectedKey, id));
  }

  Future<void> add(RouterTarget router) async {
    await _queue.run(() async {
      final routers = await _read();
      final stored = <Map<String, Object?>>[];
      var replaced = false;
      for (final entry in routers) {
        if (entry.id == router.id) {
          stored.add(router.toJson());
          replaced = true;
        } else {
          stored.add(entry.toJson());
        }
      }
      if (!replaced) stored.add(router.toJson());
      await store.write(routersKey, jsonEncode(stored));
    });
  }

  Future<void> update(RouterTarget router) async {
    await _queue.run(() async {
      final routers = await _read();
      final stored = <Map<String, Object?>>[];
      var found = false;
      for (final entry in routers) {
        if (entry.id == router.id) {
          final merged = Map<String, Object?>.from(entry.raw);
          merged.addAll(router.toJson());
          stored.add(merged);
          found = true;
        } else {
          stored.add(entry.toJson());
        }
      }
      if (!found) return;
      await store.write(routersKey, jsonEncode(stored));
    });
  }

  Future<void> remove(String id) async {
    await _queue.run(() async {
      final routers = await _read();
      final stored = <Map<String, Object?>>[];
      RouterTarget? removed;
      for (final entry in routers) {
        if (entry.id == id) {
          removed = entry;
          continue;
        }
        stored.add(entry.toJson());
      }
      if (removed == null) return;
      await store.write(routersKey, jsonEncode(stored));
      final selectedId = await store.read(selectedKey);
      if (selectedId == id) await store.delete(selectedKey);
      await pins.clearFor(removed.hostOnly, removed.port);
    });
  }
}
