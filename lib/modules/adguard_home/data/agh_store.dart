// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:keystone/core/log.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/modules/adguard_home/data/adguard_profile.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';

class AghStore {
  AghStore(this._kv);

  static const String profilesKey = 'agh_instance_profiles';

  final KeyValueStore _kv;

  Future<List<AghServer>> stored() async {
    final text = await _kv.read(profilesKey);
    if (text == null || text.isEmpty) return <AghServer>[];
    try {
      final list = jsonDecode(text);
      if (list is! List) return <AghServer>[];
      return [
        for (final item in list)
          if (item is Map) AghServer.fromJson(Map<String, Object?>.from(item)),
      ];
    } on FormatException {
      coreLog('AdGuard profiles are not readable');
      return <AghServer>[];
    }
  }

  Future<void> _save(List<AghServer> profiles) => _kv.write(
    profilesKey,
    jsonEncode([for (final p in profiles) p.toJson()]),
  );

  Future<List<AghServer>> profilesFor(
    String routerId,
    String routerHost,
  ) async {
    final mine = [
      for (final p in await stored())
        if (!p.onThisRouter || p.routerId == routerId) p,
    ];
    final local = AghServer.onRouter(routerId: routerId, address: routerHost);
    final hasLocal = mine.any((p) => p.id == local.id || p.onThisRouter);
    return [if (!hasLocal) local, ...mine];
  }

  Future<void> saveProfile(AghServer profile) async {
    final all = await stored();
    final at = all.indexWhere((p) => p.id == profile.id);
    if (at == -1) {
      all.add(profile);
    } else {
      all[at] = profile;
    }
    await _save(all);
  }

  Future<void> deleteProfile(String id) async {
    final all = await stored();
    await _save([
      for (final p in all)
        if (p.id != id) p,
    ]);
    await _kv.delete('agh_creds_$id');
  }

  Future<String?> activeId(String routerId) =>
      _kv.read('agh_active_profile_$routerId');

  Future<void> setActiveId(String routerId, String id) =>
      _kv.write('agh_active_profile_$routerId', id);

  Future<void> clearActiveId(String routerId) =>
      _kv.delete('agh_active_profile_$routerId');

  Future<AghCreds?> creds(String instanceId) async {
    final text = await _kv.read('agh_creds_$instanceId');
    if (text == null) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      final user = json['username'];
      final pass = json['password'];
      if (user is! String || pass is! String || user.isEmpty) return null;
      return AghCreds(user, pass);
    } on FormatException {
      return null;
    }
  }

  Future<void> saveCreds(String instanceId, AghCreds creds) => _kv.write(
    'agh_creds_$instanceId',
    jsonEncode({'username': creds.username, 'password': creds.password}),
  );
}
