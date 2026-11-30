// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';

typedef Peer = (String name, String endpoint);

String _short(String key) => key.length > 8 ? key.substring(0, 8) : key;

class NetworkWriter {
  NetworkWriter(this.bus, {this.queue, this.safe, this.demo = false});

  factory NetworkWriter.of(WidgetRef ref) {
    final session = ref.read(activeSessionProvider);
    return NetworkWriter(
      session == null ? const _NoBus() : SessionUbus(session),
      queue: ref.read(writeQueueProvider).run,
      safe: session == null ? null : () => SafeApply.forSession(session),
      demo: ref.read(reviewerProvider),
    );
  }

  final Ubus bus;
  final Future<T> Function<T>(Future<T> Function())? queue;
  final SafeApply Function()? safe;
  final bool demo;

  Future<T> _queued<T>(Future<T> Function() job) =>
      queue == null ? job() : queue!(job);

  static bool _ran(Json reply) {
    final code = reply['code'];
    return code is! int || code == 0;
  }

  Future<bool> _exec(String command, List<String> params) async {
    try {
      return _ran(
        await bus.call('file', 'exec', {'command': command, 'params': params}),
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> _ubus(String object, String method) async {
    try {
      await bus.call(object, method, const {});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> restart(String name) async {
    if (demo) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return true;
    }
    return _queued(() async {
      final down = await _exec('/sbin/ifdown', [name]);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final up = await _exec('/sbin/ifup', [name]);
      if (down || up) return true;
      final iface = 'network.interface.$name';
      final ubusDown = await _ubus(iface, 'down');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final ubusUp = await _ubus(iface, 'up');
      if (ubusDown || ubusUp) return true;
      return _exec('/bin/sh', [
        '-c',
        'ifdown $name 2>/dev/null; sleep 1; ifup $name 2>/dev/null',
      ]);
    });
  }

  Future<bool> setOn(String name, bool on) async {
    if (demo) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return true;
    }
    return _queued(() async {
      final uci = Uci(bus);
      try {
        await uci.set('network', name, {'disabled': on ? '0' : '1'});
      } catch (_) {
        await uci.revert('network').then((_) {}, onError: (Object _) {});
        return false;
      }
      final make = safe;
      if (make != null) {
        try {
          final result = await make().run(const ['network']);
          return result == ApplyResult.done ||
              result == ApplyResult.unprotected;
        } catch (_) {
          return false;
        }
      }
      try {
        await uci.commit('network');
      } catch (_) {
        return false;
      }
      try {
        await bus.call('rc', 'init', const {
          'name': 'network',
          'action': 'reload',
        });
      } catch (_) {
        await _exec('/etc/init.d/network', const ['reload']);
      }
      return true;
    });
  }

  Future<List<Peer>> peers(String name) async {
    if (demo) return const [];
    final found = <String, String>{};
    try {
      final values = readMap((await Uci(bus).get('network'))['values'])?.values;
      for (final section in values ?? const <Object?>[]) {
        final s = readMap(section);
        final key = readString(s?['public_key']) ?? '';
        if (s == null || key.isEmpty) continue;
        final type = readString(s['.type']) ?? '';
        final owner =
            readString(s['interface']) ??
            (type.startsWith('wireguard_') && type != 'wireguard_peer'
                ? type.substring('wireguard_'.length)
                : null);
        if (owner != null && owner != name) continue;
        final host = readString(s['endpoint_host']) ?? '';
        final port = readString(s['endpoint_port']);
        found[key] = host.isEmpty
            ? 'N/A'
            : (port == null ? host : '$host:$port');
      }
    } catch (_) {}
    try {
      final live = await bus.call('luci.wireguard', 'getWgInstances', const {});
      final mine = readMap(live[name]);
      final list = mine?['peers'];
      final entries = list is Map
          ? list.values
          : (list is List ? list : const []);
      for (final p in entries) {
        final peer = readMap(p);
        final key = readString(peer?['public_key']);
        if (key == null) continue;
        found[key] = readString(peer?['endpoint']) ?? 'N/A';
      }
    } catch (_) {}
    return [
      for (final MapEntry(:key, :value) in found.entries) (_short(key), value),
    ];
  }
}

class _NoBus implements Ubus {
  const _NoBus();

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) => Future<Json>.error(CoreError.sessionLost());

  @override
  Future<Json> list(String object) =>
      Future<Json>.error(CoreError.sessionLost());
}
