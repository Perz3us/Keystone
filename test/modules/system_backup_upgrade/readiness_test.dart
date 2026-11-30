import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/system_backup_upgrade/readiness.dart';

final _now = DateTime(2026, 1, 1, 12);

List<ReadyItem> _build({
  DateTime? readAt,
  String? partial,
  String? name = 'fw.bin',
  int? size = 8 * mib,
  ImageCheck? check = const ImageCheck(ImageStatus.passed, ''),
  int? tmpFree = 100 * mib,
  bool? sysupgrade = true,
  bool backupSaved = true,
  bool keep = true,
  bool force = false,
  String? board = 'demo,router',
  bool boardVerified = true,
  String? help = 'usage: sysupgrade [-t] ...',
}) => readiness(
  now: _now,
  readAt: readAt ?? _now,
  partial: partial,
  imageName: name,
  imageSize: size,
  check: check,
  tmpFree: tmpFree,
  sysupgrade: sysupgrade,
  backupSaved: backupSaved,
  keep: keep,
  force: force,
  board: board,
  boardVerified: boardVerified,
  help: help,
);

Severity? _sev(List<ReadyItem> items, String title) =>
    items.where((i) => i.title == title).firstOrNull?.severity;

void main() {
  test('a good setup lists only info items in order', () {
    final items = _build();
    expect(items.map((i) => i.title), [
      'Firmware image selected',
      'Image compatibility test passed',
      '/tmp has sufficient space',
      'Configuration backup has been downloaded',
      'Settings preservation enabled (-k)',
      'Router board identified',
      'Do not interrupt power or connectivity during flash',
    ]);
    expect(items.every((i) => i.severity == Severity.info), isTrue);
    expect(items[0].description, 'Image selected: fw.bin (8.0 MB)');
    expect(
      items[2].description,
      '100.0 MB free, enough for this image (8.0 MB).',
    );
    expect(items[5].description, 'Board: demo,router (verified)');
  });

  test('warnings and blockers', () {
    final items = _build(
      readAt: _now.subtract(const Duration(minutes: 6)),
      partial: '',
      name: null,
      size: null,
      check: null,
      tmpFree: null,
      sysupgrade: null,
      backupSaved: false,
      keep: false,
      force: true,
      board: null,
      help: 'usage: sysupgrade [-k]',
    );
    expect(_sev(items, 'Router scan data is outdated'), Severity.warning);
    expect(
      items
          .firstWhere((i) => i.title == 'Router scan was incomplete')
          .description,
      contains('unknown reason'),
    );
    expect(_sev(items, 'No firmware image selected'), Severity.blocking);
    expect(_sev(items, 'Image compatibility test not run'), Severity.warning);
    expect(_sev(items, '/tmp available space unknown'), Severity.warning);
    expect(_sev(items, 'sysupgrade availability unknown'), Severity.warning);
    expect(_sev(items, 'No configuration backup generated'), Severity.warning);
    expect(
      _sev(items, 'Settings preservation disabled (clean install)'),
      Severity.warning,
    );
    expect(_sev(items, 'Force upgrade mode enabled (-F)'), Severity.warning);
    expect(_sev(items, 'Router board identity unknown'), Severity.warning);
    expect(
      _sev(items, 'Image pre-validation (sysupgrade -t) not supported'),
      Severity.warning,
    );
    expect(
      _sev(_build(sysupgrade: false), 'sysupgrade not available'),
      Severity.blocking,
    );
    expect(
      _build(boardVerified: false)[5].description,
      'Board: demo,router (likely)',
    );
    expect(_build(help: null).length, 7);
  });

  test('image check states', () {
    const failed = ImageCheck(ImageStatus.failed, 'bad');
    expect(
      _sev(_build(check: failed), 'Image compatibility test failed'),
      Severity.blocking,
    );
    const forced = ImageCheck(ImageStatus.failed, 'bad', forceApplied: true);
    expect(
      _sev(
        _build(check: forced, force: true),
        'Image check failed, but force is on',
      ),
      Severity.warning,
    );
    expect(
      _sev(
        _build(check: const ImageCheck(ImageStatus.inconclusive, '')),
        'Image check gave no clear answer',
      ),
      Severity.warning,
    );
    expect(
      _sev(
        _build(check: const ImageCheck(ImageStatus.unsupported, '')),
        'Image compatibility test not supported',
      ),
      Severity.warning,
    );
  });

  test('tmp room needs 2 MiB headroom', () {
    expect(
      _sev(
        _build(size: 8 * mib, tmpFree: 10 * mib - 1),
        'Not enough room in /tmp for the image',
      ),
      Severity.blocking,
    );
    expect(
      _sev(
        _build(size: 8 * mib, tmpFree: 10 * mib),
        '/tmp has sufficient space',
      ),
      Severity.info,
    );
  });

  test('acceptable to flash', () {
    expect(const ImageCheck(ImageStatus.passed, '').acceptable, isTrue);
    expect(const ImageCheck(ImageStatus.inconclusive, '').acceptable, isTrue);
    expect(const ImageCheck(ImageStatus.unsupported, '').acceptable, isTrue);
    expect(const ImageCheck(ImageStatus.failed, '').acceptable, isFalse);
    expect(
      const ImageCheck(ImageStatus.failed, '', forceApplied: true).acceptable,
      isTrue,
    );
  });

  test('archive test', () {
    final gz = Uint8List.fromList(GZipCodec().encode(List.filled(100, 65)));
    expect(isArchive(gz), isTrue);
    final tar = Uint8List(512)..setRange(257, 262, 'ustar'.codeUnits);
    expect(isArchive(tar), isTrue);
    expect(isArchive(Uint8List.fromList([0x1f, 0x8b, 1])), isFalse);
    expect(
      isArchive(Uint8List.fromList([0x1f, 0x8b, ...List.filled(20, 0)])),
      isFalse,
    );
    expect(isArchive(Uint8List(600)), isFalse);
  });

  test('size formats', () {
    expect(readinessSize(500), '500 B');
    expect(readinessSize(1536), '2 KB');
    expect(readinessSize(mib + mib ~/ 2), '1.5 MB');
    expect(shortSize(16 * mib), '16 MB');
    expect(shortSize(mib + mib ~/ 2), '1.5 MB');
    expect(shortSize(196608), '192 KB');
    expect(shortSize(10), '10 B');
  });
}
