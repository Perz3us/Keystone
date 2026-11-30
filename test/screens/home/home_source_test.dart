import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/screens/home/home_source.dart';
import 'package:keystone/screens/home/home_status.dart';

import '../../core/t07_support.dart';

Map<String, Object?> homeJson() => Map<String, Object?>.of(fixtureData('home'));

Reply<Home> reply(
  Map<String, Object?> json, {
  Origin origin = Origin.agent,
  double? up = 100,
  bool same = false,
  DateTime? at,
}) => Reply<Home>(
  data: Home.fromJson(json),
  same: same,
  rev: 'r',
  up: up,
  errors: const {},
  origin: origin,
  at: at ?? DateTime(2026, 11, 28, 12),
);

Reply<Home> counters(int rx, int tx, double up, {bool same = false}) => reply(
  {
    ...homeJson(),
    'wan_bytes': {'rx': rx, 'tx': tx},
  },
  up: up,
  same: same,
);

Device device(
  String mac, {
  String? name,
  double down = 0,
  double up = 0,
  bool online = true,
  String conn = 'wifi',
  double? signal,
}) => Device.fromJson({
  'mac': mac,
  'name': name,
  'online': online,
  'conn': conn,
  'signal': signal,
  'rates': {'down': down, 'up': up},
});

void main() {
  group('homeStatusOf', () {
    final now = DateTime(2026, 11, 28, 12, 5);

    test('a missing devices section falls back to the device list', () {
      final json = homeJson()..remove('devices');
      final s = homeStatusOf(reply(json), failed: false, now: now, listed: 4);
      expect(s.devices, 4);
      expect(homeStatusOf(reply(json), failed: false, now: now).devices, 0);
      final withCount = homeStatusOf(
        reply(homeJson()),
        failed: false,
        now: now,
        listed: 99,
      );
      expect(withCount.devices, 3);
    });

    test('a healthy fixture reads as working', () {
      final s = homeStatusOf(reply(homeJson()), failed: false, now: now);
      expect(s.headline, "Everything's working.");
      expect(s.detail, 'Online for 1 hour on Test Mobile 5G NSA.');
      expect(s.internetLine, 'Signal 79%');
      expect(s.devices, 3);
      expect(s.internet, LinkState.ok);
    });

    test('internet and modem both down', () {
      final json = homeJson();
      json['internet'] = {'up': false};
      json['modem'] = {'connected': false, 'signal_pct': 60};
      final s = homeStatusOf(reply(json), failed: false, now: now);
      expect(s.headline, 'The internet is down.');
      expect(s.action, HomeAction.openModem);
    });

    test('the modem alone keeps it online', () {
      final json = homeJson();
      json['internet'] = {'up': false};
      final s = homeStatusOf(reply(json), failed: false, now: now);
      expect(s.internet, LinkState.ok);
    });

    test('a 20 percent signal is weak', () {
      final json = homeJson();
      json['modem'] = {'connected': true, 'signal_pct': 20};
      final s = homeStatusOf(reply(json), failed: false, now: now);
      expect(s.internet, LinkState.weak);
      expect(s.internetLine, 'Signal 20%');
    });

    test('no reply is loading, a failed one is unreachable', () {
      final loading = homeStatusOf(null, failed: false, address: '192.168.1.1');
      expect(loading.headline, 'Checking your network…');
      expect(loading.detail, 'Talking to the router at 192.168.1.1.');
      final failed = homeStatusOf(null, failed: true);
      expect(failed.unreachable, isTrue);
    });

    test('a cached reply says how old it is', () {
      final cached = reply(
        homeJson(),
        origin: Origin.cache,
        at: now.subtract(const Duration(minutes: 5)),
      );
      final s = homeStatusOf(cached, failed: false, now: now);
      expect(s.detail, endsWith(' Updated 5 minutes ago.'));
    });

    test('a failed poll over live data says how old it is', () {
      final old = reply(
        homeJson(),
        at: now.subtract(const Duration(minutes: 5)),
      );
      final s = homeStatusOf(old, failed: true, now: now);
      expect(s.detail, endsWith(' Updated 5 minutes ago.'));
      expect(s.unreachable, isFalse);
    });

    test('fresh live data has no note', () {
      final s = homeStatusOf(
        reply(homeJson(), at: now),
        failed: false,
        now: now,
      );
      expect(s.detail, isNot(contains('Updated')));
    });
  });

  group('a reply without an internet section', () {
    final now = DateTime(2026, 11, 28, 12);
    Map<String, Object?> bare() => homeJson()
      ..remove('internet')
      ..['modem'] = {'connected': false};

    test('is not shown as down when nothing is known', () {
      final s = homeStatusOf(reply(bare()), failed: false, now: now);
      expect(s.internet, LinkState.unknown);
      expect(s.unreachable, isFalse);
    });

    test('keeps the last known link', () {
      final s = homeStatusOf(
        reply(bare()),
        failed: false,
        now: now,
        known: Internet.fromJson({'up': true, 'uptime': 7200}),
      );
      expect(s.internet, LinkState.ok);
      expect(s.detail, startsWith('Online for 2 hours'));
    });
  });

  test('modemModeText covers every mode', () {
    expect(modemModeText(ModemMode.fiveGSa), '5G SA');
    expect(modemModeText(ModemMode.fiveGNsa), '5G NSA');
    expect(modemModeText(ModemMode.fourG), 'LTE');
    expect(modemModeText(ModemMode.threeG), '3G');
    expect(modemModeText(ModemMode.twoG), '2G');
    expect(modemModeText(ModemMode.none), isNull);
    expect(modemModeText(ModemMode.unknown), isNull);
    expect(modemModeText(null), isNull);
  });

  group('wanRate', () {
    test('turns counters and uptime into Mbps', () {
      final r = wanRate(
        counters(1000000, 500000, 100),
        counters(1250000, 600000, 102),
      )!;
      expect(r.down, closeTo(1.0, 1e-9));
      expect(r.up, closeTo(0.4, 1e-9));
    });

    test('no time passed, no rate', () {
      expect(wanRate(counters(1, 1, 100), counters(2, 2, 100)), isNull);
    });

    test('a counter going down is a reboot, no rate', () {
      expect(wanRate(counters(5000, 5000, 100), counters(10, 10, 103)), isNull);
    });

    test('same replies and cached replies give no rate', () {
      final prev = counters(1000, 1000, 100);
      expect(wanRate(prev, counters(2000, 2000, 103, same: true)), isNull);
      final cached = reply(homeJson(), origin: Origin.cache, up: null);
      expect(wanRate(prev, cached), isNull);
      expect(wanRate(cached, counters(2000, 2000, 103)), isNull);
      expect(wanRate(null, prev), isNull);
    });
  });

  test('history keeps the last 50', () {
    var h = <double>[];
    for (var i = 0; i < 60; i++) {
      h = pushHistory(h, i.toDouble());
    }
    expect(h.length, 50);
    expect(h.first, 10);
    expect(h.last, 59);
  });

  group('wanUsageOf', () {
    test('reads counters and uptime', () {
      final u = wanUsageOf(Home.fromJson(homeJson()))!;
      expect(u.down, 123456789);
      expect(u.up, 9876543);
      expect(u.seconds, 3600);
    });

    test('hides without uptime or when the link is down', () {
      final json = homeJson();
      json['internet'] = {'up': true};
      expect(wanUsageOf(Home.fromJson(json)), isNull);
      json['internet'] = {'up': false, 'uptime': 5};
      expect(wanUsageOf(Home.fromJson(json)), isNull);
      json.remove('wan_bytes');
      json['internet'] = {'up': true, 'uptime': 5};
      expect(wanUsageOf(Home.fromJson(json)), isNull);
    });
  });

  group('flowDevicesOf', () {
    final devices = [
      device('aa:00:00:00:00:01', name: 'Zed', down: 125000),
      device('aa:00:00:00:00:02', name: 'Amy', down: 125000),
      device('aa:00:00:00:00:03', name: 'Busy', down: 625000),
      device('aa:00:00:00:00:04', name: 'Idle wired', conn: 'wired'),
      device('aa:00:00:00:00:05', name: 'Idle wifi', signal: -55),
      device('aa:00:00:00:00:06', name: 'Gone', down: 9e9, online: false),
      device('aa:00:00:00:00:07', name: 'Idle far', signal: -80),
    ];

    List<String> names(HomePrefs p) => [
      for (final d in flowDevicesOf(devices, p)) d.name,
    ];

    test('busiest first, ties by name, offline never', () {
      expect(names(const HomePrefs(deviceCount: 3)), ['Busy', 'Amy', 'Zed']);
    });

    test('count 4 and 5 add the idle ones by name', () {
      expect(names(const HomePrefs(deviceCount: 4)), [
        'Busy',
        'Amy',
        'Zed',
        'Idle far',
      ]);
      expect(names(const HomePrefs(deviceCount: 5)).length, 5);
    });

    test('pinned come first, then the busiest', () {
      const p = HomePrefs(
        deviceCount: 3,
        pick: HomePick.pinned,
        pinned: ['AA:00:00:00:00:05', 'aa:00:00:00:00:06'],
      );
      expect(names(p), ['Idle wifi', 'Busy', 'Amy']);
    });

    test('speed line in Mbps or MB/s', () {
      final mbps = flowDevicesOf(devices, const HomePrefs(deviceCount: 3));
      expect(mbps.first.line, '5.0 Mbps');
      expect(mbps.first.mbps, closeTo(5, 1e-9));
      final mbs = flowDevicesOf(
        devices,
        const HomePrefs(deviceCount: 3, unit: SpeedUnit.mbs),
      );
      expect(mbs.first.line, '0.6 MB/s');
    });

    test('idle lines say wired or the Wi-Fi strength', () {
      final more = flowDevicesOf([
        device('aa:00:00:00:00:04', name: 'W', conn: 'wired'),
        device('aa:00:00:00:00:05', name: 'S', signal: -55),
        device('aa:00:00:00:00:07', name: 'F', signal: -80),
        device('aa:00:00:00:00:08', name: 'N'),
      ], const HomePrefs(deviceCount: 5));
      String of(String n) => more.firstWhere((d) => d.name == n).line;
      expect(of('W'), 'Wired');
      expect(of('S'), 'Wi-Fi · strong');
      expect(of('F'), 'Wi-Fi · weak signal');
      expect(of('N'), 'Wi-Fi');
    });

    test('tapping opens the device by MAC', () {
      String? opened;
      final list = flowDevicesOf(
        devices,
        const HomePrefs(deviceCount: 3),
        open: (mac) => opened = mac,
      );
      list.first.onTap!();
      expect(opened, 'aa:00:00:00:00:03');
    });
  });

  test('names never show a star, Unknown or a lowercase MAC', () {
    final list = flowDevicesOf([
      device('aa:00:00:00:00:09', name: '*'),
      device('aa:00:00:00:00:0a', name: 'Unknown'),
    ], const HomePrefs(deviceCount: 3));
    for (final d in list) {
      expect(d.name, isNot(anyOf('*', 'Unknown')));
      expect(d.name, d.name.toUpperCase());
    }
  });

  test('rpcd rates use the wall clock gap', () {
    Reply<Home> r(int rx, DateTime at) => Reply<Home>(
      data: Home.fromJson({
        ...homeJson(),
        'wan_bytes': {'rx': rx, 'tx': 0},
      }),
      same: false,
      rev: null,
      up: 50,
      errors: const {},
      origin: Origin.rpcd,
      at: at,
    );
    final t0 = DateTime(2026, 11, 28, 12);
    final rate = wanRate(
      r(0, t0),
      r(375000, t0.add(const Duration(seconds: 3))),
    )!;
    expect(rate.down, closeTo(1.0, 1e-9));
  });

  group('signalOf', () {
    test('null without a modem or readings', () {
      expect(signalOf(null), isNull);
      expect(
        signalOf(ModemSummary.fromJson({'operator': 'x', 'connected': true})),
        isNull,
      );
    });

    test('maps readings and bands to carriers', () {
      final s = signalOf(Home.fromJson(homeJson()).modem)!;
      expect(s.operatorName, 'Test Mobile');
      expect(s.mode, '5G NSA');
      expect(s.percent, 79);
      expect(s.rsrp, '-67.5');
      expect(s.sinr, '18.25');
      expect(s.carriers.map((c) => c.band), ['n78', 'n41']);
    });

    test('whole numbers have no trailing .0', () {
      final s = signalOf(
        ModemSummary.fromJson({'rsrp': -95.0, 'sinr': 14, 'signal_pct': 50}),
      )!;
      expect(s.rsrp, '-95');
      expect(s.sinr, '14');
    });
  });
}
