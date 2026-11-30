// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/services_system/services_models.dart';

String? v(String e) => cronProblem(e);

void main() {
  test('every validator text', () {
    expect(v(''), 'Enter a schedule.');
    expect(
      v('* * *'),
      'A schedule has 5 parts: minute, hour, day of month, month, day of week.',
    );
    expect(v('*/a * * * *'), 'Minute: the step must be a number above 0.');
    expect(v('1/2/3 * * * *'), 'Minute: a step looks like */5.');
    expect(v('* 1-2-3 * * *'), 'Hour: a range looks like 1-5.');
    expect(v('* a-b * * *'), 'Hour: a range needs two numbers.');
    expect(v('* * 0-5 * *'), 'Day of Month: use 1 to 31.');
    expect(v('* * * 5-2 *'), 'Month: the range starts after it ends.');
    expect(
      v('* * * * x'),
      'Day of Week: only numbers, *, , - and / are allowed.',
    );
    expect(v('60 * * * *'), 'Minute: use 0 to 59.');
    expect(v('0,61 * * * *'), 'Minute: use 0 to 59.');
    expect(v('*/5 0-23 1,15 1-12 0-7'), isNull);
    expect(v('5/10 * * * *'), isNull);
  });

  test('names like mon are refused, but such a line keeps working', () {
    expect(
      v('0 4 * * mon'),
      'Day of Week: only numbers, *, , - and / are allowed.',
    );
    final line = CronLine.parse('0 4 * * mon /sbin/reboot');
    expect(line.isTask, isTrue);
    expect(line.turned(false).line, '# 0 4 * * mon /sbin/reboot');
    expect(line.turned(false).turned(true).line, '0 4 * * mon /sbin/reboot');
  });

  test('print and parse round trip, on and off keeps the command', () {
    final off = CronLine.parse('#  0  4 * * *   wifi reload  ');
    expect(off.off, isTrue);
    expect(off.expression, '0 4 * * *');
    expect(off.command, 'wifi reload');
    expect(off.line, '# 0 4 * * * wifi reload');
    expect(off.turned(true).line, '0 4 * * * wifi reload');
    expect(CronLine.parse(off.line).command, 'wifi reload');
    final at = CronLine.parse('@reboot sleep 5 && x');
    expect(at.expression, '@reboot');
    expect(at.line, '@reboot sleep 5 && x');
  });

  test(
    'crontab text ends with one newline; empty list gives an empty file',
    () {
      expect(cronText(const []), '');
      expect(
        cronText([
          CronLine.parse('0 4 * * * a'),
          CronLine.parse('# 1 * * * * b'),
        ]),
        '0 4 * * * a\n# 1 * * * * b\n',
      );
    },
  );
}
