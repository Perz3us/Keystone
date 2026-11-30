import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/services_system/screens/services_forms.dart';
import 'package:keystone/modules/services_system/services_models.dart';
import 'package:keystone/modules/services_system/services_writer.dart';

const _links = [
  {'interface': 'lan', 'device': 'br-lan'},
  {
    'interface': 'modem',
    'l3_device': 'wwan0',
    'route': [
      {'target': '0.0.0.0', 'mask': 0},
    ],
  },
];

const _inst = DdnsName(
  name: 'home',
  service: 'cloudflare.com-v4',
  lookupHost: 'home.example.com',
  domain: 'example.com',
  username: 'u',
);

Widget _form({
  DdnsName? inst = _inst,
  Future<String?> Function()? readPassword,
  Future<bool> Function(DdnsName, bool)? onSave,
  Future<DdnsTest> Function(DdnsName)? onTest,
}) => MaterialApp(
  home: DdnsEditDialog(
    editing: inst,
    links: _links,
    readPassword: readPassword,
    onSave: onSave ?? (_, _) async => true,
    onTest: onTest ?? (_) async => throw UnimplementedError(),
  ),
);

Future<(DdnsName, bool)?> _saveWith(WidgetTester t, DdnsName inst) async {
  (DdnsName, bool)? saved;
  await t.pumpWidget(
    _form(
      inst: inst,
      onSave: (d, keep) async {
        saved = (d, keep);
        return true;
      },
    ),
  );
  await t.tap(find.text('Save'));
  await t.pumpAndSettle();
  return saved;
}

void main() {
  test('the IP settings reach the router', () {
    final p = _inst
        .edit(ipSource: 'interface', ipNetwork: 'modem', ipInterface: 'wwan0')
        .values();
    expect(p['ip_network'], 'modem');
    expect(p['ip_interface'], 'wwan0');
    expect(DdnsName.read('x', {'ip_interface': 'wwan0'}).ipInterface, 'wwan0');
  });

  testWidgets('a missing wan moves to the internet link', (t) async {
    final s = await _saveWith(
      t,
      _inst.edit(interface: 'wan', ipSource: 'network'),
    );
    expect(s?.$1.interface, 'modem');
    expect(s?.$1.ipNetwork, 'modem');
  });

  testWidgets('reading from a device saves the device', (t) async {
    final s = await _saveWith(
      t,
      _inst.edit(interface: 'wan', ipSource: 'interface'),
    );
    expect(s?.$1.ipInterface, 'wwan0');
  });

  testWidgets('the password fills in after the read; save waits for a change', (
    t,
  ) async {
    final read = Completer<String?>();
    (DdnsName, bool)? saved;
    await t.pumpWidget(
      _form(
        inst: _inst.edit(interface: 'lan', ipSource: 'network'),
        readPassword: () => read.future,
        onSave: (d, keep) async {
          saved = (d, keep);
          return true;
        },
      ),
    );
    final field = find.byType(TextFormField).at(3);
    expect(t.widget<TextFormField>(field).controller!.text, '');
    read.complete('s3cret');
    await t.pumpAndSettle();
    expect(t.widget<TextFormField>(field).controller!.text, 's3cret');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved, isNull);
    await t.enterText(field, 'other');
    await t.pump();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved?.$2, isFalse);
    expect(saved?.$1.password, 'other');
  });

  testWidgets('test banners show the new texts and the output', (t) async {
    var next = const DdnsTest(
      good: true,
      words:
          'The name is found. The service will update it when your address changes.',
      output: 'Address: 192.0.2.45',
    );
    await t.pumpWidget(_form(onTest: (_) async => next));
    await t.scrollUntilVisible(
      find.text('Try it now'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(find.text('Try it now'));
    await t.pumpAndSettle();
    await t.tap(find.text('Try it now'));
    await t.pumpAndSettle();
    expect(find.text(next.words), findsOneWidget);
    final out = find.byWidgetPredicate(
      (w) => w is SelectableText && w.data == 'Address: 192.0.2.45',
    );
    await t.scrollUntilVisible(
      out,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(out, findsOneWidget);
    next = const DdnsTest(
      good: false,
      words: 'The router got no answer for home.example.com.',
    );
    await t.tap(find.text('Try it now'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text(next.words),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(next.words), findsOneWidget);
  });
}
