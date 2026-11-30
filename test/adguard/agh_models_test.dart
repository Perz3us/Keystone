// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/adguard_home/data/adguard_profile.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';

final DateTime _now = DateTime(2026, 11, 28, 12);

AghStatus _status(Map<String, Object?> json) =>
    AghStatus.fromJson(json, now: _now);

void main() {
  group('protection', () {
    test('enabled', () {
      final s = _status({'protection_enabled': true});
      expect(s.protection, AghProtection.enabled);
      expect(s.pausedUntil, isNull);
    });

    test('a duration in ms pauses', () {
      final s = _status({
        'protection_enabled': false,
        'protection_disabled_duration': 90000,
      });
      expect(s.protection, AghProtection.paused);
      expect(s.pausedUntil, _now.add(const Duration(seconds: 90)));
    });

    test('duration wins over until', () {
      final s = _status({
        'protection_enabled': false,
        'protection_disabled_duration': 60000,
        'protection_disabled_until': _now
            .add(const Duration(hours: 5))
            .toIso8601String(),
      });
      expect(s.pausedUntil, _now.add(const Duration(minutes: 1)));
    });

    test('a future until pauses, in ISO, epoch seconds and epoch ms', () {
      final at = _now.add(const Duration(minutes: 10));
      for (final value in [
        at.toIso8601String(),
        at.millisecondsSinceEpoch ~/ 1000,
        at.millisecondsSinceEpoch,
      ]) {
        final s = _status({
          'protection_enabled': false,
          'protection_disabled_until': value,
        });
        expect(s.protection, AghProtection.paused, reason: '$value');
        expect(s.pausedUntil!.difference(_now).inMinutes, 10);
      }
    });

    test('a past, missing or invalid until is just disabled', () {
      for (final until in [
        _now.subtract(const Duration(minutes: 1)).toIso8601String(),
        null,
        'soon',
        '',
      ]) {
        final s = _status({
          'protection_enabled': false,
          'protection_disabled_until': until,
        });
        expect(s.protection, AghProtection.disabled, reason: '$until');
        expect(s.pausedUntil, isNull);
      }
    });
  });

  group('genuine status', () {
    test('accepts real shapes', () {
      expect(
        AghStatus.isGenuine({
          'protection_enabled': true,
          'dns_port': 53,
          'version': 'v0.107.52',
        }),
        isTrue,
      );
      expect(
        AghStatus.isGenuine({'running': true, 'version': '0.107.1'}),
        isTrue,
      );
    });

    test('rejects the rest', () {
      expect(AghStatus.isGenuine(null), isFalse);
      expect(AghStatus.isGenuine('<html>'), isFalse);
      expect(AghStatus.isGenuine({'a': 1, 'b': 2}), isFalse);
      expect(AghStatus.isGenuine({'running': true}), isFalse);
      expect(AghStatus.isGenuine({'version': 'v1.2.3'}), isFalse);
    });

    test('defaults on an empty map', () {
      final s = _status({});
      expect(s.version, 'Unknown');
      expect(s.dnsPort, 53);
      expect(s.httpPort, 3000);
      expect(s.running, isTrue);
    });
  });

  group('stats', () {
    test('block rate edges', () {
      AghStats make(int q, int b) =>
          AghStats.fromJson({'num_dns_queries': q, 'num_blocked_filtering': b});
      expect(make(0, 5).blockRate, 0);
      expect(make(10, 0).blockRate, 0);
      expect(make(10, 20).blockRate, 100);
      expect(make(200, 50).blockRate, 25);
    });

    test('top lists in both shapes, junk skipped', () {
      final s = AghStats.fromJson({
        'top_queried_domains': [
          {'a.com': 5},
          {'b.com': '7'},
          'junk',
          {'x': 1, 'y': 2},
        ],
        'top_blocked_domains': [
          {'domain': 'c.com', 'count': 3},
          {'host': 'd.com', 'count': 2},
          {'count': 9},
        ],
        'top_clients': [
          {'IP': '1.2.3.4', 'count': 8},
          {'name': 'phone', 'count': 1},
        ],
      });
      expect(s.topQueried.map((t) => (t.name, t.count)), [
        ('a.com', 5),
        ('b.com', 7),
      ]);
      expect(s.topBlocked.map((t) => t.name), ['c.com', 'd.com']);
      expect(s.topClients.map((t) => t.name), ['1.2.3.4', 'phone']);
    });

    test('totals do not come from the trend lists', () {
      final s = AghStats.fromJson({
        'num_dns_queries': 40,
        'dns_queries': [1, 2, 3],
        'blocked_filtering': [9, 9],
        'num_blocked_filtering': 4,
      });
      expect(s.queries, 40);
      expect(s.blocked, 4);
    });

    test('average time seconds become ms', () {
      final s = AghStats.fromJson({'avg_processing_time': 0.015});
      expect(s.avgMs, closeTo(15, 1e-9));
    });
  });

  group('filtering', () {
    test('sums enabled lists and user rules, skips junk', () {
      final f = AghFiltering.fromJson({
        'filters': [
          {
            'id': 1,
            'name': 'A',
            'url': 'https://a',
            'enabled': true,
            'rules_count': 100,
          },
          {
            'id': 2,
            'name': 'B',
            'url': 'https://b',
            'enabled': false,
            'rules_count': 50,
          },
          'junk',
        ],
        'whitelist_filters': [
          {
            'id': 3,
            'name': 'C',
            'url': 'https://c',
            'enabled': true,
            'rules_count': 7,
          },
        ],
        'user_rules': ['||x^', '@@||y^'],
      });
      expect(f.blocklists, hasLength(2));
      expect(f.allowlists.single.allow, isTrue);
      expect(f.enabledBlocklists, 1);
      expect(f.totalRules, 100 + 7 + 2);
    });

    test('missing lists are empty', () {
      final f = AghFiltering.fromJson({});
      expect(f.blocklists, isEmpty);
      expect(f.allowlists, isEmpty);
      expect(f.totalRules, 0);
    });
  });

  test('an overview survives the cache round trip', () {
    final overview = AghOverview(
      status: AghStatus.fromJson({
        'protection_enabled': false,
        'protection_disabled_duration': 600000,
        'version': 'v0.107.0',
      }),
      stats: AghStats.fromJson({
        'num_dns_queries': 9,
        'top_clients': [
          {'1.1.1.1': 3},
        ],
      }),
      filtering: AghFiltering.fromJson({
        'user_rules': ['a'],
      }),
    );
    final back = AghOverview.fromJson(overview.toJson());
    expect(back.status.protection, AghProtection.paused);
    expect(back.status.version, 'v0.107.0');
    expect(back.stats!.queries, 9);
    expect(back.stats!.topClients.single.count, 3);
    expect(back.filtering!.customRules, ['a']);
  });

  group('profile', () {
    test('json round trip with the stored keys', () {
      final json = {
        'id': 'ext_1',
        'name': 'Pi',
        'type': 'externalHost',
        'host': '192.168.1.9',
        'port': 8080,
        'use_https': true,
      };
      final p = AghServer.fromJson(json);
      expect(p.toJson(), json);
    });

    test('local keeps router_id, external drops it', () {
      final local = AghServer.onRouter(routerId: 'r1', address: '10.0.0.1');
      expect(local.id, 'local_r1');
      expect(local.label, 'Router (10.0.0.1)');
      expect(local.toJson()['router_id'], 'r1');
      expect(local.toJson()['type'], 'localRouter');
      expect(
        AghServer.remote(
          label: 'x',
          address: 'h',
        ).toJson().containsKey('router_id'),
        isFalse,
      );
    });

    test('missing fields read as defaults and copyWith moves the router', () {
      final p = AghServer.fromJson({'id': 'a'});
      expect(p.port, 3000);
      expect(p.secure, isFalse);
      expect(p.label, '');
      final moved = AghServer.onRouter(
        routerId: 'r1',
        address: 'h',
      ).withChanges(routerId: 'r2');
      expect(moved.routerId, 'r2');
      expect(moved, isNot(AghServer.onRouter(routerId: 'r1', address: 'h')));
    });
  });

  test('credentials never print the password', () {
    const creds = AghCreds('admin', 'hunter2');
    expect('$creds', isNot(contains('hunter2')));
    expect(creds.header, startsWith('Basic '));
  });
}
