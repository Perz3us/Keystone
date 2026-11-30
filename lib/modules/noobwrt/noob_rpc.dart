// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

class NoobRpcError implements Exception {
  final String message;
  const NoobRpcError(this.message);

  static const slow = NoobRpcError('the router took too long to answer');

  static const refused = NoobRpcError(
    'the router refused. Sign out and back in; if it keeps happening, '
    "this login isn't allowed to change it.",
  );
  @override
  String toString() => message;
}

const _ubusErrors = {
  1: 'Invalid command',
  2: 'Invalid argument',
  3: 'Method not found',
  4: 'Not found',
  5: 'No data',
  6: 'Permission denied',
  7: 'Timed out',
  8: 'Not supported',
};

typedef NoobRunner = Future<T> Function<T>(Future<T> Function() job);

Future<T> directRun<T>(Future<T> Function() job) => job();

const _notLoggedIn = NoobRpcError('Not signed in to a router');

class _SignedOutBus implements Ubus {
  const _SignedOutBus();

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) => Future<Json>.error(_notLoggedIn);

  @override
  Future<Json> list(String object) => Future<Json>.error(_notLoggedIn);
}

Ubus noobBusFrom(Session? session) =>
    session == null ? const _SignedOutBus() : SessionUbus(session);

Ubus noobBus(WidgetRef ref) => noobBusFrom(ref.read(activeSessionProvider));

Ubus noobBusOf(Ref ref) => noobBusFrom(ref.read(activeSessionProvider));

Ubus noobBusFor(ProviderContainer c) =>
    noobBusFrom(c.read(activeSessionProvider));

bool noobReviewer(WidgetRef ref) {
  try {
    return ref.read(sourceProvider) is DemoSource;
  } on CoreError {
    return false;
  }
}

Future<T> noobWrite<T>(WidgetRef ref, Future<T> Function(Ubus bus) job) {
  final bus = noobBus(ref);
  return ref.read(writeQueueProvider).run(() => job(bus));
}

NoobRpcError _mapped(CoreError e) {
  switch (e.kind) {
    case CoreErrorKind.denied:
      return NoobRpcError.refused;
    case CoreErrorKind.notFound:
      return NoobRpcError(_ubusErrors[4]!);
    case CoreErrorKind.methodMissing:
      return NoobRpcError(_ubusErrors[3]!);
    case CoreErrorKind.timeout:
      return NoobRpcError.slow;
    case CoreErrorKind.sessionLost:
      return _notLoggedIn;
    case CoreErrorKind.ubus:
      final code = e.ubusStatus ?? 0;
      return NoobRpcError(_ubusErrors[code] ?? 'Error $code');
    default:
      throw e;
  }
}

Future<Map<String, dynamic>> noobCall(
  Ubus bus,
  String object,
  String method, [
  Map<String, dynamic>? params,
]) async {
  try {
    final data = await bus.call(object, method, {...?params});
    return Map<String, dynamic>.from(data);
  } on CoreError catch (e) {
    throw _mapped(e);
  }
}

Future<String> noobReadFile(Ubus bus, String path) async {
  final r = await noobCall(bus, 'file', 'read', {'path': path});
  return r['data']?.toString() ?? '';
}

Future<Map<String, dynamic>> noobReadJson(Ubus bus, String path) async {
  final data = jsonDecode(await noobReadFile(bus, path));
  return data is Map ? Map<String, dynamic>.from(data) : const {};
}

Future<List<String>> noobListDir(Ubus bus, String path) async {
  final r = await noobCall(bus, 'file', 'list', {'path': path});
  final entries = r['entries'];
  if (entries is! List) return const [];
  return [
    for (final e in entries)
      if (e is Map && e['name'] != null) e['name'].toString(),
  ];
}

String? noobValue(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return (s.isEmpty || s == '-') ? null : s;
}

Future<List<Map<String, dynamic>>> noobUciSections(
  Ubus bus,
  String config,
) async {
  final r = await noobCall(bus, 'uci', 'get', {'config': config});
  final values = r['values'];
  if (values is! Map) return const [];
  final list = [
    for (final v in values.values)
      if (v is Map) Map<String, dynamic>.from(v),
  ];
  list.sort((a, b) => ((a['.index'] ?? 0) as num).compareTo(b['.index'] ?? 0));
  return list;
}

Future<void> noobUciSet(
  Ubus bus,
  String config,
  String section,
  Map<String, String> values,
) async {
  await noobCall(bus, 'uci', 'set', {
    'config': config,
    'section': section,
    'values': values,
  });
  await noobUciCommit(bus, config);
}

Future<void> noobUciCommit(Ubus bus, String config) async {
  try {
    await noobCall(bus, 'uci', 'commit', {'config': config});
  } on NoobRpcError catch (e) {
    if (!identical(e, NoobRpcError.refused)) rethrow;
    await noobCall(bus, 'uci', 'apply', {'rollback': false});
  }
}

Future<Map<String, dynamic>> noobServices(Ubus bus) =>
    noobCall(bus, 'rc', 'list');

Future<void> noobService(Ubus bus, String name, String action) =>
    noobCall(bus, 'rc', 'init', {'name': name, 'action': action});
