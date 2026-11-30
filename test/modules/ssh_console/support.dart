// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/modules/ssh_console/ssh_link.dart';
import '../../support/reviewer.dart';

class FakeLink implements SshLink {
  FakeLink({this.fail, this.fingerprint = 'aa11', this.gate});

  final CoreErrorKind? fail;
  final String fingerprint;
  final Completer<void>? gate;
  final out = StreamController<String>.broadcast();
  final written = <String>[];
  final sizes = <(int, int)>[];
  String? host;
  int? port;
  String? user;
  String? password;
  bool closed = false;

  @override
  Stream<String> get output => out.stream;

  @override
  Future<void> open({
    required String host,
    required int port,
    required String user,
    required String password,
    required KeyCheck checkKey,
  }) async {
    this.host = host;
    this.port = port;
    this.user = user;
    await gate?.future;
    if (!await checkKey(fingerprint)) {
      throw const LinkFailure(CoreErrorKind.certChanged, 'Router key changed');
    }
    this.password = password;
    if (fail case final k?) throw LinkFailure(k, 'failed: ${k.name}');
  }

  @override
  void write(String text) => written.add(text);

  @override
  void resize(int cols, int rows) => sizes.add((cols, rows));

  @override
  Future<void> close() async {
    closed = true;
    await out.close();
  }
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

MemoryKeyValueStore routerKv({String password = 'secret', String? host}) =>
    MemoryKeyValueStore({
      'routers': jsonEncode([
        {
          'id': 'r1',
          'ipAddress': host ?? '192.168.1.1',
          'username': 'root',
          'password': password,
        },
      ]),
      'selectedRouterId': 'r1',
    });

ProviderContainer container(KeyValueStore kv, {bool reviewer = false}) {
  final c = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(kv),
      reviewerAs(reviewer),
    ],
  );
  return c;
}
