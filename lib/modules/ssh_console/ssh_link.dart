// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:keystone/core/log.dart';
import 'package:keystone/core/net/errors.dart';

typedef KeyCheck = Future<bool> Function(String fingerprint);

class LinkFailure implements Exception {
  const LinkFailure(this.kind, this.words);

  final CoreErrorKind kind;
  final String words;
}

abstract class SshLink {
  Stream<String> get output;

  Future<void> open({
    required String host,
    required int port,
    required String user,
    required String password,
    required KeyCheck checkKey,
  });

  void write(String text);

  void resize(int cols, int rows);

  Future<void> close();
}

String hexOf(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

class DartSshLink implements SshLink {
  static const _wait = Duration(seconds: 15);

  final _out = StreamController<String>.broadcast();
  SSHClient? _client;
  SSHSession? _shell;
  final List<StreamSubscription<Uint8List>> _subs = [];
  bool _closed = false;

  @override
  Stream<String> get output => _out.stream;

  @override
  Future<void> open({
    required String host,
    required int port,
    required String user,
    required String password,
    required KeyCheck checkKey,
  }) async {
    var keyRefused = false;
    try {
      final socket = await SSHSocket.connect(host, port, timeout: _wait);
      if (_closed) {
        socket.destroy();
        throw TimeoutException('closed');
      }
      final client = SSHClient(
        socket,
        username: user,
        onVerifyHostKey: (type, fp) async {
          final ok = await checkKey(hexOf(fp));
          keyRefused = !ok;
          return ok && !_closed;
        },
        onPasswordRequest: () => _closed ? null : password,
        onUserInfoRequest: (req) =>
            _closed ? null : [for (final _ in req.prompts) password],
      );
      _client = client;
      await client.authenticated.timeout(_wait);
      final shell = await client.shell(
        pty: const SSHPtyConfig(type: 'xterm-256color'),
      );
      _shell = shell;
      void pipe(Uint8List data) {
        if (!_out.isClosed) _out.add(utf8.decode(data, allowMalformed: true));
      }

      _subs
        ..add(shell.stdout.listen(pipe, onDone: _ended, onError: (_) {}))
        ..add(shell.stderr.listen(pipe, onError: (_) {}));
      if (_closed) await close();
    } catch (e) {
      await close();
      throw _failure(e, keyRefused, host);
    }
  }

  static LinkFailure _failure(Object e, bool keyRefused, String host) {
    coreLog('ssh $host: ${e.runtimeType}');
    if (keyRefused || e is SSHHostkeyError) {
      return const LinkFailure(CoreErrorKind.certChanged, 'Router key changed');
    }
    if (e is SSHAuthFailError) {
      return const LinkFailure(
        CoreErrorKind.wrongPassword,
        'Sign-in failed. Check the router password',
      );
    }
    if (e is TimeoutException) {
      return const LinkFailure(CoreErrorKind.timeout, 'Connection timed out');
    }
    if (e is SocketException || e is SSHSocketError) {
      return const LinkFailure(
        CoreErrorKind.unreachable,
        "Couldn't reach the router",
      );
    }
    if (e is SSHAuthAbortError) {
      return const LinkFailure(
        CoreErrorKind.unreachable,
        'The connection dropped while signing in',
      );
    }
    return LinkFailure(
      CoreErrorKind.unreachable,
      'SSH error: ${e.runtimeType}',
    );
  }

  void _ended() {
    if (!_out.isClosed) _out.add('\r\n[Session ended]\r\n');
    unawaited(_out.close());
  }

  @override
  void write(String text) {
    _shell?.write(Uint8List.fromList(utf8.encode(text)));
  }

  @override
  void resize(int cols, int rows) => _shell?.resizeTerminal(cols, rows);

  @override
  Future<void> close() async {
    _closed = true;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final shell = _shell;
    final client = _client;
    _shell = null;
    _client = null;
    try {
      shell?.close();
    } catch (_) {}
    try {
      await client?.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }
}

class DemoLink implements SshLink {
  final _out = StreamController<String>.broadcast();
  final _line = StringBuffer();
  bool _open = false;
  static const _prompt = 'root@OpenWrt:~# ';
  static const _canned = {
    'uptime':
        ' 09:41:07 up 12 days,  4:02,  load average: 0.00, 0.03, 0.01\r\n',
    'uname -a':
        'Linux OpenWrt 5.15.137 #0 SMP Mon Oct 9 08:20:11 2023 mips GNU/Linux\r\n',
  };

  @override
  Stream<String> get output => _out.stream;

  @override
  Future<void> open({
    required String host,
    required int port,
    required String user,
    required String password,
    required KeyCheck checkKey,
  }) async {
    _open = true;
    Timer.run(() {
      if (!_open) return;
      _out.add(
        'Demo session: nothing here touches a real router.\r\n'
        '$_prompt',
      );
    });
  }

  @override
  void write(String text) {
    if (!_open) return;
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '\r' || ch == '\n') {
        _run(_line.toString().trim());
        _line.clear();
      } else if (rune == 3) {
        _line.clear();
        _out.add('^C\r\n$_prompt');
      } else if (rune == 0x7f) {
        final s = _line.toString();
        if (s.isEmpty) continue;
        _line
          ..clear()
          ..write(s.substring(0, s.length - 1));
        _out.add('\b \b');
      } else if (rune >= 0x20) {
        _line.write(ch);
        _out.add(ch);
      }
    }
  }

  void _run(String cmd) {
    final reply = cmd.isEmpty
        ? ''
        : _canned[cmd] ?? 'Demo only, not run: $cmd\r\n';
    _out.add('\r\n$reply$_prompt');
  }

  @override
  void resize(int cols, int rows) {}

  @override
  Future<void> close() async {
    _open = false;
  }
}
