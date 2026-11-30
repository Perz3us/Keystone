// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/source.dart';

import '../services_system/support.dart';

class ModSource extends ServicesSource {
  ModSource(this.id, {super.data, super.error, this.origin = Origin.rpcd});

  final String id;
  Origin origin;

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    calls.add('module $id');
    if (id != this.id) throw CoreError.notFound();
    await gate?.future;
    final e = error;
    if (e != null) throw e;
    return Reply(
      data: ModuleData.fromJson({'id': id, ...?data}),
      same: false,
      rev: null,
      up: null,
      errors: const {},
      origin: origin,
      at: DateTime(2026),
    );
  }
}
