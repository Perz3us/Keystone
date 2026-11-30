// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/routers/kv.dart';

class HostKeys {
  HostKeys(this.store);

  final KeyValueStore store;

  static String keyFor(String host, int port) =>
      'ssh_host_key_${host.toLowerCase()}:$port';

  Future<bool> check(String host, int port, String fingerprint) async {
    final key = keyFor(host, port);
    final known = await store.read(key);
    if (known == null || known.isEmpty) {
      await store.write(key, fingerprint);
      return true;
    }
    return known == fingerprint;
  }

  Future<void> trust(String host, int port, String fingerprint) =>
      store.write(keyFor(host, port), fingerprint);
}
