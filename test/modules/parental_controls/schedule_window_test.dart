// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/parental_controls/parental_models.dart';

BlockWindow _on(Set<Weekday> days, int from, int to) => BlockWindow(
  days: days,
  fromHour: from,
  fromMinute: 0,
  toHour: to,
  toMinute: 0,
  enabled: true,
);

void main() {
  group('an overnight block on Tuesdays, 21:00 to 06:30', () {
    const s = BlockWindow(
      days: {Weekday.tuesday},
      fromHour: 21,
      fromMinute: 0,
      toHour: 6,
      toMinute: 30,
      enabled: true,
    );
    final tue = DateTime(2027, 3, 9);

    test('the sample day is a Tuesday', () {
      expect(tue.weekday, DateTime.tuesday);
    });

    for (final (day, h, m, blocked) in [
      (9, 21, 40, true),
      (9, 20, 55, false),
      (9, 13, 0, false),
      (9, 4, 0, false),
      (10, 4, 0, true),
      (10, 6, 45, false),
      (10, 21, 40, false),
    ]) {
      final at = DateTime(2027, 3, day, h, m);
      test('${at.weekday} $h:$m is ${blocked ? '' : 'not '}blocked', () {
        expect(s.covers(at), blocked);
      });
    }
  });

  test('a daytime block holds only on its own day', () {
    final s = _on({Weekday.monday}, 9, 12);
    final mon = DateTime(2027, 3, 8);
    expect(mon.weekday, DateTime.monday);
    expect(s.covers(DateTime(2027, 3, 8, 10)), isTrue);
    expect(s.covers(DateTime(2027, 3, 8, 13)), isFalse);
    expect(s.covers(DateTime(2027, 3, 9, 10)), isFalse);
  });

  test('the same start and end time blocks the whole day', () {
    final s = _on({Weekday.saturday}, 0, 0);
    final sat = DateTime(2027, 3, 13);
    expect(sat.weekday, DateTime.saturday);
    expect(s.covers(DateTime(2027, 3, 13, 15)), isTrue);
    expect(s.covers(DateTime(2027, 3, 14, 15)), isFalse);
  });
}
