import 'dart:async';
import 'dart:collection';

import 'package:keystone/core/net/errors.dart';

class _Job {
  _Job(this.start, this.fail);

  final Future<void> Function() start;
  final void Function(CoreError lost) fail;
}

class WriteQueue {
  final Queue<_Job> _waiting = Queue<_Job>();
  bool _busy = false;
  bool _closed = false;

  bool get closed => _closed;

  Future<T> run<T>(Future<T> Function() task) {
    if (_closed) return Future<T>.error(CoreError.sessionLost());
    final outcome = Completer<T>();
    _waiting.add(
      _Job(() async {
        try {
          outcome.complete(await task());
        } catch (problem, trace) {
          outcome.completeError(problem, trace);
        }
      }, outcome.completeError),
    );
    scheduleMicrotask(_pump);
    return outcome.future;
  }

  Future<void> _pump() async {
    if (_busy) return;
    _busy = true;
    while (_waiting.isNotEmpty) {
      final job = _waiting.removeFirst();
      if (_closed) {
        job.fail(CoreError.sessionLost());
      } else {
        await job.start();
      }
    }
    _busy = false;
  }

  void close() {
    _closed = true;
    scheduleMicrotask(_pump);
  }
}
