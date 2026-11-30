// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/services_system/services_models.dart';
import 'package:keystone/modules/services_system/screens/services_system_screen.dart';

void main() {
  test('common schedules read as words', () {
    expect(cronWords('*/5 * * * *'), 'Every 5 minutes');
    expect(cronWords('0 * * * *'), 'Every hour');
    expect(cronWords('30 * * * *'), 'Every hour at :30');
    expect(cronWords('0 4 * * *'), 'Every day at 04:00');
    expect(cronWords('15 22 * * 1-5'), 'Weekdays at 22:15');
    expect(cronWords('0 0 * * 0'), 'Every Sunday at 00:00');
    expect(cronWords('0 3 1 * *'), 'First of the month at 03:00');
  });

  test('anything unusual stays as written', () {
    expect(cronWords('0 4 1 6 *'), '0 4 1 6 *');
    expect(cronWords('nonsense'), 'nonsense');
  });

  test('a service line says if it runs and starts by itself', () {
    expect(
      serviceLine(
        const RouterService(name: 'dnsmasq', enabled: true, running: true),
      ),
      'Running · starts with the router',
    );
    expect(
      serviceLine(
        const RouterService(name: 'x', enabled: false, running: false),
      ),
      "Stopped · doesn't start by itself",
    );
  });

  test('a cron line keeps its on/off mark', () {
    final j = CronLine.parse('# 0 4 * * * wifi reload');
    expect(j.off, isTrue);
    expect(j.turned(true).line, '0 4 * * * wifi reload');
  });
}
