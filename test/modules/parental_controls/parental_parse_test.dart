// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/parental_controls/parental_models.dart';
import 'package:keystone/modules/parental_controls/parental_parse.dart';

const oldAppSection = {
  '.type': 'profile',
  '.name': 'a1b2c3d4e5f60718',
  'name': 'Sam',
  'icon': 'x',
  'color': '#123456',
  'is_paused': '1',
  'is_enabled': '1',
  'content_filter': 'cloudflare_family',
  'mac': ['aa:bb:cc:dd:ee:01', 'aa:bb:cc:dd:ee:02'],
  'custom_dns': ['9.9.9.9'],
  'schedule_enabled': '1',
  'schedule_block_hour': '21',
  'schedule_block_min': '15',
  'schedule_resume_hour': '07',
  'schedule_resume_min': '0',
  'schedule_days': ['Mon', 'Tue'],
  'daily_time_limit_minutes': '120',
  'pause_expires_at': '1767268800000',
};

void main() {
  group('profiles from the parental config', () {
    test('every option the old app wrote', () {
      final p = parseProfiles({'a1b2c3d4e5f60718': oldAppSection}).single;
      expect(p.id, 'a1b2c3d4e5f60718');
      expect(p.name, 'Sam');
      expect(p.icon, 'x');
      expect(p.color, '#123456');
      expect(p.paused, isTrue);
      expect(p.active, isTrue);
      expect(p.contentFilter, ContentFilterDns.cloudflareFamilySafe);
      expect(p.macs, ['aa:bb:cc:dd:ee:01', 'aa:bb:cc:dd:ee:02']);
      expect(p.ownDns, ['9.9.9.9']);
      expect(p.schedule!.days, {Weekday.monday, Weekday.tuesday});
      expect([p.schedule!.fromHour, p.schedule!.fromMinute], [21, 15]);
      expect(p.schedule!.toHour, 7);
      expect(p.dailyMinutes, 120);
      expect(p.pausedUntil, DateTime.utc(2026, 1, 1, 12));
    });

    test('days as one string, expiry in seconds, zero and missing', () {
      final s = Map<String, Object?>.from(oldAppSection)
        ..['schedule_days'] = 'Sat Sun'
        ..['pause_expires_at'] = '1767268800';
      final p = parseProfiles({'x': s}).single;
      expect(p.schedule!.days, {Weekday.saturday, Weekday.sunday});
      expect(p.pausedUntil, DateTime.utc(2026, 1, 1, 12));
      expect(readExpiry('0'), isNull);
      expect(readExpiry(null), isNull);
    });

    test('defaults when options are missing, no schedule section', () {
      final p = parseProfiles({
        'p': {'.type': 'profile'},
      }).single;
      expect(p.name, 'Profile');
      expect(p.active, isTrue);
      expect(p.paused, isFalse);
      expect(p.schedule, isNull);
      expect(p.dailyMinutes, isNull);
      expect(p.contentFilter, ContentFilterDns.none);
    });

    test('missing config is empty, other section types are skipped', () {
      expect(parseProfiles(null), isEmpty);
      expect(
        parseProfiles({
          'g': {'.type': 'global'},
          'bad': 'text',
        }),
        isEmpty,
      );
    });
  });

  test('used minutes count only the router day', () {
    final day = routerDay(
      DateTime.utc(2026, 3, 4, 23, 50).millisecondsSinceEpoch ~/ 1000,
    );
    expect(day, '20260304');
    expect(
      usedToday({
        'a': '20260304:42\n',
        'b': '20260303:42',
        'c': 'garbage',
        'd': '20260304:x',
      }, day),
      {'a': 42},
    );
    expect(routerDay(null), isNull);
    expect(routerDay('0'), isNull);
  });

  test('without the router date the newest entry is today', () {
    expect(
      usedToday({
        'a': '20260304:42',
        'b': '20260305:7',
        'c': '20260305:3',
      }, null),
      {'b': 7, 'c': 3},
    );
    expect(usedToday({}, null), isEmpty);
  });

  test('activity reads the old store, newest first, and writes back', () {
    const old =
        '{"profiles":[{"id":"p1","name":"Kid","mac_addresses":["AA:BB:CC:DD:EE:01"],'
        '"is_paused":true,"schedule":{"active_days":[0,6],"block_hour":20,'
        '"block_minute":0,"resume_hour":6,"resume_minute":0,"enabled":true}}],'
        '"daily_minutes_used":{"AA:BB:CC:DD:EE:01":5},'
        '"activity_log":['
        '{"profile_id":"p1","profile_name":"Kid","event_type":"paused","timestamp":"2026-01-01T10:00:00Z"},'
        '{"profile_id":"p1","profile_name":"Kid","event_type":"profileCreated","timestamp":"2026-01-02T10:00:00Z"}]}';
    final log = readActivity(old);
    expect(log.map((e) => e.kind), [
      ProfileEventKind.profileCreated,
      ProfileEventKind.paused,
    ]);
    final again = readActivity(writeActivity(log));
    expect(again.map((e) => e.at), log.map((e) => e.at));
    expect(writeActivity(log), isNot(contains('profiles')));

    final people = oldLocalProfiles(old);
    expect(people.single.id, 'p1');
    expect(people.single.paused, isTrue);
    expect(people.single.schedule!.days, {Weekday.monday, Weekday.sunday});
    expect(readActivity(null), isEmpty);
    expect(readActivity('not json'), isEmpty);
  });

  group('bedtime window', () {
    const fri = BlockWindow(
      days: {Weekday.friday},
      fromHour: 22,
      fromMinute: 0,
      toHour: 7,
      toMinute: 0,
    );

    test('overnight before and after midnight uses the right day', () {
      expect(fri.covers(DateTime(2026, 11, 13, 22, 30)), isTrue);
      expect(fri.covers(DateTime(2026, 11, 14, 5, 15)), isTrue);
      expect(fri.covers(DateTime(2026, 11, 13, 5, 15)), isFalse);
      expect(fri.covers(DateTime(2026, 11, 14, 22, 30)), isFalse);
      expect(fri.covers(DateTime(2026, 11, 14, 7, 0)), isFalse);
    });

    test('same day, equal times and no days', () {
      const wed = BlockWindow(
        days: {Weekday.wednesday},
        fromHour: 14,
        fromMinute: 0,
        toHour: 17,
        toMinute: 0,
      );
      expect(wed.covers(DateTime(2026, 11, 11, 15)), isTrue);
      expect(wed.covers(DateTime(2026, 11, 11, 17)), isFalse);
      expect(wed.covers(DateTime(2026, 11, 12, 15)), isFalse);
      final allDay = wed.copyWith(fromHour: 0, toHour: 0);
      expect(allDay.covers(DateTime(2026, 11, 11, 3)), isTrue);
      expect(
        wed.copyWith(days: {}).covers(DateTime(2026, 11, 11, 15)),
        isFalse,
      );
    });
  });
}
