import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'support.dart';

final Uint8List _gz = Uint8List.fromList(
  GZipCodec().encode(utf8.encode('config system')),
);

Switch _switch(WidgetTester t, String title) => t.widget<Switch>(
  find.descendant(
    of: find
        .ancestor(of: find.text(title), matching: find.byType(InkWell))
        .first,
    matching: find.byType(Switch),
  ),
);

Object? _withBackup(String name, Map<String, Object?> p) {
  if (name == 'file.read' && p['path'] == '/tmp/app_backup.tar.gz') {
    return {'data': base64Encode(_gz)};
  }
  return routerReplies(name, p);
}

void main() {
  testWidgets('page shows the router facts and every row', (t) async {
    final h = Harness();
    await h.pump(t);
    expect(find.text('Backup and firmware'), findsOneWidget);
    expect(find.text('Demo Router · OpenWrt 23.05.3'), findsOneWidget);
    for (final text in [
      'Save a backup',
      'Your settings as a file on this phone',
      'Restore a backup',
      'Put saved settings back; the router restarts',
      'What a backup keeps',
      'Install firmware from a file',
      'A .bin or .itb file · 120.0 MB free',
      'Keep my settings',
      'Wi-Fi, passwords and the rest carry over',
      'Reset to factory settings',
      'Skip safety checks',
      'Copy a flash partition',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('Before you install'), findsNothing);
    expect(h.ubus.log.length, 4);
    expect(_switch(t, 'Keep my settings').value, isTrue);
    expect(_switch(t, 'Skip safety checks').value, isFalse);

    await t.tap(find.text('Keep my settings'));
    await t.pump();
    expect(find.text('The router starts fresh, like new'), findsOneWidget);
  });

  testWidgets('no partitions, no copy choice', (t) async {
    final h = Harness((name, p) {
      if (name == 'file.read' && p['path'] == '/proc/mtd') return {'data': ''};
      if (name == 'file.exec') return execFail();
      return routerReplies(name, p);
    });
    await h.pump(t);
    expect(find.text('Copy a flash partition'), findsNothing);
  });

  testWidgets('save a backup', (t) async {
    final h = Harness(_withBackup);
    await h.pump(t);
    await t.tap(find.text('Save a backup'));
    await settle(t);
    expect(
      h.saved.single,
      matches(RegExp(r'^backup-Home_Box-\d{4}-\d\d-\d\d\.tar\.gz$')),
    );
    expect(find.text('Backup saved to your phone.'), findsOneWidget);
    await t.tap(find.text('Close'));
    await settle(t);
    expect(
      find.text('Saved this time. Keep it somewhere safe.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'install from a file: progress, sheet, readiness, flash and reboot',
    (t) async {
      final gate = Completer<void>();
      final h =
          Harness((name, p) {
              if (name == 'file.write') {
                return gate.future.then((_) => <String, Object?>{});
              }
              if (name == 'system.validate_firmware_image') {
                return {'valid': true};
              }
              return routerReplies(name, p);
            })
            ..picked = Uint8List(1024 * 1024)
            ..back = (u) => u.host == '10.0.0.1';
      await h.pump(t);
      await t.tap(find.text('Install firmware from a file'));
      await settle(t);
      expect(find.text('0% sent'), findsOneWidget);
      expect(
        find.text("Keep this screen open and don't unplug the router."),
        findsOneWidget,
      );
      gate.complete();
      await settle(t);
      expect(find.text('Install this firmware?'), findsOneWidget);
      expect(
        find.text('The router checked the image: it fits this OpenWrt router.'),
        findsOneWidget,
      );
      expect(find.text('1.00 MB'), findsOneWidget);
      expect(find.text('Not checked by the router'), findsNothing);
      await t.tap(find.widgetWithText(FilledButton, 'Install it'));
      await settle(t);
      final flash = h.ubus.execs.firstWhere((c) => c.args.contains('-k'));
      expect(flash.args, ['-k', '/tmp/firmware.bin']);
      expect(h.session.pins, 1);
      expect(find.text('The router is restarting…'), findsOneWidget);
      expect(find.text('Close and wait at home'), findsOneWidget);

      await t.pump(const Duration(seconds: 25));
      await settle(t);
      expect(h.probes.first, Uri.parse('http://10.0.0.1'));
      expect(find.text('The router is back'), findsOneWidget);
      expect(find.text('It started on the new firmware.'), findsOneWidget);
      await t.tap(find.text('Done'));
      await settle(t);
      expect(find.text('open'), findsOneWidget);
    },
  );

  testWidgets('before you install lists the checked image', (t) async {
    final h =
        Harness((name, p) {
            if (name == 'system.validate_firmware_image') {
              return {'valid': false};
            }
            return routerReplies(name, p);
          })
          ..picked = Uint8List(2048)
          ..pickedName = 'my.bin';
    await h.pump(t);
    await t.tap(find.text('Install firmware from a file'));
    await settle(t);
    expect(find.text('Not checked by the router'), findsOneWidget);
    await t.tapAt(const Offset(10, 10));
    await settle(t);
    expect(find.text('Before you install'), findsOneWidget);
    expect(find.text('Image selected: my.bin (2 KB)'), findsOneWidget);
    expect(find.text('Image compatibility test failed'), findsOneWidget);
    expect(
      h.ubus.log.where((c) => c.name == 'file.remove').length,
      greaterThan(1),
    );
  });

  testWidgets('a wrong file name is refused', (t) async {
    final h = Harness()
      ..picked = Uint8List(10)
      ..pickedName = 'notes.txt';
    await h.pump(t);
    await t.tap(find.text('Install firmware from a file'));
    await settle(t);
    expect(find.text('Not a firmware image'), findsOneWidget);
    ScaffoldMessenger.of(
      t.element(find.text('Restore a backup')),
    ).clearSnackBars();
    await settle(t);
    await t.tap(find.text('Restore a backup'));
    await settle(t);
    expect(find.text('Not a backup file'), findsOneWidget);
  });

  testWidgets('restore asks to restart', (t) async {
    final h =
        Harness((name, p) {
            if (name == 'file.exec' && p['command'] == '/sbin/reboot') {
              return execOk();
            }
            return routerReplies(name, p);
          })
          ..picked = _gz
          ..pickedName = 'b.tar.gz';
    await h.pump(t);
    await t.tap(find.text('Restore a backup'));
    await settle(t);
    expect(find.text('Restore this backup?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Restore'));
    await settle(t);
    expect(find.text('Settings restored from the backup.'), findsOneWidget);
    expect(find.text('Settings restored. Restart now?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Restart'));
    await settle(t);
    expect(h.ubus.execs.any((c) => c.command == '/sbin/reboot'), isTrue);
    expect(find.text('The router is restarting…'), findsOneWidget);
  });

  testWidgets('busy overlay shows the status text', (t) async {
    final gate = Completer<void>();
    final h = Harness((name, p) {
      if (name == 'file.exec' &&
          (p['params'] as List).contains('--list-backup')) {
        return gate.future.then((_) => execOk('/etc/config/'));
      }
      return routerReplies(name, p);
    });
    await h.pump(t);
    await t.tap(find.text('What a backup keeps'));
    await t.pump();
    expect(find.text('Reading the list of kept files…'), findsOneWidget);
    gate.complete();
    await settle(t);
    expect(
      find.text('These files survive a firmware upgrade and go into a backup'),
      findsOneWidget,
    );
  });

  testWidgets('router facts not read yet', (t) async {
    final h = Harness((name, p) => Completer<Object?>().future);
    await h.pump(t);
    expect(find.text('OpenWrt Linux'), findsOneWidget);
    expect(find.text('A .bin or .itb file'), findsOneWidget);
  });

  testWidgets('partition copy saves mtdN.bin', (t) async {
    final h = Harness((name, p) {
      final c = Call(name, p, null);
      if (c.script.startsWith('dd if=')) {
        return execOk(base64Encode(Uint8List(100)));
      }
      return routerReplies(name, p);
    });
    await h.pump(t);
    await t.tap(find.text('Copy a flash partition'));
    await settle(t);
    await t.tap(find.text('u-boot (mtd0, 192 KB)'));
    await settle(t);
    expect(h.saved.single, 'mtd0.bin');
    expect(find.text('Partition image saved.'), findsOneWidget);
  });

  testWidgets('partition copy downloads the block device when it can', (
    t,
  ) async {
    final h = Harness(routerReplies);
    await h.pump(t);
    h.session.fileBytes = Uint8List(100);
    await t.tap(find.text('Copy a flash partition'));
    await settle(t);
    await t.tap(find.text('u-boot (mtd0, 192 KB)'));
    await settle(t);
    expect(h.session.downloads, ['/dev/mtdblock0']);
    expect(h.ubus.execs.where((c) => c.script.startsWith('dd if=')), isEmpty);
    expect(h.saved.single, 'mtd0.bin');
  });

  testWidgets('cancelling a restore sends nothing', (t) async {
    final h = Harness(routerReplies)
      ..picked = _gz
      ..pickedName = 'b.tar.gz';
    await h.pump(t);
    await t.tap(find.text('Restore a backup'));
    await settle(t);
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await settle(t);
    expect(h.ubus.log.where((c) => c.name == 'file.write'), isEmpty);
    expect(
      h.ubus.execs.where((c) => c.args.contains('--restore-backup')),
      isEmpty,
    );
  });

  testWidgets('a rejected image needs Skip the safety checks', (t) async {
    final h = Harness((name, p) {
      if (name == 'system.validate_firmware_image') return {'valid': false};
      return routerReplies(name, p);
    })..picked = Uint8List(2048);
    await h.pump(t);
    await t.tap(find.text('Install firmware from a file'));
    await settle(t);
    final install = find.widgetWithText(FilledButton, 'Install it');
    expect(t.widget<FilledButton>(install).onPressed, isNull);
    await t.tap(find.text('Skip the safety checks'));
    await settle(t);
    expect(t.widget<FilledButton>(install).onPressed, isNotNull);
  });

  testWidgets('demo mode says nothing was changed', (t) async {
    final h = Harness(routerReplies)
      ..picked = _gz
      ..pickedName = 'b.tar.gz';
    h.app.reviewer = true;
    await h.pump(t);
    await t.tap(find.text('Restore a backup'));
    await settle(t);
    await t.tap(find.widgetWithText(TextButton, 'Restore'));
    await settle(t);
    expect(
      find.text('This is a demo router, nothing was changed.'),
      findsOneWidget,
    );
    expect(find.text('Settings restored. Restart now?'), findsNothing);
  });
}
