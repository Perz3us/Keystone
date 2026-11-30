// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/devices.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart'
    show parseMac;

import '../parental_models.dart';

export 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart'
    show parseMac;

String hhmm(int h, int m) =>
    '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

String limitWords(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

Map<String, String> deviceNames(DevicesData? data) => {
  for (final d in data?.devices ?? const <Device>[])
    if (parseMac(d.mac ?? '') case final mac?)
      if ((d.name ?? d.hostname ?? '').trim() case final n
          when n.isNotEmpty && n != '*')
        mac: n,
};

String bedtimeWords(BlockWindow s) {
  final days = s.days;
  const week = {
    Weekday.monday,
    Weekday.tuesday,
    Weekday.wednesday,
    Weekday.thursday,
    Weekday.friday,
  };
  const nights = {
    Weekday.sunday,
    Weekday.monday,
    Weekday.tuesday,
    Weekday.wednesday,
    Weekday.thursday,
  };
  final when = days.length == 7
      ? 'every day'
      : days.length == 5 && days.containsAll(week)
      ? 'weekdays'
      : days.length == 5 && days.containsAll(nights)
      ? 'school nights'
      : days.length == 2 && days.containsAll({Weekday.saturday, Weekday.sunday})
      ? 'weekends'
      : [
          for (final d in Weekday.values)
            if (days.contains(d)) d.abbr,
        ].join(', ');
  return '${hhmm(s.fromHour, s.fromMinute)} to '
      '${hhmm(s.toHour, s.toMinute)}, $when';
}

String filterWords(ContentFilterDns f) => switch (f) {
  ContentFilterDns.none => 'No site filter',
  ContentFilterDns.cloudflareFamilySafe => 'Blocks adult sites and malware',
  ContentFilterDns.openDnsFamilyShield => 'Blocks adult sites',
  ContentFilterDns.custom => 'Your own filter service',
};

String pauseWords(PauseDuration d) => switch (d) {
  PauseDuration.fifteenMinutes => '15 minutes',
  PauseDuration.thirtyMinutes => '30 minutes',
  PauseDuration.oneHour => '1 hour',
  PauseDuration.untilTomorrow => 'Until tomorrow morning',
  PauseDuration.indefinite => 'Until I turn it back on',
};

bool isPausedNow(KidProfile p) =>
    p.active && p.paused && (p.pausedUntil == null || p.pauseRunning);

String personStatus(KidProfile p, {int used = 0}) {
  if (!p.active) return 'Rules off, free access';
  if (p.pauseRunning) {
    final t = p.pausedUntil!.toLocal();
    return 'Paused until ${hhmm(t.hour, t.minute)}';
  }
  if (p.paused) return 'Paused';
  if (p.inQuietHours) {
    final s = p.schedule!;
    return 'Bedtime until ${hhmm(s.toHour, s.toMinute)}';
  }
  if (p.limitReached(used)) return 'Out of time for today';
  final n = p.macs.length;
  return [
    n == 0 ? 'No devices yet' : '$n device${n == 1 ? '' : 's'}',
    if (p.hasSchedule)
      'bedtime ${hhmm(p.schedule!.fromHour, p.schedule!.fromMinute)}',
    if (p.hasLimit)
      '${limitWords((p.dailyMinutes! - used).clamp(0, 1 << 30))} left today',
  ].join(' · ');
}

String eventWords(ProfileEventKind t) => switch (t) {
  ProfileEventKind.paused => 'Paused',
  ProfileEventKind.resumed => 'Back on',
  ProfileEventKind.schedulePaused => 'Bedtime started',
  ProfileEventKind.scheduleResumed => 'Bedtime ended',
  ProfileEventKind.limitReached => 'Ran out of time',
  ProfileEventKind.limitOverridden => 'Got 30 more minutes',
  ProfileEventKind.profileCreated => 'Added',
  ProfileEventKind.profileDeleted => 'Removed',
  ProfileEventKind.profileUpdated => 'Rules changed',
  ProfileEventKind.contentFilterApplied => 'Site filter changed',
};
