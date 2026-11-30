import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/widgets/keystone/router_drawing.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/router/router_lights.dart';
import 'package:keystone/screens/home/home_flow.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/home/home_view.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _ok = HomeStatus(
  headline: "Everything's working.",
  detail: 'Online for 3 days on airtel LTE.',
  internet: LinkState.ok,
  internetLine: 'Signal 73%',
  devices: 7,
);

const _weak = HomeStatus(
  headline: 'The mobile signal is weak.',
  detail: 'Things may feel slow. Your Wi-Fi and devices are fine.',
  internet: LinkState.weak,
  internetLine: 'Signal 18%',
  devices: 7,
  tip: 'Moving the router near a window often helps.',
  action: HomeAction.findSpot,
);

Future<List<String>> _pump(
  WidgetTester t, {
  HomeStatus status = _ok,
  double textScale = 1,
  bool dark = false,
  HomePrefs prefs = const HomePrefs(flow: false),
  List<FlowDevice> devices = const [],
  bool settle = true,
  double down = 42.83,
  double up = 9.1,
  double? temp,
  List<(String, DateTime?)> recent = const [],
}) async {
  final taps = <String>[];
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: dark ? keystoneDark() : keystoneLight(),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(
          c,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: HomeView(
          prefs: prefs,
          devices: devices,
          routerName: 'AW1000',
          model: 'Arcadyan AW1000',
          status: status,
          lights: RouterLights.unlit,
          shortcuts: [
            HomeShortcut(
              LucideIcons.radioTower,
              'Modem',
              () => taps.add('modem'),
            ),
            HomeShortcut(LucideIcons.phone, 'Phone', () => taps.add('phone')),
            HomeShortcut(LucideIcons.shieldEllipsis, 'Passwall2', () {}),
          ],
          downMbps: down,
          upMbps: up,
          uptime: 3600,
          temp: temp,
          recent: recent,
          onAlerts: () => taps.add('alerts'),
          downHistory: const [10, 20, 30, 42],
          upHistory: const [2, 4, 6, 9],
          onRouterMenu: () => taps.add('menu'),
          onSettings: () => taps.add('settings'),
          onInternet: () => taps.add('internet'),
          onDevices: () => taps.add('devices'),
          onRouter: () => taps.add('router'),
          onAction: () => taps.add('action'),
          usage: const WanUsage(down: 156000000, up: 136000000, seconds: 900),
        ),
      ),
    ),
  );
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
  }
  return taps;
}

void main() {
  testWidgets('says the state first, then the arch', (t) async {
    await _pump(t);
    expect(find.text("Everything's working."), findsOneWidget);
    expect(find.text('Online for 3 days on airtel LTE.'), findsOneWidget);
    expect(find.text('AW1000'), findsWidgets);
    expect(find.text('Internet'), findsOneWidget);
    expect(find.text('Signal 73%'), findsOneWidget);
    expect(find.text('7 devices connected ›'), findsOneWidget);
  });

  testWidgets('no problem card when all is well', (t) async {
    await _pump(t);
    expect(find.text('Find a spot'), findsNothing);
  });

  testWidgets('a problem gets one action', (t) async {
    final taps = await _pump(t, status: _weak);
    expect(
      find.text('Moving the router near a window often helps.'),
      findsOneWidget,
    );
    await t.tap(find.text('Find a spot'));
    expect(taps, ['action']);
  });

  testWidgets('shortcuts, nodes and links do their job', (t) async {
    final taps = await _pump(t);
    await t.tap(find.text('Modem'));
    await t.tap(find.text('7 devices connected ›'));
    await t.tap(find.text('Internet'));
    await t.tap(find.byTooltip('Settings'));
    expect(taps, ['modem', 'devices', 'internet', 'settings']);
    expect(find.text('Statistics'), findsNothing);
  });

  testWidgets('the internet line counts upload too, like device lines', (
    t,
  ) async {
    await _pump(t);
    final flow = t.widget<HomeFlow>(find.byType(HomeFlow));
    expect(flow.internetMbps, closeTo(42.83 + 9.1, 1e-9));
  });

  testWidgets(
    'the internet line carries device traffic before its own reading',
    (t) async {
      await _pump(
        t,
        settle: false,
        devices: const [
          FlowDevice(
            name: 'Phone',
            icon: LucideIcons.smartphone,
            line: '',
            mbps: 2.5,
          ),
          FlowDevice(name: 'Laptop', icon: Icons.laptop, line: '', mbps: 0.1),
        ],
        down: 0,
        up: 0,
      );
      final flow = t.widget<HomeFlow>(find.byType(HomeFlow));
      expect(flow.internetMbps, closeTo(2.6, 1e-9));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('live speed in plain numbers', (t) async {
    await _pump(t);
    expect(find.text('Down now'), findsOneWidget);
    expect(find.text('Up now'), findsOneWidget);
    expect(find.text('42.8 Mbps', findRichText: true), findsOneWidget);
    expect(find.text('9.1 Mbps', findRichText: true), findsOneWidget);
  });

  testWidgets('data used since the connection came up', (t) async {
    await _pump(t, prefs: const HomePrefs(flow: false, usage: true));
    await t.scrollUntilVisible(
      find.text('292 MB since the internet came up 15 minutes ago'),
      200,
    );
    expect(find.text('156 MB down'), findsOneWidget);
    expect(find.text('136 MB up'), findsOneWidget);
    expect(find.text('Averaged 2.6 Mbps'), findsOneWidget);
    final bar = t.getSize(find.byKey(const Key('usage-down')));
    expect(bar.height, 8);
    expect(bar.width, closeTo((350 - 2) * 156 / 292, 2));
  });

  testWidgets('shortcuts sit in even columns', (t) async {
    await _pump(t);
    final xs = [
      for (final w in ['Modem', 'Phone', 'Passwall2'])
        t.getTopLeft(find.text(w)).dx,
    ];
    expect(xs[2], closeTo(xs[0], 0.5));
    expect(xs[1] - xs[0], closeTo((350 + 8) / 2, 0.5));
  });

  testWidgets(
    'a small router rises into the bar once the big one scrolls away',
    (t) async {
      await _pump(t);
      t.view.physicalSize = const Size(390, 480);
      await t.pumpAndSettle();
      double shown() => t
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byWidgetPredicate(
                    (w) => w is RouterDrawing && w.width == 18,
                  ),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      expect(shown(), 0);
      await t.drag(find.byType(ListView), const Offset(0, -500));
      await t.pumpAndSettle();
      expect(shown(), 1);
      await t.drag(find.byType(ListView), const Offset(0, 500));
      await t.pumpAndSettle();
      expect(shown(), 0);
    },
  );

  testWidgets('router card and recent alerts', (t) async {
    final taps = await _pump(
      t,
      temp: 51.4,
      recent: [
        ('Signal dropped', DateTime.now().subtract(const Duration(hours: 1))),
      ],
    );
    await t.scrollUntilVisible(
      find.text('Signal dropped'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('51 °C'), findsOneWidget);
    expect(find.text('1 h ago'), findsOneWidget);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await t.pumpAndSettle();
    await t.tap(find.text('Signal dropped'));
    expect(taps, contains('alerts'));
  });

  test('short times', () {
    expect(agoShort(const Duration(seconds: 20)), 'Just now');
    expect(agoShort(const Duration(minutes: 12)), '12 min ago');
    expect(agoShort(const Duration(hours: 5)), '5 h ago');
    expect(agoShort(const Duration(days: 2)), '2 d ago');
  });

  testWidgets('settings sits at the right edge', (t) async {
    await _pump(t);
    final gear = t.getRect(find.byTooltip('Settings'));
    expect(gear.right, greaterThan(360));
  });

  testWidgets('no word breaks in half at 2x text', (t) async {
    await _pump(t, textScale: 2);
    for (final word in ['AW1000', 'Passwall2', 'Modem']) {
      if (word != 'AW1000') {
        await t.scrollUntilVisible(
          find.text(word),
          200,
          scrollable: find.byType(Scrollable).first,
        );
      }
      final p = t.renderObject<RenderParagraph>(find.text(word).last);
      final oneLine = p.text.style!.fontSize! * 2 * 1.6;
      expect(p.size.height, lessThan(oneLine), reason: word);
    }
  });

  testWidgets('one device is not "1 devices"', (t) async {
    await _pump(
      t,
      status: const HomeStatus(
        headline: 'x',
        detail: 'y',
        internet: LinkState.ok,
        internetLine: 'Connected',
        devices: 1,
      ),
    );
    expect(find.text('1 device connected ›'), findsOneWidget);
  });

  testWidgets('shows the picked devices and how many more', (t) async {
    final taps = <String>[];
    await _pump(
      t,
      devices: [
        FlowDevice(
          name: 'Living room TV',
          icon: LucideIcons.tv,
          line: '14.1 Mbps',
          mbps: 14.1,
          onTap: () => taps.add('tv'),
        ),
        const FlowDevice(
          name: 'Work laptop',
          icon: Icons.laptop,
          line: 'Wired',
          mbps: 0,
        ),
      ],
    );
    expect(find.text('14.1 Mbps'), findsOneWidget);
    expect(find.text('5 more devices ›'), findsOneWidget);
    await t.tap(find.text('Living room TV'));
    expect(taps, ['tv']);
  });

  testWidgets('five devices fit side by side', (t) async {
    await _pump(
      t,
      prefs: const HomePrefs(flow: false, deviceCount: 5),
      devices: [
        for (var i = 0; i < 5; i++)
          FlowDevice(
            name: 'Kitchen speaker $i',
            icon: LucideIcons.speaker,
            line: 'Wi-Fi · good',
            mbps: 0,
          ),
      ],
    );
    expect(find.text('Kitchen speaker 4'), findsOneWidget);
    expect(find.text('2 more devices ›'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('sections the user turned off stay hidden', (t) async {
    await _pump(
      t,
      prefs: const HomePrefs(flow: false, shortcuts: false, chart: false),
    );
    expect(find.text('Modem'), findsNothing);
    expect(find.text('— Download'), findsNothing);
    expect(find.text('Right now'), findsNothing);
    expect(find.text('Down now'), findsOneWidget);
  });

  testWidgets('speeds in MB/s when chosen', (t) async {
    await _pump(
      t,
      prefs: const HomePrefs(flow: false, unit: SpeedUnit.mbs, usage: true),
    );
    expect(find.text('5.4 MB/s', findRichText: true), findsOneWidget);
    await t.scrollUntilVisible(find.text('Averaged 0.32 MB/s'), 200);
    expect(find.text('Averaged 0.32 MB/s'), findsOneWidget);
  });

  testWidgets('top-to-bottom layout puts the internet in a pill', (t) async {
    await _pump(
      t,
      prefs: const HomePrefs(flow: false, layout: HomeLayout.topDown),
    );
    expect(find.text('Internet'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('moving dots keep running without errors', (t) async {
    await _pump(t, prefs: const HomePrefs(), settle: false);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  for (final dark in [false, true]) {
    testWidgets('fits at 2x text (dark: $dark)', (t) async {
      await _pump(t, status: _weak, textScale: 2, dark: dark);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets("can't reach: two checks, Try again, Wi-Fi settings", (t) async {
    final taps = <String>[];
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: keystoneDark(),
        home: Scaffold(
          body: HomeView(
            routerName: 'AW1000',
            address: '192.168.1.1',
            status: HomeStatus.from(online: null, failed: true, devices: 0),
            lights: RouterLights.unlit,
            shortcuts: [HomeShortcut(LucideIcons.phone, 'Phone', () {})],
            downMbps: 0,
            upMbps: 0,
            downHistory: const [],
            upHistory: const [],
            onRefresh: () async => taps.add('again'),
            onOpenWifiSettings: () => taps.add('wifi'),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text("Can't reach your router."), findsOneWidget);
    expect(find.text("Is this phone on the router's Wi-Fi?"), findsOneWidget);
    expect(find.text("Mobile data can't reach 192.168.1.1"), findsOneWidget);
    expect(find.text('Is the router on?'), findsOneWidget);
    expect(find.text('Phone'), findsNothing);
    expect(find.text('Right now'), findsNothing);
    await t.tap(find.text('Try again'));
    await t.tap(find.text('Open Wi-Fi settings'));
    expect(taps, ['again', 'wifi']);
  });
}
