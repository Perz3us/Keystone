// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_facts.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_router.dart';
import 'package:keystone/modules/system_backup_upgrade/readiness.dart';
import 'package:keystone/modules/system_backup_upgrade/widgets/preserved_backup_files_sheet.dart';
import 'package:keystone/modules/system_backup_upgrade/widgets/reboot_wait_sheet.dart';
import 'package:keystone/utils/os_platform_integration.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

String _mb(int bytes, int digits) => (bytes / mib).toStringAsFixed(digits);

typedef SaveFile =
    Future<SavedFile?> Function({
      required Uint8List bytes,
      required String fileName,
    });

typedef PickFile =
    Future<PlatformFile?> Function({
      FileType type,
      List<String>? allowedExtensions,
    });

class SystemBackupUpgradeScreen extends ConsumerStatefulWidget {
  const SystemBackupUpgradeScreen({
    super.key,
    this.probe = probeRouter,
    this.save = saveToDevice,
    this.pick = FilePicker.pickFile,
  });

  final RouterProbe probe;
  final SaveFile save;
  final PickFile pick;

  @override
  ConsumerState<SystemBackupUpgradeScreen> createState() =>
      _SystemBackupUpgradeScreenState();
}

class _SystemBackupUpgradeScreenState
    extends ConsumerState<SystemBackupUpgradeScreen> {
  BackupFacts? _facts;
  bool _busy = false;
  String? _status;
  double? _progress;
  bool _saved = false;
  bool _keep = true;
  bool _force = false;
  bool _flashing = false;
  List<ReadyItem>? _ready;
  String? _partition;
  Future<String?>? _help;

  AppLocalizations? get _l => AppLocalizations.of(context);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final facts = await BackupWriter.of(ref).facts();
      if (!mounted || facts == null) return;
      setState(() {
        _facts = facts;
      });
    } catch (_) {
      return;
    }
  }

  RouterTarget? get _target {
    final session = ref.read(sessionProvider).valueOrNull;
    if (session is SessionSignedIn) return session.router;
    final id = ref.read(activeRouterIdProvider);
    final routers = ref.read(routersProvider).valueOrNull;
    if (routers == null) return null;
    for (final r in routers.routers) {
      if (r.id == id) return r;
    }
    return routers.selected;
  }

  Uri get _own {
    final t = _target;
    return Uri(
      scheme: t?.https == true ? 'https' : 'http',
      host: t?.host ?? '192.168.1.1',
    );
  }

  void _say(String text) {
    if (mounted) ksSay(context, text);
  }

  void _work(String? status, [double? progress]) => setState(() {
    _busy = true;
    _status = status;
    _progress = progress;
  });

  void _idle() {
    if (mounted) {
      setState(() {
        _busy = false;
        _status = null;
        _progress = null;
      });
    }
  }

  Future<PlatformFile?> _pick(List<String> extensions) async {
    try {
      return await widget.pick(
        type: FileType.custom,
        allowedExtensions: extensions,
      );
    } catch (_) {
      return widget.pick(type: FileType.any);
    }
  }

  Future<Uint8List> _bytesOf(PlatformFile file) async {
    try {
      return await file.readAsBytes();
    } catch (_) {
      final path = file.path;
      if (path == null) rethrow;
      return File(path).readAsBytes();
    }
  }

  Future<void> _saveBackup() async {
    final writer = BackupWriter.of(ref);
    _work(_l?.stepMakeBackup ?? 'The router is making a backup…');
    try {
      final target = _target;
      var bytes = await writer.backup(target?.host);
      if (bytes == null && writer.reviewer) bytes = demoBackup();
      if (bytes == null || bytes.isEmpty) throw StateError('no backup');
      final ext = isArchive(bytes)
          ? 'tar.gz'
          : bytes.first == 0x7b
          ? 'json'
          : 'uci';
      final name =
          (target?.name?.isNotEmpty == true
                  ? target!.name!
                  : target?.host.isNotEmpty == true
                  ? target!.host
                  : 'openwrt')
              .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final result = await widget.save(
        bytes: bytes,
        fileName: 'backup-$name-$day.$ext',
      );
      if (!mounted) return;
      if (result == null) {
        _say(
          _l?.backupSaveError ?? "Couldn't save the backup file on this phone.",
        );
        return;
      }
      setState(() => _saved = true);
      _say(_l?.backupSaved ?? 'Backup saved to your phone.');
      await showBackupSavedDialog(context, result);
    } catch (_) {
      _say('Backup Generation Failed');
    } finally {
      _idle();
    }
  }

  Future<void> _restore() async {
    final file = await _pick(const ['gz', 'tgz', 'tar']);
    if (file == null || !mounted) return;
    final lower = file.name.toLowerCase();
    if (!['.tar.gz', '.tgz', '.tar', '.gz'].any(lower.endsWith)) {
      _say(_l?.backupWrongType ?? 'Not a backup file');
      return;
    }
    Uint8List bytes;
    try {
      bytes = await _bytesOf(file);
    } catch (_) {
      _say(_l?.backupReadError ?? "Couldn't read the file");
      return;
    }
    if (bytes.isEmpty) {
      _say('Archive Upload Failed');
      return;
    }
    if (!isArchive(bytes)) {
      _say(
        _l?.backupDamaged ??
            'The backup file is damaged or not a router backup',
      );
      return;
    }
    if (!mounted) return;
    final yes = await ksConfirm(
      context,
      title: 'Restore this backup?',
      body:
          "The router's current settings are replaced with the ones in "
          '${file.name}.',
      action: 'Restore',
      danger: true,
    );
    if (!yes || !mounted) return;
    final writer = BackupWriter.of(ref);
    _work(_l?.stepSendBackup ?? 'Sending the backup to the router…', 0);
    bool restored;
    try {
      await writer.send(
        backupPath,
        bytes,
        progress: (p) => mounted ? setState(() => _progress = p) : null,
      );
      if (!mounted) return;
      _work(_l?.stepRestore ?? 'Restoring settings…');
      restored = await writer.restore();
    } catch (_) {
      _idle();
      _say('Archive Upload Failed');
      return;
    }
    _idle();
    if (!mounted) return;
    if (!restored) {
      _say(
        _l?.backupRestoreError ?? "The router couldn't restore this backup.",
      );
      return;
    }
    if (writer.reviewer) {
      _say('This is a demo router, nothing was changed.');
      return;
    }
    unawaited(buzz(Buzz.medium));
    _say(_l?.backupRestored ?? 'Settings restored from the backup.');
    final restart = await ksConfirm(
      context,
      title: 'Settings restored. Restart now?',
      body: 'A restart makes sure everything picks up the restored settings.',
      action: 'Restart',
    );
    if (!restart || !mounted) return;
    await writer.reboot();
    if (!writer.reviewer) await _waitForRouter(reset: false);
  }

  Future<void> _showKept() async {
    final writer = BackupWriter.of(ref);
    _work(_l?.stepListKept ?? 'Reading the list of kept files…');
    (String, String) lists;
    try {
      lists = await writer.keepAndConf();
    } catch (_) {
      lists = ('', '');
    }
    _idle();
    if (!mounted) return;
    await PreservedBackupFilesSheet.show(
      context,
      keep: lists.$1,
      conf: lists.$2,
      writer: writer,
    );
  }

  Future<void> _buildReady({
    required String? name,
    required int? size,
    required ImageCheck check,
    required BackupWriter writer,
  }) async {
    final facts = _facts;
    if (facts == null) return;
    String? help;
    try {
      help = await (_help ??= writer.help());
    } catch (_) {
      help = null;
    }
    if (!mounted) return;
    setState(() {
      _ready = readiness(
        now: DateTime.now(),
        readAt: facts.readAt,
        partial: facts.partial,
        imageName: name,
        imageSize: size,
        check: check,
        tmpFree: facts.tmpFree,
        sysupgrade: facts.sysupgrade,
        backupSaved: _saved,
        keep: _keep,
        force: _force,
        board: facts.board,
        boardVerified: facts.boardVerified,
        help: help,
      );
    });
  }

  Future<bool> _flashSheet({
    required String title,
    required String intro,
    String? warning,
    bool needsForce = false,
    required List<(String, String)> rows,
  }) async {
    final ok = await ksSheet<bool>(
      context,
      (c) => StatefulBuilder(
        builder: (c, set) {
          final ks = c.ks;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: KeystoneType.sheetTitle(ks.tx)),
              const SizedBox(height: 6),
              Text(intro, style: KeystoneType.body(ks.tx2)),
              if (warning != null) KsBanner(warning),
              const SizedBox(height: 12),
              for (final (label, value) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 110,
                        child: Text(
                          label,
                          style: KeystoneType.secondary(ks.mu),
                        ),
                      ),
                      Expanded(
                        child: Text(value, style: KeystoneType.body(ks.tx)),
                      ),
                    ],
                  ),
                ),
              KsSwitchRow(
                title: 'Keep my settings',
                subtitle: 'Wi-Fi, passwords and the rest carry over',
                value: _keep,
                onChanged: (v) {
                  setState(() => _keep = v);
                  set(() {});
                },
              ),
              KsSwitchRow(
                title: 'Skip the safety checks',
                subtitle: 'Only for an image you know fits this router',
                value: _force,
                onChanged: (v) {
                  setState(() => _force = v);
                  set(() {});
                },
              ),
              const SizedBox(height: 12),
              Text(
                "Keep the router plugged in and this screen open until it's done.",
                style: KeystoneType.secondary(ks.warnTx),
              ),
              if (needsForce && !_force) ...[
                const SizedBox(height: 8),
                Text(
                  'The router rejected this image. Turn on Skip the safety '
                  'checks to install it anyway.',
                  style: KeystoneType.secondary(ks.warnTx),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: needsForce && !_force
                      ? null
                      : () => Navigator.of(c).pop(true),
                  child: const Text('Install it'),
                ),
              ),
            ],
          );
        },
      ),
    );
    return ok == true;
  }

  Future<void> _flashFile() async {
    if (_flashing) return;
    final file = await _pick(const ['bin', 'gz', 'tgz', 'tar', 'img', 'trx']);
    if (file == null || !mounted) return;
    final lower = file.name.toLowerCase();
    if (!['.bin', '.img', '.img.gz', '.gz', '.trx'].any(lower.endsWith)) {
      _say(_l?.firmwareWrongType ?? 'Not a firmware image');
      return;
    }
    final failed = _l?.flashError ?? "Flashing didn't start";
    Uint8List bytes;
    try {
      bytes = await _bytesOf(file);
    } catch (_) {
      _say(failed);
      return;
    }
    if (bytes.isEmpty) {
      _say(failed);
      return;
    }
    final free = _facts?.tmpFree;
    if (free != null && bytes.length > free - 2 * mib) {
      unawaited(buzz(Buzz.heavy));
      _say('Insufficient /tmp space for upload');
      return;
    }
    _flashing = true;
    try {
      await _flashFileBytes(file.name, bytes, failed);
    } finally {
      _flashing = false;
    }
  }

  Future<void> _flashFileBytes(
    String name,
    Uint8List bytes,
    String failed,
  ) async {
    final writer = BackupWriter.of(ref);
    final size = _mb(bytes.length, 2);
    ImageCheck check;
    try {
      _work(_l?.stepSendFirmware(size) ?? 'Sending firmware ($size MB)…', 0);
      await writer.send(
        firmwarePath,
        bytes,
        progress: (p) => mounted ? setState(() => _progress = p) : null,
      );
      if (!mounted) return;
      _work(_l?.stepCheckImage ?? 'Checking the image fits this router…');
      check = await writer.checkImage(force: _force);
    } catch (_) {
      _idle();
      _say(failed);
      return;
    }
    await _buildReady(
      name: name,
      size: bytes.length,
      check: check,
      writer: writer,
    );
    _idle();
    unawaited(buzz(Buzz.heavy));
    if (!mounted) return;
    final passed = check.status == ImageStatus.passed;
    final flavor = _facts?.flavor ?? 'OpenWrt';
    final go = await _flashSheet(
      title: 'Install this firmware?',
      intro: passed
          ? 'The router checked the image: it fits this $flavor router.'
          : "The router couldn't confirm this image fits. Check it is made "
                'for this router before going on.',
      warning: passed ? null : 'Not checked by the router',
      needsForce: check.status == ImageStatus.failed,
      rows: [('File', name), ('Size', '$size MB'), ('Firmware', flavor)],
    );
    if (!mounted) return;
    if (!go) {
      writer.remove(firmwarePath).ignore();
      return;
    }
    _work(_l?.stepFlash ?? 'Flashing the firmware…');
    try {
      await writer.flash(keep: _keep, force: _force);
    } catch (e) {
      final text = '$e'.toLowerCase();
      if (!text.contains('socket') && !text.contains('connection')) {
        _idle();
        _say(failed);
        return;
      }
    }
    _idle();
    await _started(writer);
  }

  Future<void> _started(BackupWriter writer) async {
    if (writer.reviewer) {
      _say('This is a demo router, nothing was changed.');
      return;
    }
    _say(_l?.flashStarted ?? 'Flashing started. The router is restarting.');
    if (!writer.reviewer) await _waitForRouter(reset: false);
  }

  Future<void> _factoryReset() async {
    unawaited(buzz(Buzz.heavy));
    final yes = await ksConfirm(
      context,
      title: 'Reset to factory settings?',
      body:
          'Every setting, added software and password is erased. The router '
          'restarts as new, and you sign in with its default password.',
      action: 'Reset',
      danger: true,
    );
    if (!yes || !mounted) return;
    final writer = BackupWriter.of(ref);
    _work(_l?.stepReset ?? 'Resetting the router…');
    bool started;
    try {
      started = await writer.factoryReset();
    } catch (_) {
      started = false;
    }
    _idle();
    if (!mounted) return;
    if (!started) {
      _say(_l?.resetError ?? "The router didn't start the reset.");
      return;
    }
    if (writer.reviewer) {
      _say('This is a demo router, nothing was changed.');
      return;
    }
    _say(_l?.resetStarted ?? 'Reset started. The router is restarting.');
    if (!writer.reviewer) await _waitForRouter(reset: true);
  }

  Future<void> _waitForRouter({required bool reset}) async {
    if (!mounted) return;
    await RebootWaitSheet.show(
      context,
      reset: reset,
      own: _own,
      probe: widget.probe,
    );
    if (!mounted) return;
    if (reset) {
      final nav = Navigator.of(context);
      final session = ref.read(sessionProvider.notifier);
      try {
        await session.signOut();
      } catch (_) {
        return;
      } finally {
        nav.popUntil((r) => r.isFirst);
      }
    } else {
      unawaited(Navigator.of(context).maybePop());
    }
  }

  Future<void> _pickPartition(List<Partition> parts) async {
    final picked = await ksSheet<String>(
      context,
      (c) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Copy a flash partition',
            style: KeystoneType.sheetTitle(c.ks.tx),
          ),
          const SizedBox(height: 8),
          for (final p in parts)
            KsRow(
              leading: const Icon(LucideIcons.hardDrive),
              title: p.label,
              onTap: () => Navigator.of(c).pop(p.device),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    _partition = picked;
    await _copyPartition();
  }

  Future<void> _copyPartition() async {
    final facts = _facts;
    final part = facts?.partitions
        .where((p) => p.device == _partition)
        .firstOrNull;
    if (part == null) return;
    final writer = BackupWriter.of(ref);
    final dev = part.device;
    _work(_l?.stepReadPartition(dev) ?? 'Reading partition $dev…', 0);
    try {
      final bytes = await writer.readPartition(
        part,
        progress: (read) {
          if (!mounted) return;
          final total = part.size;
          setState(() {
            _status = total == null
                ? 'Dumping $dev (${shortSize(read)})...'
                : 'Dumping $dev (${shortSize(read)} / ${shortSize(total)})...';
            _progress = total == null || total == 0
                ? null
                : (read / total).clamp(0.0, 1.0);
          });
        },
      );
      if (bytes == null || bytes.isEmpty) throw StateError('empty partition');
      if (writer.reviewer) {
        _say(_l?.partitionSaved ?? 'Partition image saved.');
        return;
      }
      final result = await widget.save(bytes: bytes, fileName: '$dev.bin');
      if (!mounted) return;
      if (result == null) {
        _say(
          _l?.partitionSaveError ??
              "Couldn't save the partition image on this phone.",
        );
        return;
      }
      unawaited(buzz(Buzz.medium));
      _say(_l?.partitionSaved ?? 'Partition image saved.');
      await showBackupSavedDialog(context, result);
    } catch (_) {
      _say("Couldn't save the partition copy");
    } finally {
      _idle();
    }
  }

  Color _dot(KeystoneColors ks, Severity s) => switch (s) {
    Severity.blocking => ks.bad,
    Severity.warning => ks.warn,
    Severity.info => ks.ok,
    Severity.unknown => ks.mu,
  };

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final facts = _facts;
    final busy = _busy;
    final model = facts?.model;
    final firmware = facts?.firmware ?? 'OpenWrt Linux';
    final free = facts?.tmpFree;
    final tmp = free == null
        ? ''
        : ' · ${(free / mib).toStringAsFixed(1)} MB free';
    final ready = _ready;
    final parts = facts?.partitions ?? const <Partition>[];
    return Stack(
      children: [
        KsPage(
          title: 'Backup and firmware',
          subtitle: model == null ? firmware : '$model · $firmware',
          children: [
            const KsSection('Backup'),
            KsRow(
              leading: const Icon(LucideIcons.download),
              title: 'Save a backup',
              subtitle: _saved
                  ? 'Saved this time. Keep it somewhere safe.'
                  : 'Your settings as a file on this phone',
              onTap: busy ? null : _saveBackup,
            ),
            KsRow(
              leading: const Icon(LucideIcons.rotateCcw),
              title: 'Restore a backup',
              subtitle: 'Put saved settings back; the router restarts',
              onTap: busy ? null : _restore,
            ),
            KsRow(
              leading: const Icon(LucideIcons.listChecks),
              title: 'What a backup keeps',
              subtitle: 'The files and settings it includes',
              onTap: busy ? null : _showKept,
            ),
            const KsSection('Firmware'),
            KsRow(
              leading: const Icon(LucideIcons.hardDriveUpload),
              title: 'Install firmware from a file',
              subtitle: 'A .bin or .itb file$tmp',
              onTap: busy ? null : _flashFile,
            ),
            KsSwitchRow(
              leading: const Icon(LucideIcons.slidersHorizontal),
              title: 'Keep my settings',
              subtitle: _keep
                  ? 'Wi-Fi, passwords and the rest carry over'
                  : 'The router starts fresh, like new',
              value: _keep,
              onChanged: busy ? null : (v) => setState(() => _keep = v),
            ),
            if (ready != null && ready.isNotEmpty) ...[
              const KsSection('Before you install'),
              for (final item in ready)
                KsRow(
                  leading: KsDot(_dot(ks, item.severity)),
                  title: item.title,
                  subtitle: item.description,
                  chevron: false,
                ),
            ],
            const KsSection('Start over'),
            KsRow(
              leading: Icon(LucideIcons.eraser, color: ks.bad),
              title: 'Reset to factory settings',
              subtitle: 'Erases every setting; the router restarts as new',
              danger: true,
              chevron: false,
              onTap: busy ? null : _factoryReset,
            ),
            const KsSection('For experts'),
            KsSwitchRow(
              leading: const Icon(LucideIcons.shieldOff),
              title: 'Skip safety checks',
              subtitle:
                  'Only for an image you know fits. A wrong one can leave the '
                  'router unable to start.',
              value: _force,
              onChanged: busy ? null : (v) => setState(() => _force = v),
            ),
            if (parts.isNotEmpty)
              KsRow(
                leading: const Icon(LucideIcons.save),
                title: 'Copy a flash partition',
                subtitle: 'A raw copy on this phone, for recovery',
                onTap: busy ? null : () => _pickPartition(parts),
              ),
          ],
        ),
        if (busy)
          Positioned.fill(
            child: ColoredBox(
              color: ks.bg.withValues(alpha: 0.85),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(value: _progress),
                      const SizedBox(height: 16),
                      Text(
                        _progress != null
                            ? '${(_progress! * 100).truncate()}% sent'
                            : _status ?? 'Working…',
                        textAlign: TextAlign.center,
                        style: KeystoneType.bodyStrong(ks.tx),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        "Keep this screen open and don't unplug the router.",
                        textAlign: TextAlign.center,
                        style: KeystoneType.secondary(ks.mu),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
