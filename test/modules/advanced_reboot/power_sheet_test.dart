// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/advanced_reboot/boot_facts.dart';
import 'package:keystone/modules/advanced_reboot/boot_options.dart';
import 'package:keystone/modules/advanced_reboot/boot_provider.dart';
import 'package:keystone/modules/advanced_reboot/boot_runner.dart';
import 'package:keystone/screens/router/power_sheet.dart';

class _Fake extends BootOptionsNotifier {
  _Fake(this.start, this.calls);

  final BootState start;
  final List<String> calls;

  @override
  BootState build(String? routerId) => start;

  @override
  Future<void> run(BootAction action, {String? target}) async =>
      calls.add('${action.name} $target');
}

const _both = BootOptions(
  mechanism: Mechanism.bootPart,
  target: '2',
  powerOff: true,
);

Future<List<String>> _open(WidgetTester t, BootState state) async {
  final calls = <String>[];
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        activeRouterIdProvider.overrideWith((ref) => 'r1'),
        bootOptionsProvider.overrideWith(() => _Fake(state, calls)),
      ],
      child: MaterialApp(
        theme: keystoneLight(),
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showPowerSheet(c),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
  return calls;
}

void main() {
  testWidgets('checking line', (t) async {
    await _open(t, const BootState());
    expect(find.text('Checking what this router can do…'), findsOneWidget);
  });

  testWidgets('restart-only note', (t) async {
    await _open(t, const BootState(detecting: false, options: BootOptions()));
    expect(
      find.text(
        'This router can only restart normally. Use Restart router in the menu.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('slot and OS, switch confirm, cancel sends nothing', (t) async {
    final calls = await _open(
      t,
      const BootState(
        detecting: false,
        facts: BootFacts(otherOs: 'OpenWrt 23.05.3'),
        options: _both,
      ),
    );
    expect(find.text('Slot 2 · OpenWrt 23.05.3'), findsOneWidget);
    await t.tap(find.text('Start the other firmware'));
    await t.pumpAndSettle();
    expect(find.text('Start the other firmware?'), findsOneWidget);
    expect(
      find.text(
        'The router restarts into Slot 2 · OpenWrt 23.05.3. It may be an older '
        'build with different Wi-Fi names, passwords or addresses, so you may '
        'need to reconnect by hand.',
      ),
      findsOneWidget,
    );
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    await t.tap(find.text('Start the other firmware'));
    await t.pumpAndSettle();
    await t.tap(find.text('Restart'));
    await t.pumpAndSettle();
    expect(calls, ['otherFirmware 2']);
  });

  testWidgets('slot without an OS, power off confirm', (t) async {
    final calls = await _open(
      t,
      const BootState(detecting: false, options: _both),
    );
    expect(find.text('Slot 2'), findsOneWidget);
    await t.tap(find.text('Power off'));
    await t.pumpAndSettle();
    expect(find.text('Power off the router?'), findsOneWidget);
    expect(
      find.text(
        'Everything loses the internet until someone turns it back on by hand.',
      ),
      findsOneWidget,
    );
    await t.tap(find.text('Power off').last);
    await t.pumpAndSettle();
    expect(calls, ['powerOff null']);
  });

  testWidgets('busy status disables the rows', (t) async {
    final calls = await _open(
      t,
      const BootState(
        detecting: false,
        options: _both,
        run: RunState(RunPhase.executing, 'Dispatching...'),
      ),
    );
    expect(find.text('Dispatching...'), findsOneWidget);
    await t.tap(find.text('Power off'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Power off the router?'), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('failure line', (t) async {
    await _open(
      t,
      const BootState(
        detecting: false,
        options: _both,
        run: RunState(RunPhase.failed, 'Long text', 'Short reason'),
      ),
    );
    expect(find.text("That didn't work: Short reason"), findsOneWidget);
  });

  testWidgets('nothing closes the sheet while the command is sent', (t) async {
    await _open(
      t,
      const BootState(
        detecting: false,
        options: _both,
        run: RunState(RunPhase.executing, 'Dispatching...'),
      ),
    );
    await t.binding.handlePopRoute();
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(const Offset(10, 10));
    await t.pump(const Duration(seconds: 1));
    await t.fling(find.text('Dispatching...'), const Offset(0, 600), 3000);
    await t.pump(const Duration(seconds: 1));
    await t.dragFrom(
      t.getTopLeft(find.byType(BottomSheet)) + const Offset(200, 10),
      const Offset(0, 600),
    );
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Dispatching...'), findsOneWidget);
    expect(
      t.getTopLeft(find.byType(BottomSheet)).dy,
      lessThan(t.view.physicalSize.height / t.view.devicePixelRatio - 100),
    );
  });

  testWidgets('closes while waiting for the router', (t) async {
    await _open(
      t,
      const BootState(
        detecting: false,
        options: _both,
        run: RunState(RunPhase.reconnecting, 'Polling...'),
      ),
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Polling...'), findsNothing);
  });
}
