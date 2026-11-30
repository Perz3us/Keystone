// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_facts.dart';
import 'package:keystone/modules/system_backup_upgrade/readiness.dart';

const firmwarePath = '/tmp/firmware.bin';
const backupPath = '/tmp/backup.tar.gz';
const confPath = '/etc/sysupgrade.conf';
const _appBackup = '/tmp/app_backup.tar.gz';
const _tarList =
    'etc/config etc/passwd etc/shadow etc/dropbear etc/uhttpd '
    'etc/dnsmasq.conf etc/sysupgrade.conf etc/uci-defaults';
const _piece = 32768;

Uint8List demoBackup() =>
    Uint8List.fromList([for (var i = 0; i < 512; i++) (i * 7) % 256]);

Uint8List? decodeOutput(String? text) {
  if (text == null) return null;
  final clean = text.replaceAll(RegExp(r'[\n\r ]'), '');
  if (clean.isEmpty) return null;
  if (clean.length.isEven && RegExp(r'^[0-9a-f]+$').hasMatch(clean)) {
    return Uint8List.fromList([
      for (var i = 0; i < clean.length; i += 2)
        int.parse(clean.substring(i, i + 2), radix: 16),
    ]);
  }
  try {
    final bytes = base64Decode(clean);
    if (bytes.isNotEmpty) return bytes;
  } on FormatException {
    return null;
  }
  return null;
}

bool _dropped(CoreError e) =>
    e.kind == CoreErrorKind.unreachable ||
    e.kind == CoreErrorKind.timeout ||
    e.kind == CoreErrorKind.sessionLost;

bool _refused(CoreError e) =>
    e.kind == CoreErrorKind.denied ||
    e.kind == CoreErrorKind.methodMissing ||
    e.kind == CoreErrorKind.notFound ||
    e.kind == CoreErrorKind.ubus;

class BackupRouter {
  BackupRouter(this.ubus, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Ubus ubus;
  final DateTime Function() _clock;

  Future<Json> _run(String command, List<String> params, {Duration? timeout}) =>
      ubus.call('file', 'exec', {
        'command': command,
        'params': params,
      }, timeout: timeout);

  Future<Json?> _exec(
    String command,
    List<String> params, {
    Duration? timeout,
  }) async {
    try {
      return await _run(command, params, timeout: timeout);
    } on CoreError {
      return null;
    }
  }

  Future<bool> _ok(String command, List<String> params) async =>
      readInt((await _exec(command, params))?['code']) == 0;

  Future<String?> _stdout(String command, List<String> params) async {
    final reply = await _exec(command, params);
    if (reply == null || readInt(reply['code']) != 0) return null;
    final out = readString(reply['stdout'])?.trim();
    return out == null || out.isEmpty ? null : out;
  }

  Future<String?> _sh(String script) => _stdout('/bin/sh', ['-c', script]);

  Future<void> remove(String path) async {
    try {
      await ubus.call('file', 'remove', {'path': path});
    } on CoreError {
      await _exec('/bin/rm', ['-f', path]);
    }
  }

  Future<Uint8List?> makeBackup(String? host) async {
    if (!await _ok('/sbin/sysupgrade', ['-b', _appBackup])) {
      await _exec('/bin/sh', [
        '-c',
        'sysupgrade -b $_appBackup 2>/dev/null || tar -czf $_appBackup -C / '
            '$_tarList 2>/dev/null',
      ]);
    }
    final file = await readBytes(_appBackup);
    remove(_appBackup).ignore();
    if (file != null && isArchive(file)) return file;

    final stream = decodeOutput(
      await _sh(
        'out=\$(sysupgrade -b - 2>/dev/null | base64); '
        '[ -n "\$out" ] || { sysupgrade -b /tmp/b.tgz >/dev/null 2>&1 && '
        'out=\$(base64 /tmp/b.tgz); rm -f /tmp/b.tgz; }; '
        '[ -n "\$out" ] || out=\$(tar -czf - -C / $_tarList 2>/dev/null | '
        'base64); echo "\$out"',
      ),
    );
    if (stream != null && isArchive(stream)) return stream;

    final uci = await _stdout('/sbin/uci', ['export']);
    if (uci != null) return Uint8List.fromList(utf8.encode(uci));

    final configs = <String, Object?>{};
    for (final name in const [
      'dhcp',
      'dropbear',
      'firewall',
      'luci',
      'network',
      'system',
      'uhttpd',
      'wireless',
    ]) {
      try {
        final values = readMap(
          (await ubus.call('uci', 'get', {'config': name}))['values'],
        );
        if (values != null) configs[name] = values;
      } on CoreError {
        continue;
      }
    }
    if (configs.isEmpty) return null;
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'type': 'openwrt_uci_backup',
          'timestamp': _clock().toIso8601String(),
          'router': host ?? 'unknown',
          'configs': configs,
        }),
      ),
    );
  }

  Future<String> keepList() async =>
      await _stdout('/sbin/sysupgrade', ['--list-backup']) ??
      await _sh('sysupgrade -l') ??
      '';

  Future<String?> _fileRead(Json params) async {
    try {
      return readString((await ubus.call('file', 'read', params))['data']);
    } on CoreError {
      return null;
    }
  }

  Future<String> confText() async =>
      await _fileRead({'path': confPath}) ??
      await _stdout('/bin/cat', [confPath]) ??
      '';

  Future<void> send(
    String path,
    Uint8List bytes, {
    void Function(double sent)? progress,
  }) async {
    await remove(path);
    final data = base64Encode(bytes);
    var sent = 0;
    try {
      while (sent < data.length) {
        final end = (sent + 24000).clamp(0, data.length);
        await ubus.call('file', 'write', {
          'path': path,
          'data': data.substring(sent, end),
          'base64': true,
          if (sent > 0) 'append': true,
        });
        sent = end;
        progress?.call(sent / data.length);
      }
      if (data.isEmpty) progress?.call(1);
      return;
    } on CoreError catch (e) {
      if (sent > 0 || !_refused(e)) rethrow;
    }
    final b64 = '$path.b64';
    await _run('/bin/sh', ['-c', 'rm -f $b64 $path']);
    while (sent < data.length) {
      final end = (sent + 8000).clamp(0, data.length);
      final reply = await _run('/bin/sh', [
        '-c',
        'echo -n "${data.substring(sent, end)}" >> $b64',
      ]);
      if (readInt(reply['code']) != 0) throw CoreError.badReply();
      sent = end;
      progress?.call(sent / data.length);
    }
    final reply = await _run('/bin/sh', [
      '-c',
      'base64 -d $b64 > $path 2>/dev/null || openssl base64 -d -in $b64 '
          '-out $path 2>/dev/null || uudecode -o $path $b64 2>/dev/null && '
          'rm -f $b64',
    ]);
    if (readInt(reply['code']) != 0) throw CoreError.badReply();
  }

  Future<bool> restore([String file = backupPath]) async {
    final restored =
        await _ok('/sbin/sysupgrade', ['--restore-backup', file]) ||
        await _ok('/sbin/sysupgrade', ['-r', file]) ||
        await _ok('/bin/tar', ['-xzf', file, '-C', '/']);
    await _exec('/bin/sh', [
      '-c',
      '/sbin/reload_config 2>/dev/null || /etc/init.d/luci reload '
          '2>/dev/null || true',
    ]);
    return restored;
  }

  Future<bool> writeConf(String content) async {
    try {
      await ubus.call('file', 'write', {
        'path': confPath,
        'data': '$content\n',
      });
      return true;
    } on CoreError catch (e) {
      if (!_refused(e)) rethrow;
    }
    final reply = await _run('/bin/sh', [
      '-c',
      "cat << 'EOF' > $confPath\n$content\nEOF",
    ]);
    return readInt(reply['code']) == 0;
  }

  Future<Json?> _validate() async {
    try {
      return await ubus.call('system', 'validate_firmware_image', {
        'path': firmwarePath,
      });
    } on CoreError {
      return null;
    }
  }

  Future<ImageCheck> checkImage({required bool force}) async {
    final reply = await _validate();
    final valid = reply?['valid'];
    if (valid is bool) {
      return valid
          ? ImageCheck(ImageStatus.passed, jsonEncode(reply))
          : ImageCheck(
              ImageStatus.failed,
              jsonEncode(reply),
              forceApplied: force && reply!['forceable'] == true,
            );
    }
    for (final flag in const ['--test', '-T']) {
      final reply = await _exec('/sbin/sysupgrade', [flag, firmwarePath]);
      final code = readInt(reply?['code']);
      if (code == null) continue;
      final output = [
        readString(reply!['stdout'])?.trim() ?? '',
        readString(reply['stderr'])?.trim() ?? '',
      ].where((s) => s.isNotEmpty).join('\n');
      if (code == 0) {
        return ImageCheck(
          ImageStatus.passed,
          output.isEmpty ? 'Verification passed (code 0)' : output,
        );
      }
      return ImageCheck(
        ImageStatus.failed,
        output.isEmpty ? 'sysupgrade test failed (code $code)' : output,
        forceApplied: force,
      );
    }
    return const ImageCheck(
      ImageStatus.inconclusive,
      'Image validation could not be executed on router',
    );
  }

  Future<bool> flash({required bool keep, required bool force}) async {
    final args = [if (force) '--force', keep ? '-k' : '-n', firmwarePath];
    try {
      if (readInt((await _run('/sbin/sysupgrade', args))['code']) == 0) {
        return true;
      }
    } on CoreError catch (e) {
      if (_dropped(e)) return true;
    }
    try {
      await ubus.call('rpc-sys', 'upgrade_start', {'keep': keep});
      return true;
    } on CoreError catch (e) {
      if (_dropped(e)) return true;
    }
    try {
      final reply = await _run('/bin/sh', [
        '-c',
        '/sbin/sysupgrade ${args.join(' ')}',
      ]);
      return readInt(reply['code']) == 0;
    } on CoreError catch (e) {
      return _dropped(e);
    }
  }

  Future<bool> command(String command, List<String> params) async {
    for (final (cmd, args) in [
      (command, params),
      (
        '/bin/sh',
        [
          '-c',
          [command, ...params].join(' '),
        ],
      ),
    ]) {
      try {
        if (readInt((await _run(cmd, args))['code']) == 0) return true;
      } on CoreError catch (e) {
        if (_dropped(e)) return true;
      }
    }
    return false;
  }

  Future<String?> help() async {
    final reply = await _exec('/sbin/sysupgrade', ['--help']);
    if (reply == null) return null;
    final text = [
      readString(reply['stdout']) ?? '',
      readString(reply['stderr']) ?? '',
    ].join('\n').trim();
    return text.isEmpty ? null : text;
  }

  String _dd(String dev, int i) {
    final base = 'dd if="$dev" bs=2048 skip=${i * 16} count=16 2>/dev/null';
    return "$base | base64 2>/dev/null || $base | "
        "hexdump -v -e '1/1 \"%02x\"' 2>/dev/null";
  }

  Future<Uint8List?> _pieces(
    String dev,
    int? expected,
    void Function(int read)? progress,
  ) async {
    final out = BytesBuilder(copy: false);
    var empty = 0;
    for (var i = 0; i < 4096; i++) {
      final piece = decodeOutput(await _sh(_dd(dev, i)));
      if (piece == null || piece.isEmpty) {
        if (++empty == 2) break;
        continue;
      }
      empty = 0;
      out.add(piece);
      progress?.call(out.length);
      if (expected != null && out.length >= expected) break;
      if (piece.length < _piece) break;
    }
    return out.isEmpty ? null : out.takeBytes();
  }

  Future<Uint8List?> readPartition(
    Partition part, {
    void Function(int read)? progress,
  }) async {
    final n = part.device.replaceFirst('mtd', '');
    for (final dev in ['/dev/mtdblock$n', part.path]) {
      final bytes = await _pieces(dev, part.size, progress);
      if (bytes != null) return bytes;
    }
    final tmp = '/tmp/${part.device}.bin';
    await _exec('/bin/sh', [
      '-c',
      'dd if=/dev/mtdblock$n of=$tmp 2>/dev/null || dd if=${part.path} '
          'of=$tmp 2>/dev/null || cat ${part.path} > $tmp',
    ]);
    final bytes = await readBytes(tmp);
    remove(tmp).ignore();
    return bytes;
  }

  Future<Uint8List?> readBytes(String path) async {
    final read = decodeOutput(await _fileRead({'path': path, 'base64': true}));
    if (read != null) return read;
    final whole = decodeOutput(await _stdout('/usr/bin/base64', [path]));
    if (whole != null) return whole;
    final size = int.tryParse(await _sh('wc -c < $path') ?? '');
    if (size != null && size > 0) {
      final bytes = await _pieces(path, size, null);
      if (bytes != null) return bytes;
    }
    return decodeOutput(
      await _sh(
        "hexdump -v -e '1/1 \"%02x\"' $path 2>/dev/null || "
        'od -An -tx1 -v $path',
      ),
    );
  }
}

const _reviewerDelay = Duration(milliseconds: 300);

class BackupWriter {
  BackupWriter(
    this.session,
    this.source,
    this.queue,
    this.reviewer, {
    Ubus? ubus,
  }) : _ubus = ubus;

  factory BackupWriter.of(WidgetRef ref) => BackupWriter(
    ref.read(activeSessionProvider),
    ref.read(sourceProvider),
    ref.read(writeQueueProvider),
    ref.read(reviewerProvider),
  );

  final Session? session;
  final RouterSource source;
  final WriteQueue queue;
  final bool reviewer;
  final Ubus? _ubus;

  Ubus? get _bus {
    final bus = _ubus;
    if (bus != null) return bus;
    final s = session;
    return s == null ? null : SessionUbus(s);
  }

  bool get connected => reviewer || _bus != null;

  BackupRouter get router {
    final bus = _bus;
    if (bus == null) throw CoreError.sessionLost();
    return BackupRouter(bus);
  }

  Future<void> _pause() => Future<void>.delayed(_reviewerDelay);

  Future<BackupFacts?> facts() async {
    if (reviewer) {
      final reply = await source.module('backup');
      return demoFacts(reply.data?.status ?? const {}, DateTime.now());
    }
    final bus = _bus;
    return bus == null ? null : FactsReader(bus).read();
  }

  Future<Uint8List?> backup(String? host) async {
    if (reviewer) return demoBackup();
    return router.makeBackup(host);
  }

  Future<(String, String)> keepAndConf() async {
    if (reviewer) {
      return ('/etc/config/\n/etc/passwd\n/etc/shadow\n/etc/dropbear/', '');
    }
    final r = router;
    final both = await Future.wait([r.keepList(), r.confText()]);
    return (both[0], both[1]);
  }

  Future<String> keepList() async =>
      reviewer ? (await keepAndConf()).$1 : router.keepList();

  Future<bool> saveConf(String content) async {
    if (reviewer) {
      await _pause();
      return true;
    }
    final r = router;
    return queue.run(() => r.writeConf(content));
  }

  Future<void> send(
    String path,
    Uint8List bytes, {
    void Function(double sent)? progress,
  }) async {
    if (reviewer) {
      await _pause();
      progress?.call(1);
      return;
    }
    final r = router;
    await queue.run(() => r.send(path, bytes, progress: progress));
  }

  Future<void> remove(String path) async {
    if (reviewer) return;
    await router.remove(path);
  }

  Future<bool> restore() async {
    if (reviewer) {
      await _pause();
      return true;
    }
    final r = router;
    return queue.run(r.restore);
  }

  Future<ImageCheck> checkImage({required bool force}) async {
    if (reviewer) {
      await _pause();
      return const ImageCheck(
        ImageStatus.passed,
        'Verification passed (code 0)',
      );
    }
    final bus = _bus;
    if (bus == null) {
      return const ImageCheck(
        ImageStatus.inconclusive,
        'Router connection unavailable',
      );
    }
    return BackupRouter(bus).checkImage(force: force);
  }

  Future<bool> flash({required bool keep, required bool force}) async {
    if (reviewer) {
      await _pause();
      return true;
    }
    final r = router;
    final pinned = session;
    return queue.run(() async {
      pinned?.pinSession();
      try {
        return await r.flash(keep: keep, force: force);
      } finally {
        pinned?.unpinSession();
      }
    });
  }

  Future<bool> factoryReset() =>
      _command('/sbin/firstboot', const ['-r', '-y']);

  Future<bool> reboot() => _command('/sbin/reboot', const []);

  Future<bool> _command(String command, List<String> params) async {
    if (reviewer) {
      await _pause();
      return true;
    }
    final r = router;
    return queue.run(() => r.command(command, params));
  }

  Future<String?> help() async => reviewer ? null : router.help();

  Future<Uint8List?> readPartition(
    Partition part, {
    void Function(int read)? progress,
  }) async {
    if (reviewer) {
      await _pause();
      return demoBackup();
    }
    final s = session;
    if (s != null) {
      final n = part.device.replaceFirst('mtd', '');
      Uint8List? bytes;
      try {
        bytes = await s.download('/dev/mtdblock$n');
      } on CoreError {
        bytes = null;
      }
      if (bytes != null) {
        progress?.call(bytes.length);
        return bytes;
      }
    }
    return router.readPartition(part, progress: progress);
  }
}
