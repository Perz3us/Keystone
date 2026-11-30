// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async' show unawaited;
import 'dart:io' show Platform, File, Directory, Process;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum Buzz { light, medium, heavy, tick }

class SavedFile {
  const SavedFile({
    required this.path,
    required this.inDownloads,
    required this.where,
  });

  final String path;
  final bool inDownloads;
  final String where;
}

const _iosFilesSpot = 'Files app (On My iPhone / iPad)';
const _tempSpot = 'Temporary storage';

bool _outsideAppFolders(String path) {
  if (Platform.isIOS) return true;
  final lower = path.toLowerCase();
  const private = ['/android/data/', '/data/user/', 'com.perz3us.keystone'];
  return !private.any(lower.contains);
}

Directory? _dirIfPresent(String? path) {
  if (path == null || path.isEmpty) return null;
  final dir = Directory(path);
  return dir.existsSync() ? dir : null;
}

Future<Directory> _ensured(Future<Directory> pending) async {
  final dir = await pending;
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir;
}

Future<Directory?> _otherDownloads() async {
  if (Platform.isAndroid) {
    final primary = Directory('/storage/emulated/0/Download');
    if (!primary.existsSync()) {
      try {
        primary.createSync(recursive: true);
      } catch (_) {}
    }
    final found =
        _dirIfPresent(primary.path) ?? _dirIfPresent('/sdcard/Download');
    if (found != null) return found;
  }
  try {
    final dir = await getDownloadsDirectory();
    if (dir != null) return dir;
  } catch (_) {}
  final unixLike = Platform.isLinux || Platform.isMacOS;
  if (!unixLike && !Platform.isWindows) return null;
  final home = Platform.environment[unixLike ? 'HOME' : 'USERPROFILE'] ?? '';
  if (home.isEmpty) return null;
  return _dirIfPresent(unixLike ? '$home/Downloads' : '$home\\Downloads');
}

Future<Directory?> _downloadsFolder() async {
  Directory? dir = Directory('/storage/emulated/0/Download');
  if (!dir.existsSync()) {
    try {
      dir.createSync(recursive: true);
    } catch (_) {
      dir = await _otherDownloads();
    }
  }
  return dir != null && dir.existsSync() ? dir : null;
}

Future<void> _tellMediaScanner(String path) async {
  if (!Platform.isAndroid) return;
  try {
    await Process.run('am', [
      'broadcast',
      '-a',
      'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
      '-d',
      'file://$path',
    ]);
  } catch (_) {}
}

class _SaveSpot {
  const _SaveSpot(this.label, this.locate, this.isPublic);

  final String label;
  final Future<Directory?> Function() locate;
  final bool Function(String path) isPublic;
}

bool _alwaysPrivate(String _) => false;

List<_SaveSpot> _saveSpots() {
  final temp = _SaveSpot(
    _tempSpot,
    () => _ensured(getTemporaryDirectory()),
    _alwaysPrivate,
  );
  if (Platform.isIOS) {
    return [
      _SaveSpot(
        _iosFilesSpot,
        () => _ensured(getApplicationDocumentsDirectory()),
        (_) => true,
      ),
      temp,
    ];
  }
  return [
    const _SaveSpot('Downloads folder', _downloadsFolder, _outsideAppFolders),
    _SaveSpot('External app storage', () async {
      final dir = await getExternalStorageDirectory();
      return dir == null ? null : _ensured(Future.value(dir));
    }, _outsideAppFolders),
    _SaveSpot(
      'App storage (private)',
      () => _ensured(getApplicationDocumentsDirectory()),
      _alwaysPrivate,
    ),
    temp,
  ];
}

String _readableSize(int bytes) {
  if (bytes <= 0) return '0 MB';
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var i = 0;
  while (value >= 1024 && i < units.length - 1) {
    value /= 1024;
    i++;
  }
  return '${value.toStringAsFixed(i == 2 ? 2 : 1)} ${units[i]}';
}

Future<void> buzz(Buzz kind) async {
  if (kIsWeb) return;
  try {
    switch (kind) {
      case Buzz.light:
        await HapticFeedback.lightImpact();
      case Buzz.medium:
        await HapticFeedback.mediumImpact();
      case Buzz.heavy:
        await HapticFeedback.heavyImpact();
      case Buzz.tick:
        await HapticFeedback.selectionClick();
    }
  } catch (_) {}
}

Future<SavedFile?> saveToDevice({
  required Uint8List bytes,
  required String fileName,
}) async {
  if (kIsWeb) return null;
  final spots = _saveSpots();
  for (var i = 0; i < spots.length; i++) {
    final spot = spots[i];
    try {
      final dir = await spot.locate();
      if (dir == null) continue;
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      if (i == 0 && !Platform.isIOS) await _tellMediaScanner(file.path);
      return SavedFile(
        path: file.path,
        inDownloads: spot.isPublic(file.path),
        where: spot.label,
      );
    } catch (_) {}
  }
  return null;
}

Future<void> showSavedFileDialog(
  BuildContext context,
  SavedFile saved, {
  String? title,
  String? pathLabel,
  IconData icon = LucideIcons.circleCheck,
  Color accent = Colors.teal,
}) async {
  if (!context.mounted) return;
  await buzz(Buzz.medium);
  if (!context.mounted) return;
  final words = AppLocalizations.of(context);
  var bytes = 0;
  try {
    final file = File(saved.path);
    if (file.existsSync()) bytes = file.lengthSync();
  } catch (_) {}
  await showDialog<void>(
    context: context,
    builder: (box) => _SavedDialog(
      saved: saved,
      size: _readableSize(bytes),
      title: title ?? words?.fileSaved ?? 'File saved',
      icon: icon,
      accent: accent,
      onCopy: () {
        Navigator.of(box).pop();
        unawaited(
          _copyToClipboard(
            context,
            saved.path,
            pathLabel ?? words?.filePath ?? 'File path',
          ),
        );
      },
    ),
  );
}

Future<void> showBackupSavedDialog(BuildContext context, SavedFile saved) {
  final words = AppLocalizations.of(context);
  return showSavedFileDialog(
    context,
    saved,
    title: words?.backupSavedTitle ?? 'Backup saved',
    pathLabel: words?.backupPath ?? 'Backup path',
  );
}

Future<void> _copyToClipboard(
  BuildContext context,
  String text,
  String label,
) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    await buzz(Buzz.light);
    if (context.mounted) ksSay(context, '$label copied.');
  } catch (_) {
    if (context.mounted) ksSay(context, '$label wasn’t copied.');
  }
}

Future<void> closeApp() async {
  if (kIsWeb) return;
  if (Platform.isAndroid) {
    try {
      await const MethodChannel(
        'com.perz3us.keystone/app_lifecycle',
      ).invokeMethod<void>('exitApp');
      return;
    } catch (_) {}
  }
  try {
    await SystemNavigator.pop();
  } catch (_) {}
}

BoxDecoration _panel(Color fill, Color edge, double radius) => BoxDecoration(
  color: fill,
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: edge),
);

class _SavedDialog extends StatelessWidget {
  const _SavedDialog({
    required this.saved,
    required this.size,
    required this.title,
    required this.icon,
    required this.accent,
    required this.onCopy,
  });

  final SavedFile saved;
  final String size;
  final String title;
  final IconData icon;
  final Color accent;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = AppLocalizations.of(context);
    return AlertDialog(
      actionsOverflowButtonSpacing: 8,
      actionsOverflowDirection: VerticalDirection.down,
      icon: Icon(icon, color: accent, size: 40),
      title: Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _FileSummary(saved: saved, size: size, accent: accent),
            const SizedBox(height: 12),
            Text(
              words?.savedTo ?? 'Saved to:',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: _panel(
                scheme.surfaceContainerHighest,
                scheme.outline.withValues(alpha: 0.2),
                10,
              ),
              child: SelectableText(
                saved.path,
                style: GoogleFonts.geistMono(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (Platform.isIOS) ...[
              const SizedBox(height: 8),
              _IosFilesHint(accent: accent),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words?.close ?? 'Close'),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: KeystoneColors.paper,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: onCopy,
          icon: const Icon(LucideIcons.copy, size: 16),
          label: Text(words?.copyPath ?? 'Copy path'),
        ),
      ],
    );
  }
}

class _FileSummary extends StatelessWidget {
  const _FileSummary({
    required this.saved,
    required this.size,
    required this.accent,
  });

  final SavedFile saved;
  final String size;
  final Color accent;

  String _placeLabel(AppLocalizations? words) {
    if (Platform.isIOS) return saved.where;
    final named = saved.inDownloads
        ? words?.whereDownloads
        : words?.whereAppFolder;
    return named ?? saved.where;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _panel(
        scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        scheme.outlineVariant.withValues(alpha: 0.5),
        12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.file, size: 20, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  saved.path.split(Platform.pathSeparator).last,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                words?.fileSize(size) ?? 'Size: $size',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: _panel(
                  accent.withValues(alpha: 0.15),
                  accent.withValues(alpha: 0.3),
                  6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      saved.inDownloads
                          ? LucideIcons.folderHeart
                          : LucideIcons.folder,
                      size: 11,
                      color: accent,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        _placeLabel(words),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: accent,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _IosFilesHint extends StatelessWidget {
  const _IosFilesHint({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: _panel(
        accent.withValues(alpha: 0.08),
        accent.withValues(alpha: 0.2),
        8,
      ),
      child: Row(
        children: [
          Icon(LucideIcons.info, size: 16, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Find it in the Files app: On My iPhone/iPad > Keystone.',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
