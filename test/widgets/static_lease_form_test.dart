// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_models.dart';
import 'package:keystone/widgets/static_lease_form.dart';

Future<void> _open(WidgetTester tester, StaticLeaseForm dialog) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showDialog(context: context, builder: (_) => dialog),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a new fixed address opens empty and without errors', (
    tester,
  ) async {
    await _open(tester, const StaticLeaseForm());
    for (final t in [
      'Give a fixed address',
      'Device (MAC address)',
      'Name',
      'Save',
    ]) {
      expect(find.text(t), findsOneWidget);
    }
    for (final t in [
      'MAC address cannot be empty',
      'Hostname cannot be empty',
      'IPv4 address cannot be empty',
    ]) {
      expect(find.text(t), findsNothing);
    }
    expect(find.textContaining('You copied'), findsNothing);
  });

  testWidgets('an existing one can be removed after a confirm', (tester) async {
    await _open(
      tester,
      const StaticLeaseForm(
        editing: FixedAddress(
          section: 'cfg0a1b2c',
          macs: ['9C:2D:7E:10:44:B8'],
          ip: '192.168.1.230',
          name: 'Garage-NAS',
        ),
      ),
    );
    expect(find.text('Fixed address'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    final remove = find.text('Remove the fixed address');
    await tester.scrollUntilVisible(
      remove,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('Remove the fixed address?'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(find.textContaining('Garage-NAS'), findsWidgets);
  });
}
