// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart'
    show parseMac;

import 'parental_models.dart';

sealed class UciOp {
  const UciOp(this.config);
  final String config;
}

class AddSection extends UciOp {
  const AddSection(super.config, this.type, this.name, this.values);
  final String type;
  final String name;
  final Map<String, Object?> values;
}

class SetOptions extends UciOp {
  const SetOptions(super.config, this.section, this.values);
  final String section;
  final Map<String, Object?> values;
}

class DropSection extends UciOp {
  const DropSection(super.config, this.section);
  final String section;
}

class DropOptions extends UciOp {
  const DropOptions(super.config, this.section, this.options);
  final String section;
  final List<String> options;
}

class OrderFirst extends UciOp {
  const OrderFirst(super.config, this.sections);
  final List<String> sections;
}

class RouterConfigs {
  const RouterConfigs({
    this.parental = const {},
    this.firewall = const {},
    this.dhcp = const {},
  });

  final Map<String, Object?> parental;
  final Map<String, Object?> firewall;
  final Map<String, Object?> dhcp;
}

final _idShape = RegExp(r'^[a-z0-9_]{1,32}$');

String checkedId(String id) {
  if (!_idShape.hasMatch(id)) {
    throw const FormatException(
      "That person's id can't be used on the router.",
    );
  }
  return id;
}

List<String> checkedMacs(List<String> macs) {
  final out = <String>[];
  for (final m in macs) {
    final mac = parseMac(m)?.toLowerCase();
    if (mac == null) throw FormatException("$m isn't a device address.");
    if (!out.contains(mac)) out.add(mac);
  }
  return out;
}

List<String> checkedServers(List<String> servers) {
  for (final s in servers) {
    if (InternetAddress.tryParse(s) == null) {
      throw FormatException("$s isn't an IP address.");
    }
  }
  return servers;
}

List<String> ruleNames(String sec) => [
  'parental_pause_$sec',
  'parental_sched_${sec}_1',
  'parental_sched_${sec}_2',
  'parental_dns_redir_$sec',
  'parental_dns_redir6_$sec',
  'parental_dot_block_$sec',
  'parental_dns_block6_$sec',
  'parental_dns_in6_$sec',
];

String _clock(int h, int m) =>
    '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:00';

String _days(Iterable<Weekday> days) => [
  for (final d in Weekday.values)
    if (days.contains(d)) d.abbr,
].join(' ');

class ParentalPlan {
  ParentalPlan(this.have, this.wanZone);

  final RouterConfigs have;
  final String wanZone;
  final ops = <UciOp>[];

  static String _flat(Object? v) =>
      v is List ? v.map((e) => '$e').join('\n') : '${v ?? ''}';

  static bool _same(Object? old, String type, Map<String, Object?> values) {
    if (old is! Map || old['.type'] != type) return false;
    final keys = {
      for (final k in old.keys)
        if (!'$k'.startsWith('.')) '$k',
    };
    if (keys.length != values.length || !keys.containsAll(values.keys)) {
      return false;
    }
    return values.entries.every((e) => _flat(old[e.key]) == _flat(e.value));
  }

  void _fresh(
    String config,
    Map<String, Object?> sections,
    String type,
    String name,
    Map<String, Object?> values,
  ) {
    if (_same(sections[name], type, values)) return;
    if (sections.containsKey(name)) ops.add(DropSection(config, name));
    ops.add(AddSection(config, type, name, values));
  }

  void _gone(String config, Map<String, Object?> sections, String name) {
    if (sections.containsKey(name)) ops.add(DropSection(config, name));
  }

  Map<String, Object?> _block(
    String name,
    List<String> macs,
    Map<String, Object?> extra,
  ) => {
    'name': name,
    'src': 'lan',
    'src_mac': macs,
    ...extra,
    'target': 'REJECT',
    'enabled': '1',
  };

  static List<UciOp> save(KidProfile p, RouterConfigs have, String wanZone) {
    final plan = ParentalPlan(have, wanZone);
    plan._save(p);
    return plan.ops;
  }

  static List<UciOp> remove(String id, RouterConfigs have) {
    final plan = ParentalPlan(have, 'wan');
    final sec = checkedId(id);
    plan._gone('parental', have.parental, sec);
    for (final r in ruleNames(sec)) {
      plan._gone('firewall', have.firewall, r);
    }
    plan._dhcpOff(sec);
    return plan.ops;
  }

  void _save(KidProfile p) {
    final sec = checkedId(p.id);
    final macs = checkedMacs(p.macs);
    final servers = checkedServers(p.dnsServers);
    final custom = checkedServers(p.ownDns);
    final s = p.schedule;
    final fw = have.firewall;
    _fresh('parental', have.parental, 'profile', sec, {
      'name': p.name,
      'icon': p.icon,
      'color': p.color,
      'is_paused': p.paused ? '1' : '0',
      'is_enabled': p.active ? '1' : '0',
      'content_filter': p.contentFilter.stored,
      if (macs.isNotEmpty) 'mac': macs,
      if (custom.isNotEmpty) 'custom_dns': custom,
      'schedule_enabled': p.hasSchedule ? '1' : '0',
      'schedule_block_hour': '${s?.fromHour ?? 22}',
      'schedule_block_min': '${s?.fromMinute ?? 0}',
      'schedule_resume_hour': '${s?.toHour ?? 7}',
      'schedule_resume_min': '${s?.toMinute ?? 0}',
      if (s != null && s.days.isNotEmpty)
        'schedule_days': _days(s.days).split(' '),
      'daily_time_limit_minutes': '${p.hasLimit ? p.dailyMinutes : 0}',
      'pause_expires_at':
          '${p.pausedUntil == null ? 0 : p.pausedUntil!.millisecondsSinceEpoch ~/ 1000}',
    });

    final live = p.active && macs.isNotEmpty;
    final placed = <String>[];
    void rule(
      String name,
      Map<String, Object?> values, {
      String type = 'rule',
    }) {
      _fresh('firewall', fw, type, name, values);
      placed.add(name);
    }

    final names = ruleNames(sec);
    if (live && p.paused) {
      rule(names[0], _block(names[0], macs, {'dest': wanZone}));
    } else {
      _gone('firewall', fw, names[0]);
    }

    if (live && p.hasSchedule) {
      final off = _clock(s!.fromHour, s.fromMinute);
      final on = _clock(s.toHour, s.toMinute);
      final sameDay =
          s.fromHour * 60 + s.fromMinute < s.toHour * 60 + s.toMinute;
      rule(
        names[1],
        _block(names[1], macs, {
          'dest': wanZone,
          'start_time': off,
          'stop_time': sameDay ? on : '23:59:59',
          'weekdays': _days(s.days),
        }),
      );
      if (sameDay) {
        _gone('firewall', fw, names[2]);
      } else {
        rule(
          names[2],
          _block(names[2], macs, {
            'dest': wanZone,
            'start_time': '00:00:00',
            'stop_time': on,
            'weekdays': _days(s.days.map((d) => d.following)),
          }),
        );
      }
    } else {
      _gone('firewall', fw, names[1]);
      _gone('firewall', fw, names[2]);
    }

    final filtering = live && p.hasContentFilter && servers.isNotEmpty;
    if (filtering) {
      final v4 = servers.firstWhere(
        (ip) => !ip.contains(':'),
        orElse: () => '',
      );
      final v6 = servers.firstWhere((ip) => ip.contains(':'), orElse: () => '');
      rule(names[3], {
        'name': names[3],
        'src': 'lan',
        'dest': wanZone,
        'proto': 'tcp udp',
        'src_dport': '53',
        'src_mac': macs,
        if (v4.isNotEmpty) 'dest_ip': v4,
        'dest_port': '53',
        'target': 'DNAT',
      }, type: 'redirect');
      rule(
        names[5],
        _block(names[5], macs, {
          'dest': wanZone,
          'proto': 'tcp',
          'dest_port': '853',
        }),
      );
      if (v6.isNotEmpty) {
        rule(names[4], {
          'name': names[4],
          'src': 'lan',
          'dest': wanZone,
          'proto': 'tcp udp',
          'family': 'ipv6',
          'src_dport': '53',
          'src_mac': macs,
          'dest_ip': v6,
          'dest_port': '53',
          'target': 'DNAT',
        }, type: 'redirect');
        _gone('firewall', fw, names[6]);
        _gone('firewall', fw, names[7]);
      } else {
        _gone('firewall', fw, names[4]);
        const dns6 = {'proto': 'tcp udp', 'family': 'ipv6', 'dest_port': '53'};
        rule(names[6], _block(names[6], macs, {'dest': '*', ...dns6}));
        rule(names[7], _block(names[7], macs, dns6));
      }
      _dhcpOn(sec, macs, servers);
    } else {
      for (final n in names.sublist(3)) {
        _gone('firewall', fw, n);
      }
      _dhcpOff(sec);
    }
    final added = ops.any((o) => o is AddSection && o.config == 'firewall');
    if (added && placed.isNotEmpty) {
      ops.add(OrderFirst('firewall', placed.reversed.toList()));
    }
  }

  Iterable<MapEntry<String, Map>> get _hosts sync* {
    for (final e in have.dhcp.entries) {
      final v = e.value;
      if (v is Map && v['.type'] == 'host') yield MapEntry(e.key, v);
    }
  }

  void _dhcpOn(String sec, List<String> macs, List<String> servers) {
    final tag = 'p_tag_$sec';
    _fresh('dhcp', have.dhcp, 'tag', tag, {
      'dhcp_option': ['6,${servers.join(',')}'],
    });
    for (final mac in macs) {
      String? found;
      for (final h in _hosts) {
        final listed = h.value['mac'];
        final all = listed is List
            ? listed.map((e) => '$e')
            : ['${listed ?? ''}'];
        if (all.any(
          (m) => m.toLowerCase().split(RegExp(r'\s+')).contains(mac),
        )) {
          found = h.key;
          break;
        }
      }
      if (found != null) {
        if (have.dhcp[found] is Map &&
            (have.dhcp[found] as Map)['tag'] == tag) {
          continue;
        }
        ops.add(SetOptions('dhcp', found, {'tag': tag}));
      } else {
        ops.add(
          AddSection('dhcp', 'host', 'p_host_${mac.replaceAll(':', '_')}', {
            'mac': mac,
            'name': 'p_${mac.replaceAll(':', '-')}',
            'tag': tag,
          }),
        );
      }
    }
    for (final h in _hosts) {
      final listed = h.value['mac'];
      final all =
          (listed is List ? listed.map((e) => '$e') : ['${listed ?? ''}'])
              .expand((m) => m.toLowerCase().split(RegExp(r'\s+')));
      if (h.value['tag'] == tag && !all.any(macs.contains)) {
        ops.add(DropOptions('dhcp', h.key, const ['tag']));
      }
    }
  }

  void _dhcpOff(String sec) {
    final tag = 'p_tag_$sec';
    _gone('dhcp', have.dhcp, tag);
    for (final h in _hosts) {
      if (h.value['tag'] == tag) {
        ops.add(DropOptions('dhcp', h.key, const ['tag']));
      }
    }
  }
}

bool touchesDhcp(List<UciOp> ops) => ops.any((o) => o.config == 'dhcp');
