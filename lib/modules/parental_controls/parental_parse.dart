// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'parental_models.dart';

bool _on(Object? v, bool fallback) {
  if (v == null) return fallback;
  if (v is bool) return v;
  final t = v.toString().trim().toLowerCase();
  if (t == '1' || t == 'true' || t == 'yes' || t == 'on') return true;
  if (t == '0' || t == 'false' || t == 'no' || t == 'off') return false;
  return fallback;
}

int? _int(Object? v) =>
    v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim());

List<String> _words(Object? v) {
  if (v is List) {
    return [for (final e in v) '$e'.trim()]..removeWhere((e) => e.isEmpty);
  }
  if (v is String) {
    return v.split(RegExp(r'\s+'))..removeWhere((e) => e.isEmpty);
  }
  return const [];
}

DateTime? readExpiry(Object? v) {
  final n = _int(v);
  if (n != null) {
    if (n <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      n <= 100000000000 ? n * 1000 : n,
      isUtc: true,
    );
  }
  final text = v?.toString() ?? '';
  return text.isEmpty ? null : DateTime.tryParse(text)?.toUtc();
}

BlockWindow? _schedule(Map<String, Object?> s) {
  final nested = s['schedule'];
  if (nested is Map) {
    final m = Map<String, Object?>.from(nested);
    return BlockWindow(
      days: {for (final d in _words(m['active_days'])) ?WeekdayText.parse(d)},
      fromHour: _int(m['block_hour']) ?? 22,
      fromMinute: _int(m['block_minute']) ?? 0,
      toHour: _int(m['resume_hour']) ?? 7,
      toMinute: _int(m['resume_minute']) ?? 0,
      enabled: _on(m['enabled'], true),
    );
  }
  if (s['schedule_enabled'] == null) return null;
  final days = {
    for (final d in _words(s['schedule_days'])) ?WeekdayText.parse(d),
  };
  return BlockWindow(
    days: days.isEmpty ? Weekday.values.toSet() : days,
    fromHour: _int(s['schedule_block_hour']) ?? 22,
    fromMinute: _int(s['schedule_block_min']) ?? 0,
    toHour: _int(s['schedule_resume_hour']) ?? 7,
    toMinute: _int(s['schedule_resume_min']) ?? 0,
    enabled: _on(s['schedule_enabled'], false),
  );
}

KidProfile profileFrom(Map<String, Object?> s, String id) {
  final limit = _int(s['daily_time_limit_minutes']);
  return KidProfile(
    id: '${s['id'] ?? id}',
    name: '${s['name'] ?? 'Profile'}',
    icon: '${s['icon'] ?? ''}',
    color: '${s['color'] ?? '#F97316'}',
    macs: _words(s['mac'] ?? s['mac_addresses']),
    paused: _on(s['is_paused'], false),
    active: _on(s['is_enabled'], true),
    pausedUntil: readExpiry(s['pause_expires_at']),
    schedule: _schedule(s),
    dailyMinutes: limit != null && limit > 0 ? limit : null,
    contentFilter: ContentFilterDns.from(s['content_filter']?.toString()),
    ownDns: _words(s['custom_dns'] ?? s['custom_dns_servers']),
  );
}

List<KidProfile> parseProfiles(Map<String, Object?>? config) => [
  for (final e in (config ?? const <String, Object?>{}).entries)
    if (e.value is Map && (e.value as Map)['.type'] == 'profile')
      profileFrom(Map<String, Object?>.from(e.value as Map), e.key),
];

({String day, int minutes})? usedEntry(String text) {
  final m = RegExp(r'^(\d{8}):(\d+)$').firstMatch(text.trim());
  return m == null ? null : (day: m[1]!, minutes: int.parse(m[2]!));
}

String? routerDay(Object? localtime) {
  final n = localtime is num
      ? localtime.toInt()
      : int.tryParse('${localtime ?? ''}');
  if (n == null || n <= 0) return null;
  final d = DateTime.fromMillisecondsSinceEpoch(n * 1000, isUtc: true);
  return '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
}

Map<String, int> usedToday(Map<String, String> files, String? day) {
  final entries = {for (final e in files.entries) e.key: ?usedEntry(e.value)};
  final today =
      day ??
      (entries.isEmpty
          ? null
          : entries.values
                .map((u) => u.day)
                .reduce((a, b) => a.compareTo(b) >= 0 ? a : b));
  return {
    for (final e in entries.entries)
      if (e.value.day == today) e.key: e.value.minutes,
  };
}

Map<String, Object?> _store(String? raw) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final v = jsonDecode(raw);
    return v is Map ? Map<String, Object?>.from(v) : {};
  } catch (_) {
    return {};
  }
}

List<ProfileEvent> readActivity(String? raw) {
  final out = <ProfileEvent>[];
  final list = _store(raw)['activity_log'];
  if (list is! List) return out;
  for (final e in list) {
    if (e is! Map) continue;
    final at = DateTime.tryParse('${e['timestamp'] ?? ''}');
    if (at == null) continue;
    out.add(
      ProfileEvent(
        ownerId: '${e['profile_id'] ?? ''}',
        ownerName: '${e['profile_name'] ?? ''}',
        kind: ProfileEventKind.values.firstWhere(
          (t) => t.name == e['event_type'],
          orElse: () => ProfileEventKind.profileUpdated,
        ),
        at: at.toUtc(),
        note: e['detail']?.toString(),
      ),
    );
  }
  out.sort((a, b) => b.at.compareTo(a.at));
  return out.take(100).toList();
}

List<KidProfile> oldLocalProfiles(String? raw) {
  final list = _store(raw)['profiles'];
  if (list is! List) return const [];
  return [
    for (final e in list)
      if (e is Map && e['id'] != null)
        profileFrom(Map<String, Object?>.from(e), '${e['id']}'),
  ];
}

String writeActivity(List<ProfileEvent> log) => jsonEncode({
  'activity_log': [
    for (final e in log.take(100))
      {
        'profile_id': e.ownerId,
        'profile_name': e.ownerName,
        'event_type': e.kind.name,
        'timestamp': e.at.toUtc().toIso8601String(),
        'detail': e.note,
      },
  ],
});
