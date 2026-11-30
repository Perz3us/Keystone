// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reviewer.dart';

typedef Grants = Map<String, List<String>>;

class Access {
  const Access({this.ubus = const {}, this.uci = const {}, this.read = false});

  factory Access.fromJson(Map<String, Object?> json) {
    Grants grants(Object? v) => {
      if (v is Map)
        for (final MapEntry(:key, :value) in v.entries)
          '$key': [
            if (value is List)
              for (final x in value) '$x',
          ],
    };
    return Access(
      ubus: grants(json['ubus']),
      uci: grants(json['uci']),
      read: true,
    );
  }

  static const unknown = Access();

  static const demo = Access(
    ubus: {
      '*': ['*'],
      'luci': ['setPassword'],
    },
    read: true,
  );

  final Grants ubus;
  final Grants uci;
  final bool read;

  static bool _writes(List<String>? grant) =>
      grant != null && (grant.contains('write') || grant.contains('*'));

  bool get canWriteUci {
    if (!read || ubus.isEmpty || ubus.containsKey('*')) return true;
    if (uci.values.any(_writes)) return true;
    final methods = ubus['uci'];
    if (methods == null) return false;
    bool has(String m) => methods.contains(m) || methods.contains('*');
    return has('set') && (has('apply') || has('commit'));
  }

  bool get canWriteFirewall {
    if (!canWriteUci) return false;
    final grant = uci['firewall'];
    return grant == null || _writes(grant);
  }

  bool get canSetPassword => ubus['luci']?.contains('setPassword') ?? false;
}

final accessProvider = FutureProvider<Access>((ref) async {
  if (ref.watch(reviewerProvider)) return Access.demo;
  final session = ref.watch(activeSessionProvider);
  if (session == null) return Access.unknown;
  try {
    return Access.fromJson(await session.call('session', 'access', const {}));
  } catch (_) {
    return Access.unknown;
  }
});
