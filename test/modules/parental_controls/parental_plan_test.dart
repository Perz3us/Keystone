// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/parental_controls/parental_models.dart';
import 'package:keystone/modules/parental_controls/parental_plan.dart';

KidProfile person({
  String id = 'abc123',
  List<String> macs = const ['AA:BB:CC:DD:EE:01'],
  bool paused = false,
  bool enabled = true,
  BlockWindow? schedule,
  ContentFilterDns filter = ContentFilterDns.none,
  List<String> custom = const [],
  int? limit,
  DateTime? until,
}) => KidProfile(
  id: id,
  name: "Sam's",
  icon: '',
  color: '#3B82F6',
  macs: macs,
  paused: paused,
  active: enabled,
  schedule: schedule,
  contentFilter: filter,
  ownDns: custom,
  dailyMinutes: limit,
  pausedUntil: until,
);

BlockWindow bedtime(int off, int on, Set<Weekday> days) => BlockWindow(
  days: days,
  fromHour: off,
  fromMinute: 0,
  toHour: on,
  toMinute: 30,
);

List<String> adds(List<UciOp> ops, String config) => [
  for (final o in ops)
    if (o is AddSection && o.config == config) o.name,
];

List<String> drops(List<UciOp> ops, String config) => [
  for (final o in ops)
    if (o is DropSection && o.config == config) o.section,
];

AddSection added(List<UciOp> ops, String name) =>
    ops.whereType<AddSection>().firstWhere((o) => o.name == name);

void main() {
  test('profile section keeps the old option names, expiry in seconds', () {
    final until = DateTime.utc(2026, 1, 1, 12);
    final ops = ParentalPlan.save(
      person(
        paused: true,
        until: until,
        limit: 90,
        custom: const ['9.9.9.9'],
        schedule: bedtime(21, 7, {Weekday.monday, Weekday.friday}),
      ),
      const RouterConfigs(),
      'wan',
    );
    final p = added(ops, 'abc123');
    expect(p.config, 'parental');
    expect(p.type, 'profile');
    expect(p.values, {
      'name': "Sam's",
      'icon': '',
      'color': '#3B82F6',
      'is_paused': '1',
      'is_enabled': '1',
      'content_filter': 'none',
      'mac': ['aa:bb:cc:dd:ee:01'],
      'custom_dns': ['9.9.9.9'],
      'schedule_enabled': '1',
      'schedule_block_hour': '21',
      'schedule_block_min': '0',
      'schedule_resume_hour': '7',
      'schedule_resume_min': '30',
      'schedule_days': ['Mon', 'Fri'],
      'daily_time_limit_minutes': '90',
      'pause_expires_at': '${until.millisecondsSinceEpoch ~/ 1000}',
    });
  });

  test('pause adds the reject rule first, resume deletes it', () {
    final on = ParentalPlan.save(
      person(paused: true),
      const RouterConfigs(),
      'wan',
    );
    final rule = added(on, 'parental_pause_abc123');
    expect(rule.type, 'rule');
    expect(rule.values, {
      'name': 'parental_pause_abc123',
      'src': 'lan',
      'src_mac': ['aa:bb:cc:dd:ee:01'],
      'dest': 'wan',
      'target': 'REJECT',
      'enabled': '1',
    });
    expect((on.last as OrderFirst).sections, ['parental_pause_abc123']);

    final have = RouterConfigs(
      firewall: {
        'parental_pause_abc123': {'.type': 'rule', ...rule.values},
      },
    );
    final off = ParentalPlan.save(person(), have, 'wan');
    expect(drops(off, 'firewall'), ['parental_pause_abc123']);
    expect(off.whereType<OrderFirst>(), isEmpty);
  });

  test('an unchanged rule is not rewritten', () {
    final first = ParentalPlan.save(
      person(paused: true),
      const RouterConfigs(),
      'wan',
    );
    final rule = added(first, 'parental_pause_abc123');
    final have = RouterConfigs(
      firewall: {
        'parental_pause_abc123': {'.type': 'rule', ...rule.values},
      },
    );
    final again = ParentalPlan.save(person(paused: true), have, 'wan');
    expect(adds(again, 'firewall'), isEmpty);
    expect(drops(again, 'firewall'), isEmpty);
  });

  test('same-day bedtime uses one rule on the picked days', () {
    final ops = ParentalPlan.save(
      person(schedule: bedtime(14, 17, {Weekday.wednesday})),
      const RouterConfigs(
        firewall: {
          'parental_sched_abc123_2': {'.type': 'rule'},
        },
      ),
      'wan',
    );
    final r = added(ops, 'parental_sched_abc123_1');
    expect(r.values['start_time'], '14:00:00');
    expect(r.values['stop_time'], '17:30:00');
    expect(r.values['weekdays'], 'Wed');
    expect(drops(ops, 'firewall'), ['parental_sched_abc123_2']);
  });

  test('overnight bedtime splits at midnight onto the next days', () {
    final ops = ParentalPlan.save(
      person(schedule: bedtime(21, 7, {Weekday.friday, Weekday.sunday})),
      const RouterConfigs(),
      'wan',
    );
    final a = added(ops, 'parental_sched_abc123_1').values;
    final b = added(ops, 'parental_sched_abc123_2').values;
    expect(
      [a['start_time'], a['stop_time'], a['weekdays']],
      ['21:00:00', '23:59:59', 'Fri Sun'],
    );
    expect(
      [b['start_time'], b['stop_time'], b['weekdays']],
      ['00:00:00', '07:30:00', 'Mon Sat'],
    );
  });

  test('a filter with only IPv4 servers redirects DNS and blocks IPv6 DNS', () {
    final ops = ParentalPlan.save(
      person(filter: ContentFilterDns.cloudflareFamilySafe),
      const RouterConfigs(),
      'wan',
    );
    expect(adds(ops, 'firewall'), [
      'parental_dns_redir_abc123',
      'parental_dot_block_abc123',
      'parental_dns_block6_abc123',
      'parental_dns_in6_abc123',
    ]);
    final redir = added(ops, 'parental_dns_redir_abc123');
    expect(redir.type, 'redirect');
    expect(redir.values['dest_ip'], '1.1.1.3');
    expect(redir.values['target'], 'DNAT');
    expect(added(ops, 'parental_dot_block_abc123').values['dest_port'], '853');
    expect(added(ops, 'parental_dns_block6_abc123').values['dest'], '*');
    expect(
      added(ops, 'parental_dns_in6_abc123').values.containsKey('dest'),
      isFalse,
    );
    expect(added(ops, 'p_tag_abc123').values['dhcp_option'], [
      '6,1.1.1.3,1.0.0.3',
    ]);
    expect(added(ops, 'p_host_aa_bb_cc_dd_ee_01').values, {
      'mac': 'aa:bb:cc:dd:ee:01',
      'name': 'p_aa-bb-cc-dd-ee-01',
      'tag': 'p_tag_abc123',
    });
    expect(touchesDhcp(ops), isTrue);
  });

  test('a custom IPv6 server gets its own redirect, v6 blocks go', () {
    final ops = ParentalPlan.save(
      person(
        filter: ContentFilterDns.custom,
        custom: const ['1.1.1.3', '2606:4700::1113'],
      ),
      const RouterConfigs(
        firewall: {
          'parental_dns_block6_abc123': {'.type': 'rule'},
          'parental_dns_in6_abc123': {'.type': 'rule'},
        },
      ),
      'wan',
    );
    expect(
      added(ops, 'parental_dns_redir6_abc123').values['dest_ip'],
      '2606:4700::1113',
    );
    expect(drops(ops, 'firewall'), [
      'parental_dns_block6_abc123',
      'parental_dns_in6_abc123',
    ]);
  });

  test('an existing static lease gets the tag, a stale tag is cleared', () {
    final ops = ParentalPlan.save(
      person(filter: ContentFilterDns.openDnsFamilyShield),
      const RouterConfigs(
        dhcp: {
          'mine': {
            '.type': 'host',
            'mac': 'AA:BB:CC:DD:EE:01',
            'ip': '192.168.1.9',
          },
          'old': {
            '.type': 'host',
            'mac': 'aa:bb:cc:dd:ee:99',
            'tag': 'p_tag_abc123',
          },
        },
      ),
      'wan',
    );
    final set = ops.whereType<SetOptions>().single;
    expect(set.section, 'mine');
    expect(set.values, {'tag': 'p_tag_abc123'});
    final drop = ops.whereType<DropOptions>().single;
    expect(drop.section, 'old');
    expect(drop.options, ['tag']);
    expect(adds(ops, 'dhcp'), ['p_tag_abc123']);
  });

  test('filter off removes the tag and the host tags', () {
    final ops = ParentalPlan.save(
      person(),
      const RouterConfigs(
        dhcp: {
          'p_tag_abc123': {'.type': 'tag'},
          'h': {
            '.type': 'host',
            'mac': 'aa:bb:cc:dd:ee:01',
            'tag': 'p_tag_abc123',
          },
        },
        firewall: {
          'parental_dns_redir_abc123': {'.type': 'redirect'},
        },
      ),
      'wan',
    );
    expect(drops(ops, 'dhcp'), ['p_tag_abc123']);
    expect(ops.whereType<DropOptions>().single.section, 'h');
    expect(drops(ops, 'firewall'), ['parental_dns_redir_abc123']);
  });

  test('rules off or no devices remove every rule', () {
    final all = {
      for (final n in ruleNames('abc123')) n: {'.type': 'rule'},
    };
    for (final p in [
      person(
        enabled: false,
        paused: true,
        filter: ContentFilterDns.cloudflareFamilySafe,
      ),
      person(macs: const [], paused: true),
    ]) {
      final ops = ParentalPlan.save(p, RouterConfigs(firewall: all), 'wan');
      expect(drops(ops, 'firewall').toSet(), all.keys.toSet());
      expect(adds(ops, 'firewall'), isEmpty);
    }
  });

  test('the wan zone name given is used as dest', () {
    final ops = ParentalPlan.save(
      person(paused: true),
      const RouterConfigs(),
      'wwan',
    );
    expect(added(ops, 'parental_pause_abc123').values['dest'], 'wwan');
  });

  test('remove deletes the profile, all eight rules and the dhcp tags', () {
    final ops = ParentalPlan.remove(
      'abc123',
      RouterConfigs(
        parental: const {
          'abc123': {'.type': 'profile'},
        },
        firewall: {
          for (final n in ruleNames('abc123')) n: {'.type': 'rule'},
        },
        dhcp: const {
          'p_tag_abc123': {'.type': 'tag'},
          'h': {'.type': 'host', 'tag': 'p_tag_abc123'},
        },
      ),
    );
    expect(drops(ops, 'parental'), ['abc123']);
    expect(drops(ops, 'firewall').length, 8);
    expect(drops(ops, 'dhcp'), ['p_tag_abc123']);
    expect(ops.whereType<DropOptions>().single.section, 'h');
  });

  test('bad ids, MACs and servers are refused before any op', () {
    expect(
      () => ParentalPlan.save(
        person(id: 'a;rm -rf'),
        const RouterConfigs(),
        'wan',
      ),
      throwsFormatException,
    );
    expect(
      () => ParentalPlan.save(
        person(macs: const ['nope']),
        const RouterConfigs(),
        'wan',
      ),
      throwsFormatException,
    );
    expect(
      () => ParentalPlan.save(
        person(
          filter: ContentFilterDns.custom,
          custom: const ['1.1.1.1; reboot'],
        ),
        const RouterConfigs(),
        'wan',
      ),
      throwsFormatException,
    );
    expect(
      () => ParentalPlan.remove('A B', const RouterConfigs()),
      throwsFormatException,
    );
  });
}
