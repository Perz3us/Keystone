import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_router.dart';
import 'package:keystone/modules/system_backup_upgrade/widgets/preserved_backup_files_sheet.dart';

import 'support.dart';

const _keep = '/etc/config/\n/etc/passwd\n/etc/shadow\n/etc/cloud.yml\n';
const _conf = '## mine\n/etc/cloud.yml\n\n';

class _Box {
  String keep = _keep;
  String conf = _conf;
  bool refuse = false;
}

Future<FakeUbus> _pump(WidgetTester t, [_Box? box]) async {
  final b = box ?? _Box();
  final ubus = FakeUbus((name, p) {
    if (name == 'file.write') {
      if (b.refuse) return CoreError.denied();
      b.conf = '${p['data']}';
      return <String, Object?>{};
    }
    if (name == 'file.read') return {'data': b.conf};
    if (name == 'file.exec' && b.refuse) return execFail();
    if (name == 'file.exec') return execOk(b.keep);
    return null;
  });
  final writer = BackupWriter(
    null,
    DemoSource(load: (p) => File(p).readAsString()),
    WriteQueue(),
    false,
    ubus: ubus,
  );
  t.view.physicalSize = const Size(420, 2000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keystoneLight(),
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () => PreservedBackupFilesSheet.show(
              c,
              keep: _keep,
              conf: _conf,
              writer: writer,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return ubus;
}

Future<void> _clearSnack(WidgetTester t) async {
  ScaffoldMessenger.of(t.element(find.byType(ListView))).clearSnackBars();
  await t.pumpAndSettle();
}

void main() {
  testWidgets('counts, search and copy', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await _pump(t);
    expect(find.text('Kept · 4'), findsOneWidget);
    expect(find.text('Your extra files · 1'), findsOneWidget);
    expect(find.text('Added by you'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'SHAD');
    await t.pump();
    expect(find.text('/etc/passwd'), findsNothing);
    await t.tap(find.text('Copy the list'));
    await t.pumpAndSettle();
    expect(copied, '/etc/shadow');
    expect(find.text('Copied 1 paths.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'zzz');
    await t.pump();
    expect(find.text('Nothing matches.'), findsOneWidget);
    expect(
      t
          .widget<TextButton>(find.widgetWithText(TextButton, 'Copy the list'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('add and remove with their checks, then save the list', (
    t,
  ) async {
    final box = _Box();
    await _pump(t, box);
    await t.tap(find.text('Your extra files · 1'));
    await t.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save');
    expect(t.widget<FilledButton>(save).onPressed, isNull);

    final field = find.byType(TextFormField);
    await t.enterText(field, 'etc/x');
    await t.tap(find.text('Add'));
    await t.pump();
    expect(
      find.text(
        'Use a full path that starts with /, for example /etc/cloudflared/config.yml',
      ),
      findsOneWidget,
    );
    await _clearSnack(t);
    await t.enterText(field, '/etc/cloud.yml');
    await t.tap(find.text('Add'));
    await t.pump();
    expect(
      find.text('Path is already included in /etc/sysupgrade.conf'),
      findsOneWidget,
    );
    await _clearSnack(t);
    await t.enterText(field, '/etc/new.conf');
    await t.tap(find.text('Add'));
    await t.pump();
    expect(
      find.text('Added path to list. Remember to tap "Save to Router".'),
      findsOneWidget,
    );
    expect(
      find.text('Not saved yet. Tap Save to keep these on the router.'),
      findsOneWidget,
    );
    await _clearSnack(t);
    await t.tap(find.byTooltip('Take off the list').first);
    await t.pump();
    expect(
      find.text('Removed "/etc/cloud.yml". Tap "Save to Router" to apply.'),
      findsOneWidget,
    );
    await _clearSnack(t);

    await t.tap(save);
    await t.pumpAndSettle();
    expect(
      box.conf,
      '## Keep custom files across sysupgrade updates\n/etc/new.conf\n',
    );
    expect(find.text('Saved /etc/sysupgrade.conf to router!'), findsOneWidget);
    expect(
      find.text('Not saved yet. Tap Save to keep these on the router.'),
      findsNothing,
    );
  });

  testWidgets('text mode round trip and save', (t) async {
    final box = _Box();
    await _pump(t, box);
    await t.tap(find.text('Your extra files · 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('Edit as text'));
    await t.pumpAndSettle();
    expect(find.text('One path per line'), findsOneWidget);
    await t.enterText(find.byType(TextFormField), '/etc/a\n# note\n/etc/b\n');
    await t.pump();
    await t.tap(find.text('Edit as text'));
    await t.pumpAndSettle();
    expect(find.text('/etc/a'), findsOneWidget);
    expect(find.text('/etc/b'), findsOneWidget);
    await t.tap(find.text('Edit as text'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await t.pumpAndSettle();
    expect(box.conf, '/etc/a\n# note\n/etc/b\n');
  });

  testWidgets('a refused save says so', (t) async {
    final box = _Box()..refuse = true;
    await _pump(t, box);
    await t.tap(find.text('Your extra files · 1'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), '/etc/n');
    await t.tap(find.text('Add'));
    await t.pump();
    await _clearSnack(t);
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await t.pumpAndSettle();
    expect(find.text('Couldn\'t save the list to the router.'), findsOneWidget);
  });

  testWidgets('leaving with changes asks first', (t) async {
    await _pump(t);
    await t.tap(find.text('Your extra files · 1'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), '/etc/n');
    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Leave without saving?'), findsOneWidget);
    expect(
      find.text('Your changes to the extra files are lost.'),
      findsOneWidget,
    );
    await t.tap(find.widgetWithText(TextButton, 'Leave'));
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('refresh reads both again', (t) async {
    final box = _Box();
    final ubus = await _pump(t, box);
    box
      ..keep = '/etc/only\n'
      ..conf = '';
    final before = ubus.log.length;
    await t.tap(find.byTooltip('Read it again from the router'));
    await t.pumpAndSettle();
    expect(ubus.log.length, greaterThan(before));
    expect(find.text('Kept · 1'), findsOneWidget);
    expect(find.text('Your extra files · 0'), findsOneWidget);
    expect(
      find.text('Refreshed preserved backup files from router.'),
      findsOneWidget,
    );
  });
}
