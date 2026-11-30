import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';

typedef Handler =
    Future<Json> Function(String object, String method, Json params);

class FakeSession extends Fake implements Session {
  FakeSession(this.handler);

  final Handler handler;
  final List<String> calls = <String>[];

  int count(String object, String method) =>
      calls.where((c) => c == '$object $method').length;

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) {
    calls.add('$object $method');
    return handler(object, method, params);
  }

  @override
  Future<Json> list(String object) => throw UnimplementedError();
}

class IdleSource extends Fake implements RouterSource {}

Json fileReply(Map<String, Object?> json) => {'data': jsonEncode(json)};

Widget noobScope({
  required Widget child,
  Session? session,
  ReplyCache? cache,
  TimerFactory? timer,
  List<Override> overrides = const <Override>[],
}) {
  final dir = Directory.systemTemp.createTempSync('noobwrt');
  return ProviderScope(
    overrides: [
      activeSessionProvider.overrideWithValue(session),
      activeRouterIdProvider.overrideWithValue('r1'),
      writeQueueProvider.overrideWithValue(WriteQueue()),
      sourceProvider.overrideWithValue(IdleSource()),
      replyCacheProvider.overrideWithValue(
        cache ?? ReplyCache(root: () async => dir),
      ),
      if (timer != null) pollTimerProvider.overrideWithValue(timer),
      ...overrides,
    ],
    child: child,
  );
}
