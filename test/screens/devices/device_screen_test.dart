import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';
import '../../support/device_of.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_provider.dart';
import 'package:keystone/screens/devices/device_screen.dart';
import 'package:keystone/screens/devices/device_view.dart';

import 'support.dart';

const _mac = 'aa:bb:cc:00:00:11';

DeviceDetail _detail(String mac, {Map<String, Object?> extra = const {}}) =>
    DeviceDetail.fromJson({
      ...dev(
        mac,
        name: 'Pixel 8',
        ip: '192.168.1.40',
        signal: -61,
        down: 1.25e6,
        up: 0,
        rx: 1500000000,
        tx: 500000,
      ),
      ...extra,
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Host h;

  setUp(() {
    h = newHost();
    h.source.detail = (mac) => _detail(mac);
    h.source.listed = (_) => devicesOf([dev(_mac, name: 'Pixel 8')]);
  });

  tearDown(() {
    try {
      h.dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> open(
    WidgetTester t, {
    Device? fallback,
    Size size = const Size(390, 2400),
  }) async {
    await showHost(
      t,
      h,
      DeviceScreen(mac: _mac.toUpperCase(), fallback: fallback),
      size: size,
    );
    await settleReal(t);
  }

  Finder text(String s) => find.text(s);
  DeviceView view(WidgetTester t) =>
      t.widget<DeviceView>(find.byType(DeviceView));
  double y(WidgetTester t, String s) => t.getTopLeft(text(s)).dy;

  testWidgets('shows the device and asks for it by lower case MAC', (t) async {
    await open(t);
    expect(text('Pixel 8'), findsOneWidget);
    expect(text('10.0 Mbps'), findsOneWidget);
    expect(h.source.deviceCalls, [_mac]);
    expect(find.byTooltip('Device type'), findsOneWidget);
    expect(text('Rename'), findsOneWidget);
  });

  testWidgets('the fallback shows before the reply arrives', (t) async {
    h.source.gate = Completer<void>();
    final fallback = deviceOf(
      ipAddress: '192.168.1.99',
      macAddress: _mac.toUpperCase(),
      hostname: 'Fallback phone',
      conn: 'wifi',
    );
    await open(t, fallback: fallback);
    expect(text('Fallback phone'), findsOneWidget);
    expect(text('192.168.1.99'), findsOneWidget);
    h.source.gate!.complete();
    await settleReal(t);
    expect(text('Pixel 8'), findsOneWidget);
    expect(text('Fallback phone'), findsNothing);
  });

  testWidgets('the list entry shows before the reply arrives', (t) async {
    await t.runAsync(
      () => h.cache.put(
        'r1',
        'devices',
        CachedReply(
          raw: devicesOf([dev(_mac, name: 'Listed name')]).raw,
          rev: 'c',
          at: DateTime.now(),
          origin: Origin.agent,
        ),
      ),
    );
    h.source.gate = Completer<void>();
    await showHost(
      t,
      h,
      Consumer(
        builder: (_, ref, _) {
          ref.watch(devicesProvider('r1'));
          return DeviceScreen(mac: _mac.toLowerCase());
        },
      ),
    );
    await settleReal(t);
    expect(text('Listed name'), findsOneWidget);
    h.source.gate!.complete();
    await settleReal(t);
    expect(text('Pixel 8'), findsOneWidget);
  });

  testWidgets('not found with nothing else says it left', (t) async {
    h.source.failDevice = const CoreError(
      kind: CoreErrorKind.notFound,
      message: 'gone',
    );
    await open(t);
    expect(text('This device has left the network.'), findsOneWidget);
    expect(text('Rename'), findsNothing);
    expect(find.byTooltip('Device type'), findsNothing);
  });

  testWidgets('unreachable with nothing else offers Try again', (t) async {
    h.source.failDevice = CoreError.unreachable();
    await open(t);
    expect(text("Couldn't reach the router."), findsOneWidget);
    h.source.failDevice = null;
    await t.tap(text('Try again'));
    await settleReal(t);
    expect(text('Pixel 8'), findsOneWidget);
  });

  testWidgets('a failed poll keeps the device with a quiet note', (t) async {
    await open(t);
    h.source.failDevice = CoreError.unreachable();
    fireAll(h.timers);
    await settleReal(t);
    expect(text('Pixel 8'), findsOneWidget);
    expect(find.textContaining('Showing the list from'), findsOneWidget);
  });

  testWidgets('details come in order and hide when missing', (t) async {
    h.source.detail = (mac) => _detail(
      mac,
      extra: {
        'ipv6': ['fd00::1', 'fe80::1'],
        'connected': 3700,
        'lease': {
          'expires': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5430,
        },
      },
    );
    await open(
      t,
      fallback: deviceOf(macAddress: _mac, ap: 'Upstairs'),
    );
    final labels = [
      'Address',
      'MAC',
      'IPv6',
      'Wi-Fi network',
      'Connected through',
      'Signal',
      'Connected for',
      'Data',
      'Lease',
    ];
    for (final l in labels) {
      expect(text(l), findsOneWidget, reason: l);
    }
    for (var i = 1; i < labels.length; i++) {
      expect(y(t, labels[i - 1]) < y(t, labels[i]), isTrue, reason: labels[i]);
    }
    expect(text('Upstairs'), findsOneWidget);
    expect(text('fd00::1'), findsOneWidget);
    expect(find.textContaining('fe80'), findsNothing);
    expect(text('-61 dBm'), findsOneWidget);
    expect(text('1 h 1 min'), findsOneWidget);
    expect(text('1.5 GB down · 500 KB up'), findsOneWidget);
    expect(text('Lease ends in 1 h 30 min'), findsOneWidget);
    expect(text('Identifies as'), findsNothing);
  });

  testWidgets('missing values hide their rows', (t) async {
    h.source.detail = (mac) => DeviceDetail.fromJson({
      'mac': mac,
      'ipv4': '10.0.0.7',
      'online': true,
      'conn': 'wired',
    });
    await open(t);
    expect(text('Address'), findsOneWidget);
    expect(text('MAC'), findsOneWidget);
    for (final l in [
      'Maker',
      'IPv6',
      'Wi-Fi network',
      'Signal',
      'Connected for',
      'Data',
    ]) {
      expect(text(l), findsNothing, reason: l);
    }
    expect(text('Given by the router'), findsOneWidget);
    expect(text('Block this device…'), findsNothing);
  });

  testWidgets('a fixed address can be forgotten after asking', (t) async {
    h.source.detail = (mac) => _detail(
      mac,
      extra: {
        'lease': {'static': true, 'static_name': 'Desk phone'},
      },
    );
    await open(t);
    expect(text('Fixed as Desk phone'), findsOneWidget);
    await t.tap(text('Forget its fixed address'));
    await settleReal(t);
    expect(text('Forget the fixed address?'), findsOneWidget);
    await t.tap(text('Cancel'));
    await settleReal(t);
    expect(h.queue.runs, 0);
  });

  for (final ok in [true, false]) {
    testWidgets('forgetting a fixed address, saved: $ok', (t) async {
      h.source.detail = (mac) => _detail(
        mac,
        extra: {
          'lease': {'static': true, 'static_name': 'Desk phone'},
        },
      );
      await showHost(
        t,
        h,
        DeviceScreen(mac: _mac.toUpperCase()),
        size: const Size(390, 2400),
        extra: [dhcpProvider.overrideWith(() => _Leases(ok))],
      );
      await t.tap(text('Forget its fixed address'));
      await settleReal(t);
      await t.tap(text('Forget'));
      await settleReal(t);
      expect(
        text("The router didn't save that. Nothing was changed."),
        ok ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('closing during a write refreshes nothing and throws nothing', (
    t,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await showHost(t, h, const SizedBox(), navigator: nav);
    unawaited(
      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const DeviceScreen(mac: _mac)),
      ),
    );
    await settleReal(t);
    h.app.pauseGate = Completer<bool>();
    await t.tap(text('Pause internet'));
    await t.pump();
    nav.currentState!.pop();
    await settleReal(t);
    final calls = h.source.deviceCalls.length;
    h.app.pauseGate!.complete(true);
    await settleReal(t);
    expect(h.source.deviceCalls.length, calls);
    expect(t.takeException(), isNull);
  });

  testWidgets('back pops straight away and reports a write', (t) async {
    var wrote = 0;
    final nav = GlobalKey<NavigatorState>();
    await showHost(t, h, const SizedBox(), navigator: nav);
    unawaited(
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => DeviceScreen(mac: _mac, onWrote: () => wrote++),
        ),
      ),
    );
    await settleReal(t);
    final route = ModalRoute.of(t.element(find.byType(DeviceView)))!;
    expect(route.popDisposition, RoutePopDisposition.pop);
    await t.tap(text('Pause internet'));
    await settleReal(t);
    expect(wrote, 1);
    await t.binding.handlePopRoute();
    await settleReal(t);
    expect(find.byType(DeviceView), findsNothing);
  });

  testWidgets('Block only shows for Wi-Fi devices', (t) async {
    await open(t);
    expect(text('Block this device…'), findsOneWidget);
    h.app.controls!.putBanned({_mac});
    await settleReal(t);
    expect(text('Unblock this device…'), findsOneWidget);
  });

  testWidgets('Why explains a weak signal', (t) async {
    h.source.detail = (mac) => _detail(mac, extra: {'signal': -80});
    await open(t);
    expect(text('Wi-Fi · weak signal'), findsOneWidget);
    await t.tap(text('Why?'));
    await settleReal(t);
    expect(text('Why the signal is weak'), findsOneWidget);
  });

  testWidgets('the device type sheet lists the choices', (t) async {
    await open(t);
    await t.tap(find.byTooltip('Device type'));
    await settleReal(t);
    expect(text('What is Pixel 8?'), findsOneWidget);
    expect(text('Work it out'), findsOneWidget);
    expect(text('Phone'), findsOneWidget);
  });

  testWidgets('Pause runs through the write queue and refreshes', (t) async {
    await open(t);
    final before = h.source.deviceCalls.length;
    h.app.pauseGate = Completer<bool>();
    await t.tap(text('Pause internet'));
    await t.pump();
    expect(text('Applying on the router…'), findsOneWidget);
    expect(h.queue.runs, 1);
    expect(h.app.pauseCalls, ['AA:BB:CC:00:00:11 true']);
    h.app.pauseGate!.complete(true);
    await settleReal(t);
    expect(text('Applying on the router…'), findsNothing);
    expect(h.source.deviceCalls.length, before + 1);
    expect(view(t).pauseState, ControlState.idle);
  });

  testWidgets('a failed write shows the card, and Try again retries', (
    t,
  ) async {
    h.app.pauseResult = false;
    await open(t);
    await t.tap(text('Pause internet'));
    await settleReal(t);
    expect(text("Couldn't pause it"), findsOneWidget);
    await t.tap(text('Try again'));
    await settleReal(t);
    expect(h.app.pauseCalls, [
      'AA:BB:CC:00:00:11 true',
      'AA:BB:CC:00:00:11 true',
    ]);
    expect(h.queue.runs, 2);
  });

  testWidgets('samples grow per live reply, not per same reply', (t) async {
    await open(t);
    expect(view(t).samples.length, 1);
    fireAll(h.timers);
    await settleReal(t);
    expect(view(t).samples.length, 2);
    h.source.sameDevice = true;
    fireAll(h.timers);
    await settleReal(t);
    fireAll(h.timers);
    await settleReal(t);
    expect(view(t).samples.length, 2);
  });

  testWidgets('samples are capped at 30', (t) async {
    await open(t);
    for (var i = 0; i < 34; i++) {
      fireAll(h.timers);
      await settleReal(t);
    }
    expect(view(t).samples.length, 30);
  });

  testWidgets('a cached reply adds no sample', (t) async {
    await t.runAsync(
      () => h.cache.put(
        'r1',
        'device {"mac":"$_mac"}',
        CachedReply(
          raw: _detail(_mac).raw,
          rev: 'c',
          at: DateTime.now(),
          origin: Origin.agent,
        ),
      ),
    );
    h.source.gate = Completer<void>();
    await open(t);
    expect(view(t).samples, isEmpty);
    h.source.gate!.complete();
    await settleReal(t);
    expect(view(t).samples.length, 1);
  });

  testWidgets('the paused flag of the reply shows as on', (t) async {
    h.source.detail = (mac) =>
        DeviceDetail.fromJson(dev(mac, name: 'Pixel 8', paused: true));
    await open(t);
    expect(view(t).paused, isTrue);
  });
}

class _Leases extends DhcpNotifier {
  _Leases(this.ok);

  final bool ok;

  @override
  DhcpState build(String? routerId) => const DhcpState();

  @override
  Future<bool> removeLease(String mac) async => ok;
}
