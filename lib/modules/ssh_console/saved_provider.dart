// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';

import 'saved_commands.dart';

enum SaveOutcome { ok, full, invalid, failed }

class SavedState {
  const SavedState({this.list = const [], this.ready = false});

  final List<SavedCommand> list;
  final bool ready;
}

typedef _Change<T> = (List<SavedCommand>?, T) Function(List<SavedCommand>);

class SavedNotifier extends AutoDisposeFamilyNotifier<SavedState, String?> {
  Future<void> _chain = Future.value();
  List<SavedCommand> _list = const [];
  bool _ready = false;
  int _gen = 0;

  @override
  SavedState build(String? routerId) {
    final gen = ++_gen;
    ref.onDispose(() => _gen++);
    _ready = false;
    _list = const [];
    final store = SavedStore(ref.watch(keyValueStoreProvider));
    if (routerId != null) unawaited(_load(store, routerId, gen));
    return const SavedState();
  }

  Future<void> _load(SavedStore store, String routerId, int gen) async {
    final list = await store.load(routerId);
    if (gen != _gen) return;
    _list = list;
    _ready = true;
    state = SavedState(list: list, ready: true);
  }

  Future<T> _write<T>(T refused, T failed, _Change<T> change) {
    final routerId = arg;
    if (routerId == null || !_ready) return Future.value(refused);
    final store = SavedStore(ref.read(keyValueStoreProvider));
    final gen = _gen;
    final link = ref.keepAlive();
    final done = Completer<T>();
    _chain = _chain.then((_) async {
      try {
        final (next, result) = change(_list);
        if (next != null) {
          await store.store(routerId, next);
          _list = next;
          if (gen == _gen) state = SavedState(list: next, ready: true);
        }
        done.complete(result);
      } catch (_) {
        done.complete(failed);
      } finally {
        link.close();
      }
    });
    return done.future;
  }

  Future<SaveOutcome> save(String name, String command) {
    final n = name.trim();
    final c = command.trim();
    if (!fits(n, c)) return Future.value(SaveOutcome.invalid);
    final id = newCommandId(arg ?? '');
    return _write(SaveOutcome.failed, SaveOutcome.failed, (list) {
      if (list.length >= maxSaved) return (null, SaveOutcome.full);
      final item = SavedCommand(
        id: id,
        name: n,
        command: c,
        createdAt: DateTime.now(),
      );
      return ([...list, item], SaveOutcome.ok);
    });
  }

  Future<bool> remove(String id) => _write(false, false, (list) {
    final next = [
      for (final c in list)
        if (c.id != id) c,
    ];
    return (next.length == list.length ? null : next, true);
  });

  Future<int> import(String text) {
    final items = importItems(text);
    if (items == null || items.isEmpty) return Future.value(0);
    final routerId = arg ?? '';
    return _write(0, 0, (list) {
      final r = mergeImport(list, items, () => newCommandId(routerId));
      return (r.added > 0 ? r.list : null, r.added);
    });
  }
}

final savedCommandsProvider = NotifierProvider.autoDispose
    .family<SavedNotifier, SavedState, String?>(SavedNotifier.new);
