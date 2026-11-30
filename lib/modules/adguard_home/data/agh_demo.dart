// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';

const Duration _delay = Duration(milliseconds: 300);

class AghDemo implements AghApi {
  AghProtection _protection = AghProtection.enabled;
  DateTime? _pausedUntil;
  @override
  void close() {}
  List<String> _rules = const [
    '||tracker.example.com^',
    '||ads.demo-site.test^',
    '@@||school.demo-site.test^',
  ];
  List<AghFilterList> _blocklists = [
    const AghFilterList(
      id: 1,
      name: 'AdGuard DNS filter',
      url:
          'https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt',
      enabled: true,
      rules: 65000,
      updated: '2026-10-07T12:00:00Z',
      allow: false,
    ),
    const AghFilterList(
      id: 2,
      name: 'AdAway Default Blocklist',
      url: 'https://adaway.org/hosts.txt',
      enabled: true,
      rules: 12500,
      updated: '2026-10-06T08:00:00Z',
      allow: false,
    ),
  ];
  List<AghFilterList> _allowlists = [];
  int _nextId = 3;

  @override
  bool get https => false;

  @override
  bool get needsSignIn => false;

  @override
  Future<void> signIn(AghCreds next) async {}

  @override
  Future<AghStatus> status() async => AghStatus(
    running: true,
    protection: _protection,
    pausedUntil: _pausedUntil,
    version: 'v0.107.52',
    dnsPort: 53,
    httpPort: 3000,
    dnsServers: const ['192.168.1.1', '127.0.0.1'],
  );

  @override
  Future<AghStats> stats(AghPeriod period) async => const AghStats(
    queries: 34812,
    blocked: 5219,
    avgMs: 15,
    topQueried: [
      AghTop('gateway.icloud.com', 4892),
      AghTop('google.com', 3210),
      AghTop('connectivitycheck.android.com', 2154),
    ],
    topBlocked: [
      AghTop('ads.google.com', 1840),
      AghTop('analytics.facebook.com', 1210),
      AghTop('telemetry.microsoft.com', 852),
    ],
    topClients: [
      AghTop('192.168.1.100', 12450),
      AghTop('192.168.1.105', 9820),
      AghTop('192.168.1.142', 4210),
    ],
  );

  @override
  Future<AghFiltering> filtering() async => AghFiltering(
    blocklists: _blocklists,
    allowlists: _allowlists,
    customRules: _rules,
  );

  @override
  Future<String?> setProtection(bool enabled, {Duration? pause}) async {
    await Future<void>.delayed(_delay);
    final timed = pause != null && pause > Duration.zero;
    _protection = enabled
        ? AghProtection.enabled
        : timed
        ? AghProtection.paused
        : AghProtection.disabled;
    _pausedUntil = timed ? DateTime.now().add(pause) : null;
    return null;
  }

  @override
  Future<void> setRules(List<String> rules) async {
    await Future<void>.delayed(_delay);
    _rules = rules;
  }

  @override
  Future<void> addFilterList(
    String name,
    String url, {
    required bool allow,
  }) async {
    await Future<void>.delayed(_delay);
    final added = AghFilterList(
      id: _nextId++,
      name: name,
      url: url,
      enabled: true,
      rules: 0,
      updated: null,
      allow: allow,
    );
    if (allow) {
      _allowlists = [..._allowlists, added];
    } else {
      _blocklists = [..._blocklists, added];
    }
  }

  List<AghFilterList> _edit(
    List<AghFilterList> lists,
    String url,
    AghFilterList? Function(AghFilterList list) change,
  ) => [
    for (final list in lists)
      if (list.url != url) list else ?change(list),
  ];

  @override
  Future<void> updateFilterList(
    String url, {
    required String name,
    required String newUrl,
    required bool enabled,
    required bool allow,
  }) async {
    await Future<void>.delayed(_delay);
    AghFilterList change(AghFilterList l) => AghFilterList(
      id: l.id,
      name: name,
      url: newUrl,
      enabled: enabled,
      rules: l.rules,
      updated: l.updated,
      allow: l.allow,
    );
    if (allow) {
      _allowlists = _edit(_allowlists, url, change);
    } else {
      _blocklists = _edit(_blocklists, url, change);
    }
  }

  @override
  Future<void> removeFilterList(String url, {required bool allow}) async {
    await Future<void>.delayed(_delay);
    if (allow) {
      _allowlists = _edit(_allowlists, url, (_) => null);
    } else {
      _blocklists = _edit(_blocklists, url, (_) => null);
    }
  }

  @override
  Future<void> refreshFilterLists() async {
    await Future<void>.delayed(_delay);
    final now = DateTime.now().toUtc().toIso8601String();
    AghFilterList touch(AghFilterList l) => AghFilterList(
      id: l.id,
      name: l.name,
      url: l.url,
      enabled: l.enabled,
      rules: l.rules,
      updated: now,
      allow: l.allow,
    );
    _blocklists = [for (final l in _blocklists) touch(l)];
    _allowlists = [for (final l in _allowlists) touch(l)];
  }

  @override
  Future<List<String>> upstreams() async => const ['1.1.1.1', '8.8.8.8'];
}
