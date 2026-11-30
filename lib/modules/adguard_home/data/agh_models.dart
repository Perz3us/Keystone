// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/read.dart';

enum AghPeriod {
  day(Duration(hours: 24)),
  week(Duration(days: 7)),
  month(Duration(days: 30)),
  all(null);

  const AghPeriod(this.recent);

  final Duration? recent;
}

enum AghProtection { enabled, paused, disabled }

DateTime? _until(Object? value) {
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(
      value > 100000000000 ? value.toInt() : (value * 1000).toInt(),
    );
  }
  if (value is String && value.isNotEmpty) {
    final number = num.tryParse(value);
    return number != null ? _until(number) : DateTime.tryParse(value);
  }
  return null;
}

class AghStatus {
  const AghStatus({
    required this.running,
    required this.protection,
    required this.pausedUntil,
    required this.version,
    required this.dnsPort,
    required this.httpPort,
    required this.dnsServers,
  });

  factory AghStatus.fromJson(Map<String, Object?> json, {DateTime? now}) {
    now ??= DateTime.now();
    final version = readString(json['version']);
    var protection = AghProtection.enabled;
    DateTime? pausedUntil;
    if (readBool(json['protection_enabled']) == false) {
      protection = AghProtection.disabled;
      final left = readInt(json['protection_disabled_duration']);
      final until = _until(json['protection_disabled_until']);
      if (left != null && left > 0) {
        pausedUntil = now.add(Duration(milliseconds: left));
      } else if (until != null && until.isAfter(now)) {
        pausedUntil = until;
      }
      if (pausedUntil != null) protection = AghProtection.paused;
    }
    return AghStatus(
      running: readBool(json['running']) ?? true,
      protection: protection,
      pausedUntil: pausedUntil,
      version: version == null || version.isEmpty ? 'Unknown' : version,
      dnsPort: readInt(json['dns_port']) ?? 53,
      httpPort: readInt(json['http_port']) ?? 3000,
      dnsServers: readStrings(json['dns_addresses']),
    );
  }

  static bool isGenuine(Object? json) {
    if (json is! Map) return false;
    final version = json['version'];
    final signs = [
      json['protection_enabled'] is bool,
      json['dns_port'] is num,
      json['dns_addresses'] is List,
      json['running'] is bool,
      json['http_port'] is num,
      version is String &&
          version.isNotEmpty &&
          (version.startsWith('v') || RegExp(r'\d+\.\d+').hasMatch(version)),
    ];
    return signs.where((sign) => sign).length >= 2;
  }

  final bool running;
  final AghProtection protection;
  final DateTime? pausedUntil;
  final String version;
  final int dnsPort;
  final int httpPort;
  final List<String> dnsServers;

  bool get enabled => protection == AghProtection.enabled;

  Map<String, Object?> toJson() => <String, Object?>{
    'running': running,
    'protection_enabled': enabled,
    'protection_disabled_until': pausedUntil?.millisecondsSinceEpoch,
    'version': version,
    'dns_port': dnsPort,
    'http_port': httpPort,
    'dns_addresses': dnsServers,
  };
}

class AghTop {
  const AghTop(this.name, this.count);

  final String name;
  final int count;

  static List<AghTop> list(Object? value) {
    if (value is! List) return const <AghTop>[];
    final out = <AghTop>[];
    for (final item in value) {
      if (item is! Map) continue;
      final named = [
        'domain',
        'host',
        'ip',
        'IP',
        'name',
      ].map((key) => item[key]).whereType<String>().firstOrNull;
      if (named != null && item.containsKey('count')) {
        out.add(AghTop(named, readInt(item['count']) ?? 0));
      } else if (item.length == 1 && !item.containsKey('count')) {
        final entry = item.entries.first;
        out.add(AghTop('${entry.key}', readInt(entry.value) ?? 0));
      }
    }
    return out;
  }

  Map<String, Object?> toJson() => <String, Object?>{name: count};
}

class AghStats {
  const AghStats({
    required this.queries,
    required this.blocked,
    required this.avgMs,
    required this.topQueried,
    required this.topBlocked,
    required this.topClients,
  });

  factory AghStats.fromJson(Map<String, Object?> json) {
    final seconds = readDouble(json['avg_processing_time']) ?? 0;
    return AghStats(
      queries: readInt(json['num_dns_queries']) ?? 0,
      blocked: readInt(json['num_blocked_filtering']) ?? 0,
      avgMs: seconds * 1000,
      topQueried: AghTop.list(json['top_queried_domains']),
      topBlocked: AghTop.list(json['top_blocked_domains']),
      topClients: AghTop.list(json['top_clients']),
    );
  }

  final int queries;
  final int blocked;
  final double avgMs;
  final List<AghTop> topQueried;
  final List<AghTop> topBlocked;
  final List<AghTop> topClients;

  double get blockRate {
    if (queries <= 0 || blocked <= 0) return 0;
    return (blocked / queries * 100).clamp(0, 100).toDouble();
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'num_dns_queries': queries,
    'num_blocked_filtering': blocked,
    'avg_processing_time': avgMs / 1000,
    'top_queried_domains': [for (final t in topQueried) t.toJson()],
    'top_blocked_domains': [for (final t in topBlocked) t.toJson()],
    'top_clients': [for (final t in topClients) t.toJson()],
  };
}

class AghFilterList {
  const AghFilterList({
    required this.id,
    required this.name,
    required this.url,
    required this.enabled,
    required this.rules,
    required this.updated,
    required this.allow,
  });

  factory AghFilterList.fromJson(Map<String, Object?> json, {bool? allow}) {
    return AghFilterList(
      id: readInt(json['id']) ?? 0,
      name: readString(json['name']) ?? '',
      url: readString(json['url']) ?? '',
      enabled: readBool(json['enabled']) ?? false,
      rules: readInt(json['rules_count']) ?? 0,
      updated: readString(json['last_updated']),
      allow: allow ?? json['allow'] == true,
    );
  }

  final int id;
  final String name;
  final String url;
  final bool enabled;
  final int rules;
  final String? updated;
  final bool allow;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'url': url,
    'enabled': enabled,
    'rules_count': rules,
    'last_updated': updated,
    'allow': allow,
  };
}

class AghFiltering {
  const AghFiltering({
    required this.blocklists,
    required this.allowlists,
    required this.customRules,
  });

  factory AghFiltering.fromJson(Map<String, Object?> json) {
    List<AghFilterList> lists(Object? value, bool allow) => [
      if (value is List)
        for (final item in value)
          if (item is Map)
            AghFilterList.fromJson(
              Map<String, Object?>.from(item),
              allow: allow,
            ),
    ];
    return AghFiltering(
      blocklists: lists(json['filters'], false),
      allowlists: lists(json['whitelist_filters'], true),
      customRules: readStrings(json['user_rules']),
    );
  }

  final List<AghFilterList> blocklists;
  final List<AghFilterList> allowlists;
  final List<String> customRules;

  int get enabledBlocklists => blocklists.where((l) => l.enabled).length;

  int get totalRules =>
      [
        ...blocklists,
        ...allowlists,
      ].where((l) => l.enabled).fold(0, (sum, l) => sum + l.rules) +
      customRules.length;

  Map<String, Object?> toJson() => <String, Object?>{
    'filters': [for (final l in blocklists) l.toJson()],
    'whitelist_filters': [for (final l in allowlists) l.toJson()],
    'user_rules': customRules,
  };
}

class AghOverview {
  const AghOverview({
    required this.status,
    this.stats,
    this.filtering,
    this.statsError,
    this.filterError,
  });

  factory AghOverview.fromJson(Map<String, Object?> json) {
    Map<String, Object?>? part(String key) {
      final value = readMap(json[key]);
      return value == null ? null : Map<String, Object?>.from(value);
    }

    final stats = part('stats');
    final filtering = part('filtering');
    return AghOverview(
      status: AghStatus.fromJson(part('status') ?? const {}),
      stats: stats == null ? null : AghStats.fromJson(stats),
      filtering: filtering == null ? null : AghFiltering.fromJson(filtering),
    );
  }

  final AghStatus status;
  final AghStats? stats;
  final AghFiltering? filtering;
  final String? statsError;
  final String? filterError;

  Map<String, Object?> toJson() => <String, Object?>{
    'status': status.toJson(),
    'stats': ?stats?.toJson(),
    'filtering': ?filtering?.toJson(),
  };
}
