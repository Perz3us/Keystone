import 'package:flutter_test/flutter_test.dart';

import 'fixture_ubus.dart';

int _reads(FixtureUbus ubus, String path) =>
    ubus.calls('file.read').where((c) => c.params['path'] == path).length;

void main() {
  commonTests('router', (s, rev) => s.router(rev: rev), counter: true);

  test('AW1000 router', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).router();
    final raw = reply.data!.raw;
    expectSchema(
      raw,
      'router',
      present: [
        'board',
        'release',
        'hostname',
        'uptime',
        'load',
        'cpu_pct',
        'cores',
        'mem',
        'storage',
        'temps',
        'lights',
      ],
    );
    expect(raw['cores'], 4);
    expect((raw['load'] as List).length, 3);
    expect(((raw['storage'] as Map)['overlay'] as Map)['total'], 538476544);
    expect((raw['mem'] as Map)['used'], 907202560 - 509026304);
    expect((raw['lights'] as Map)['on'], isTrue);
    final temps = (raw['temps'] as List).cast<Map>();
    expect(
      temps.map((t) => t['source']).toSet(),
      containsAll(['thermal', 'hwmon', 'modem']),
    );
    for (final t in temps) {
      expect(t['celsius'], inInclusiveRange(-40, 150));
    }
    expect(raw['cpu_pct'] as num, inInclusiveRange(0, 100));
    expectNoJunk(raw);
    expectReadOnly(ubus);
  });

  test('cpu sample is reused and cores read once per instance', () async {
    var now = DateTime.utc(2026, 11, 28, 12);
    final ubus = FixtureUbus();
    final source = sourceFor(ubus, clock: () => now);
    await source.router();
    expect(_reads(ubus, '/proc/stat'), 2);
    now = now.add(const Duration(seconds: 5));
    await source.router();
    expect(_reads(ubus, '/proc/stat'), 3);
    expect(_reads(ubus, '/proc/cpuinfo'), 1);
  });

  test('temperature fallback when directories cannot be listed', () async {
    final ubus = FixtureUbus(
      statuses: {
        'file__list__sys_class_thermal': 6,
        'file__list__sys_class_hwmon': 6,
      },
    );
    final reply = await sourceFor(ubus).router();
    final temps = (reply.data!.raw['temps'] as List).cast<Map>();
    expect(temps.where((t) => t['source'] == 'thermal'), isNotEmpty);
    expect(temps.where((t) => t['source'] == 'hwmon'), isNotEmpty);
  });

  test('luci getCPUUsage only when /proc/stat cannot be read', () async {
    final ubus = FixtureUbus(
      overlays: ['old_2107'],
      statuses: {'file__read__proc_stat': 6},
    );
    final reply = await sourceFor(ubus).router();
    expect(reply.data!.raw['cpu_pct'], 12);
    final normal = FixtureUbus(overlays: ['old_2107']);
    await sourceFor(normal).router();
    expect(normal.calls('luci.getCPUUsage'), isEmpty);
  });

  test('no leds listing leaves out lights', () async {
    final reply = await sourceFor(FixtureUbus(overlays: ['old_2107'])).router();
    expect(reply.data!.raw.containsKey('lights'), isFalse);
  });

  test('sensor layouts are read once per session', () async {
    var now = DateTime.utc(2026, 11, 28, 12);
    final ubus = FixtureUbus();
    final source = sourceFor(ubus, clock: () => now);
    await source.router();
    now = now.add(const Duration(seconds: 5));
    await source.router();
    int lists(String path) =>
        ubus.calls('file.list').where((c) => c.params['path'] == path).length;
    expect(lists('/sys/class/thermal'), 1);
    expect(lists('/sys/class/hwmon'), 1);
    expect(lists('/sys/class/leds'), 1);
    expect(_reads(ubus, '/sys/class/thermal/thermal_zone0/type'), 1);
    expect(_reads(ubus, '/sys/class/thermal/thermal_zone0/temp'), 2);
  });
}
