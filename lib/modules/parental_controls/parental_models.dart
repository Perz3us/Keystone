// SPDX-License-Identifier: GPL-3.0-or-later

enum Weekday { monday, tuesday, wednesday, thursday, friday, saturday, sunday }

extension WeekdayText on Weekday {
  String get abbr =>
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][index];

  Weekday get following => Weekday.values[(index + 1) % 7];

  static Weekday? parse(String text) {
    final t = text.trim().toLowerCase();
    for (final d in Weekday.values) {
      if (t.length >= 3 && d.abbr.toLowerCase() == t.substring(0, 3)) {
        return d;
      }
    }
    final n = int.tryParse(t);
    return n != null && n >= 0 && n < 7 ? Weekday.values[n] : null;
  }
}

class BlockWindow {
  const BlockWindow({
    required this.days,
    required this.fromHour,
    required this.fromMinute,
    required this.toHour,
    required this.toMinute,
    this.enabled = true,
  });

  final Set<Weekday> days;
  final int fromHour;
  final int fromMinute;
  final int toHour;
  final int toMinute;
  final bool enabled;

  bool covers([DateTime? at]) {
    if (!enabled || days.isEmpty) return false;
    final t = (at ?? DateTime.now()).toLocal();
    final today = Weekday.values[t.weekday - 1];
    final yesterday = Weekday.values[(t.weekday + 5) % 7];
    final now = t.hour * 60 + t.minute;
    final off = fromHour * 60 + fromMinute;
    final on = toHour * 60 + toMinute;
    if (off == on) return days.contains(today);
    if (off < on) return days.contains(today) && now >= off && now < on;
    if (now >= off) return days.contains(today);
    return now < on && days.contains(yesterday);
  }

  BlockWindow copyWith({
    Set<Weekday>? days,
    int? fromHour,
    int? fromMinute,
    int? toHour,
    int? toMinute,
    bool? enabled,
  }) => BlockWindow(
    days: days ?? this.days,
    fromHour: fromHour ?? this.fromHour,
    fromMinute: fromMinute ?? this.fromMinute,
    toHour: toHour ?? this.toHour,
    toMinute: toMinute ?? this.toMinute,
    enabled: enabled ?? this.enabled,
  );
}

enum PauseDuration {
  fifteenMinutes,
  thirtyMinutes,
  oneHour,
  untilTomorrow,
  indefinite,
}

DateTime? pauseEnd(PauseDuration d, DateTime now) => switch (d) {
  PauseDuration.fifteenMinutes => now.add(const Duration(minutes: 15)),
  PauseDuration.thirtyMinutes => now.add(const Duration(minutes: 30)),
  PauseDuration.oneHour => now.add(const Duration(hours: 1)),
  PauseDuration.untilTomorrow => () {
    final l = now.toLocal();
    return DateTime(l.year, l.month, l.day + 1, 7);
  }(),
  PauseDuration.indefinite => null,
};

enum ContentFilterDns {
  none('none', []),
  cloudflareFamilySafe('cloudflare_family', ['1.1.1.3', '1.0.0.3']),
  openDnsFamilyShield('opendns_family', ['208.67.222.123', '208.67.220.123']),
  custom('custom', []);

  const ContentFilterDns(this.stored, this.servers);

  final String stored;
  final List<String> servers;

  static ContentFilterDns from(String? text) => ContentFilterDns.values
      .firstWhere((f) => f.stored == text, orElse: () => ContentFilterDns.none);
}

class KidProfile {
  const KidProfile({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.macs,
    this.paused = false,
    this.active = true,
    this.pausedUntil,
    this.schedule,
    this.dailyMinutes,
    this.contentFilter = ContentFilterDns.none,
    this.ownDns = const [],
  });

  final String id;
  final String name;
  final String icon;
  final String color;
  final List<String> macs;
  final bool paused;
  final bool active;
  final DateTime? pausedUntil;
  final BlockWindow? schedule;
  final int? dailyMinutes;
  final ContentFilterDns contentFilter;
  final List<String> ownDns;

  bool get hasDevices => macs.isNotEmpty;
  bool get hasSchedule =>
      schedule != null && schedule!.enabled && schedule!.days.isNotEmpty;
  bool get inQuietHours => hasSchedule && schedule!.covers();
  bool get hasLimit => (dailyMinutes ?? 0) > 0;
  bool get hasContentFilter => contentFilter != ContentFilterDns.none;
  bool limitReached([int? used]) => hasLimit && (used ?? 0) >= dailyMinutes!;
  bool get pauseRunning =>
      paused &&
      pausedUntil != null &&
      pausedUntil!.isAfter(DateTime.now().toUtc());
  bool blockedNow([int? used]) =>
      active &&
      hasDevices &&
      ((paused && (pausedUntil == null || pauseRunning)) ||
          inQuietHours ||
          limitReached(used));

  List<String> get dnsServers =>
      contentFilter == ContentFilterDns.custom ? ownDns : contentFilter.servers;

  KidProfile copyWith({
    bool? paused,
    bool? active,
    DateTime? pausedUntil,
    bool clearExpiry = false,
  }) => KidProfile(
    id: id,
    name: name,
    icon: icon,
    color: color,
    macs: macs,
    paused: paused ?? this.paused,
    active: active ?? this.active,
    pausedUntil: clearExpiry ? null : pausedUntil ?? this.pausedUntil,
    schedule: schedule,
    dailyMinutes: dailyMinutes,
    contentFilter: contentFilter,
    ownDns: ownDns,
  );
}

enum ProfileEventKind {
  paused,
  resumed,
  schedulePaused,
  scheduleResumed,
  limitReached,
  limitOverridden,
  profileCreated,
  profileDeleted,
  profileUpdated,
  contentFilterApplied,
}

class ProfileEvent {
  const ProfileEvent({
    required this.ownerId,
    required this.ownerName,
    required this.kind,
    required this.at,
    this.note,
  });

  final String ownerId;
  final String ownerName;
  final ProfileEventKind kind;
  final DateTime at;
  final String? note;
}
