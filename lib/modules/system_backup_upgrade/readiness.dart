// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

const int mib = 1024 * 1024;

enum Severity { blocking, warning, info, unknown }

enum ImageStatus { passed, failed, inconclusive, unsupported }

class ImageCheck {
  const ImageCheck(this.status, this.output, {this.forceApplied = false});

  final ImageStatus status;
  final String output;
  final bool forceApplied;

  bool get acceptable => status != ImageStatus.failed || forceApplied;
}

class ReadyItem {
  const ReadyItem(this.title, this.description, this.severity);

  final String title;
  final String description;
  final Severity severity;
}

String readinessSize(int bytes) {
  if (bytes >= mib) return '${(bytes / mib).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
  return '$bytes B';
}

String shortSize(int bytes) => bytes >= mib && bytes % mib == 0
    ? '${bytes ~/ mib} MB'
    : readinessSize(bytes);

bool isArchive(Uint8List bytes) {
  if (bytes.length < 10) return false;
  if (bytes[0] == 0x1f && bytes[1] == 0x8b) {
    try {
      return GZipCodec().decode(bytes).isNotEmpty;
    } catch (_) {
      return false;
    }
  }
  return bytes.length >= 262 &&
      String.fromCharCodes(bytes.sublist(257, 262)) == 'ustar';
}

List<ReadyItem> readiness({
  required DateTime now,
  required DateTime readAt,
  required String? partial,
  required String? imageName,
  required int? imageSize,
  required ImageCheck? check,
  required int? tmpFree,
  required bool? sysupgrade,
  required bool backupSaved,
  required bool keep,
  required bool force,
  required String? board,
  required bool boardVerified,
  required String? help,
}) {
  final items = <ReadyItem>[];
  void add(String title, String description, Severity severity) =>
      items.add(ReadyItem(title, description, severity));

  if (now.difference(readAt) > const Duration(minutes: 5)) {
    add(
      'Router scan data is outdated',
      'The router information was collected more than 5 minutes ago. Scan '
          'again before flashing so the numbers and configuration are current.',
      Severity.warning,
    );
  }
  if (partial != null) {
    add(
      'Router scan was incomplete',
      'Some probes failed during router scan: '
          '${partial.isEmpty ? 'unknown reason' : partial}. The result may be '
          'wrong.',
      Severity.warning,
    );
  }
  if (imageName == null || imageSize == null) {
    add(
      'No firmware image selected',
      'Pick a sysupgrade image first.',
      Severity.blocking,
    );
  } else {
    add(
      'Firmware image selected',
      'Image selected: $imageName (${readinessSize(imageSize)})',
      Severity.info,
    );
  }
  switch (check?.status) {
    case null:
      add(
        'Image compatibility test not run',
        'sysupgrade -t has not been run. Be careful, the wrong image can stop '
            'the router from starting.',
        Severity.warning,
      );
    case ImageStatus.passed:
      add(
        'Image compatibility test passed',
        'sysupgrade -t reported a valid image (exit code 0).',
        Severity.info,
      );
    case ImageStatus.failed when force && check!.forceApplied:
      add(
        'Image check failed, but force is on',
        'sysupgrade -t indicated an incompatible or invalid image, but the '
            'force upgrade option (-F) is enabled. The wrong image can break '
            'the router for good.',
        Severity.warning,
      );
    case ImageStatus.failed:
      add(
        'Image compatibility test failed',
        "sysupgrade -t reported this image as incompatible or invalid. Don't "
            "flash it. Check that it's the right sysupgrade image for your "
            'router model and board.',
        Severity.blocking,
      );
    case ImageStatus.inconclusive:
      add(
        'Image check gave no clear answer',
        'sysupgrade -t was executed but the exit code could not be reliably '
            'obtained. The image may or may not be compatible. Only go on if '
            'you know it fits this router.',
        Severity.warning,
      );
    case ImageStatus.unsupported:
      add(
        'Image compatibility test not supported',
        "sysupgrade -t is not available on this router. Keystone can't check "
            'the image. Make sure it fits your router model and board.',
        Severity.warning,
      );
  }
  if (tmpFree == null) {
    add(
      '/tmp available space unknown',
      "Available space in /tmp (where the firmware image is stored before "
          "flashing) couldn't be read. Make sure there is enough room first.",
      Severity.warning,
    );
  } else if (imageSize != null) {
    if (tmpFree < imageSize + 2 * mib) {
      add(
        'Not enough room in /tmp for the image',
        'The image requires ${readinessSize(imageSize)} plus 2 MB headroom. '
            'Only ${readinessSize(tmpFree)} is available in /tmp. Free space '
            'or use a different router with more RAM.',
        Severity.blocking,
      );
    } else {
      add(
        '/tmp has sufficient space',
        '${readinessSize(tmpFree)} free, enough for this image '
            '(${readinessSize(imageSize)}).',
        Severity.info,
      );
    }
  }
  if (sysupgrade == null) {
    add(
      'sysupgrade availability unknown',
      'The router did not say whether sysupgrade is installed.',
      Severity.warning,
    );
  } else if (!sysupgrade) {
    add(
      'sysupgrade not available',
      'sysupgrade was not found on this router, so it cannot be flashed '
          'this way.',
      Severity.blocking,
    );
  }
  if (backupSaved) {
    add(
      'Configuration backup has been downloaded',
      'You saved a configuration backup earlier in this session. Keep it '
          'somewhere safe.',
      Severity.info,
    );
  } else {
    add(
      'No configuration backup generated',
      'No configuration backup was saved in this session. If the settings '
          'are lost after flashing, there is nothing to restore. Save a '
          'backup first.',
      Severity.warning,
    );
  }
  if (keep) {
    add(
      'Settings preservation enabled (-k)',
      'Network, Wi-Fi, and user configuration will be retained during '
          'upgrade. Note: preserved settings may not be fully compatible '
          'across major firmware releases or distribution changes.',
      Severity.info,
    );
  } else {
    add(
      'Settings preservation disabled (clean install)',
      'All configuration will be erased. The router will return to firmware '
          'defaults after flashing. Ensure you have a backup or can '
          'reconfigure the router manually.',
      Severity.warning,
    );
  }
  if (force) {
    add(
      'Force upgrade mode enabled (-F)',
      'Force skips the board check and the image check. The router may not '
          'start if the image is wrong. Use it only if you are sure the image '
          'fits.',
      Severity.warning,
    );
  }
  if (board == null) {
    add(
      'Router board identity unknown',
      "The router's board name could not be detected. This means "
          'compatibility between the selected image and the actual hardware '
          'cannot be verified.',
      Severity.warning,
    );
  } else {
    add(
      'Router board identified',
      'Board: $board (${boardVerified ? 'verified' : 'likely'})',
      Severity.info,
    );
  }
  add(
    'Do not interrupt power or connectivity during flash',
    'Disconnecting power, Ethernet, or the app during firmware writing can '
        'break the router for good. Make sure it has steady power first.',
    Severity.info,
  );
  if (help != null && !help.contains('-t')) {
    add(
      'Image pre-validation (sysupgrade -t) not supported',
      'This router does not support the sysupgrade -t compatibility test. '
          'Image compatibility cannot be verified before flashing.',
      Severity.warning,
    );
  }
  return items;
}
