// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm/xterm.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/router_store.dart';

import 'host_keys.dart';
import 'ssh_link.dart';

enum TermStatus {
  idle,
  connecting,
  live,
  needsPassword,
  wrongPassword,
  keyChanged,
  unreachable,
}

class TermState {
  const TermState(this.status);

  final TermStatus status;

  bool get live => status == TermStatus.live;
}

const sshPort = 22;

class TermNotifier extends AutoDisposeFamilyNotifier<TermState, String?> {
  final Terminal terminal = Terminal(maxLines: 2000);
  SshLink Function()? linkFor;

  SshLink? _link;
  StreamSubscription<String>? _sub;
  int _attempt = 0;
  bool _gone = false;
  String? _typed;
  String? _offered;

  @override
  TermState build(String? routerId) {
    ref.onDispose(_drop);
    terminal.onOutput = (data) {
      if (_live) _link?.write(data);
    };
    terminal.onResize = (w, h, _, _) => _link?.resize(w, h);
    scheduleMicrotask(connect);
    return const TermState(TermStatus.idle);
  }

  void _drop() {
    _gone = true;
    _attempt++;
    _typed = null;
    _offered = null;
    unawaited(_sub?.cancel());
    _sub = null;
    final link = _link;
    _link = null;
    unawaited(link?.close());
  }

  bool get _live => !_gone && state.live;

  void _say(String text) => terminal.write(text);

  void _set(TermStatus s) {
    if (!_gone) state = TermState(s);
  }

  Future<void> _closeLink() async {
    final sub = _sub;
    final link = _link;
    _sub = null;
    _link = null;
    await sub?.cancel();
    await link?.close();
  }

  Future<RouterTarget?> _targetById(String id) async {
    try {
      final all = (await ref.read(routersProvider.future)).routers;
      return all.where((r) => r.id == id).lastOrNull;
    } catch (_) {
      return null;
    }
  }

  Future<void> connect() async {
    if (_gone) return;
    final attempt = ++_attempt;
    final routerId = arg;
    final reviewer = ref.read(reviewerProvider);
    final signedIn = ref.read(sessionProvider).valueOrNull;
    final keys = HostKeys(ref.read(keyValueStoreProvider));
    final make = linkFor;
    await _closeLink();
    if (attempt != _attempt) return;

    RouterTarget? target;
    if (!reviewer && routerId != null) {
      target = await _targetById(routerId);
      if (attempt != _attempt) return;
    }
    final host = reviewer ? '192.168.1.1' : target?.hostOnly;
    var password = reviewer ? 'demo' : _typed ?? target?.password ?? '';
    if (password.isEmpty &&
        signedIn is SessionSignedIn &&
        signedIn.router.id == routerId) {
      password = signedIn.router.password;
    }
    if (host == null || host.isEmpty || password.isEmpty) {
      _say('\r\n[Waiting for the router password]\r\n');
      _set(TermStatus.needsPassword);
      return;
    }

    final link = make?.call() ?? (reviewer ? DemoLink() : DartSshLink());
    _link = link;
    _set(TermStatus.connecting);
    _say('Connecting to $host...\r\n');
    try {
      await link.open(
        host: host,
        port: sshPort,
        user: target?.username ?? 'root',
        password: password,
        checkKey: (fp) async {
          final ok = reviewer || await keys.check(host, sshPort, fp);
          if (!ok) _offered = fp;
          return ok;
        },
      );
    } on LinkFailure catch (f) {
      if (attempt != _attempt) return;
      _link = null;
      _say('\r\n[${f.words}]\r\n');
      _set(switch (f.kind) {
        CoreErrorKind.wrongPassword => TermStatus.wrongPassword,
        CoreErrorKind.certChanged => TermStatus.keyChanged,
        _ => TermStatus.unreachable,
      });
      return;
    }
    if (attempt != _attempt) {
      unawaited(link.close());
      return;
    }
    _sub = link.output.listen(
      terminal.write,
      onDone: () {
        if (attempt == _attempt) _set(TermStatus.idle);
      },
    );
    link.resize(terminal.viewWidth, terminal.viewHeight);
    _set(TermStatus.live);
  }

  Future<void> signIn(String password) async {
    if (password.isEmpty || _gone) return;
    _typed = password;
    await connect();
  }

  Future<void> trustNewKey() async {
    final fp = _offered;
    final routerId = arg;
    if (fp == null || _gone) return;
    final keys = HostKeys(ref.read(keyValueStoreProvider));
    final host = routerId == null
        ? null
        : (await _targetById(routerId))?.hostOnly;
    if (host == null || _gone) return;
    await keys.trust(host, sshPort, fp);
    _offered = null;
    await connect();
  }

  Future<void> reconnect() async {
    clear();
    await connect();
  }

  void send(String command) {
    final c = command.trim();
    if (c.isEmpty || !_live) return;
    _link?.write('$c\r');
  }

  void key(TerminalKey k) {
    if (_live) terminal.keyInput(k);
  }

  void ctrlC() {
    if (_live) _link?.write('\x03');
  }

  String text() {
    final lines = terminal.buffer.lines;
    final out = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      out.writeln(lines[i].toString());
    }
    return out.toString().trimRight();
  }

  void clear() {
    terminal.eraseDisplay();
    terminal.setCursor(0, 0);
  }
}

final terminalProvider = NotifierProvider.autoDispose
    .family<TermNotifier, TermState, String?>(TermNotifier.new);
