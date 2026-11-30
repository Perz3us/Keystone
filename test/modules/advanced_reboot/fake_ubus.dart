// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

typedef Answer = Object? Function(String object, String method, Json params);

class FakeUbus implements Ubus {
  FakeUbus([this.answer]);

  Answer? answer;
  final List<String> calls = <String>[];

  static String key(String object, String method, Json params) {
    if (object == 'file' && method == 'exec') {
      return 'exec ${params['command']} ${(params['params'] as List).join(' ')}'
          .trim();
    }
    if (object == 'file') return '$method ${params['path']}';
    return '$object $method';
  }

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    calls.add(key(object, method, params));
    final reply = answer?.call(object, method, params);
    if (reply is CoreError) throw reply;
    if (reply is Map) return reply.cast<String, Object?>();
    throw CoreError.notFound();
  }

  @override
  Future<Json> list(String object) async => throw CoreError.notFound();
}

Answer table(Map<String, Object?> replies) =>
    (object, method, params) => replies[FakeUbus.key(object, method, params)];

Json out(String stdout, [int code = 0]) => {'code': code, 'stdout': stdout};

Json data(String text) => {'data': text};
