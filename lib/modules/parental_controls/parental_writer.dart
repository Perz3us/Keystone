// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';

import 'parental_models.dart';
import 'parental_plan.dart';

const guardPath = '/usr/bin/parental_guard';
const guardCron = '* * * * * /bin/sh /usr/bin/parental_guard >/dev/null 2>&1';
const guardVersion = 'PARENTAL_GUARD_VERSION=3';
const conntrackPath = '/usr/sbin/conntrack';

const guardScript = r'''#!/bin/sh
PARENTAL_GUARD_VERSION=3
[ -f /etc/config/parental ] || exit 0
num() { v=$(echo "${1:-$2}" | sed 's/^0*\([0-9]\)/\1/'); case "$v" in ''|*[!0-9]*) echo "$2";; *) echo "$v";; esac; }
TODAY=$(date +%Y%m%d)
DAY=$(date +%a)
case "$DAY" in Mon) YDAY=Sun;; Tue) YDAY=Mon;; Wed) YDAY=Tue;; Thu) YDAY=Wed;; Fri) YDAY=Thu;; Sat) YDAY=Fri;; *) YDAY=Sat;; esac
NOW=$(date +%s)
CUR=$(( $(num "$(date +%H)" 0) * 60 + $(num "$(date +%M)" 0) ))
has_day() { [ -z "$days" ] && return 0; for d in $days; do [ "$d" = "$1" ] && return 0; done; return 1; }
reload=0
for sec in $(uci -q show parental | sed -n 's/^parental\.\([^.=]*\)=profile$/\1/p'); do
  [ "$(uci -q get parental.$sec.is_enabled)" = "0" ] && continue
  macs=$(uci -q get parental.$sec.mac)
  [ -n "$macs" ] || continue
  paused=$(uci -q get parental.$sec.is_paused)
  exp=$(num "$(uci -q get parental.$sec.pause_expires_at)" 0)
  [ "$exp" -gt 100000000000 ] && exp=$(( exp / 1000 ))
  if [ "$paused" = "1" ] && [ "$exp" -gt 0 ] && [ "$NOW" -ge "$exp" ]; then
    uci -q set parental.$sec.is_paused=0
    uci -q set parental.$sec.pause_expires_at=0
    uci -q commit parental
    if uci -q delete firewall.parental_pause_$sec; then uci -q commit firewall; reload=1; fi
    paused=0
  fi
  sched=0
  if [ "$(uci -q get parental.$sec.schedule_enabled)" = "1" ]; then
    off=$(( $(num "$(uci -q get parental.$sec.schedule_block_hour)" 22) * 60 + $(num "$(uci -q get parental.$sec.schedule_block_min)" 0) ))
    on=$(( $(num "$(uci -q get parental.$sec.schedule_resume_hour)" 7) * 60 + $(num "$(uci -q get parental.$sec.schedule_resume_min)" 0) ))
    days=$(uci -q get parental.$sec.schedule_days)
    if [ "$off" -lt "$on" ]; then
      [ "$CUR" -ge "$off" ] && [ "$CUR" -lt "$on" ] && has_day "$DAY" && sched=1
    elif [ "$off" -gt "$on" ]; then
      if [ "$CUR" -ge "$off" ]; then has_day "$DAY" && sched=1
      elif [ "$CUR" -lt "$on" ]; then has_day "$YDAY" && sched=1; fi
    else
      has_day "$DAY" && sched=1
    fi
  fi
  quota=0
  limit=$(num "$(uci -q get parental.$sec.daily_time_limit_minutes)" 0)
  if [ "$limit" -gt 0 ]; then
    f=/tmp/parental_used_$sec
    saved=/etc/parental_used_$sec
    prev=$(cat "$saved" 2>/dev/null)
    day=$(num "${prev%%:*}" 0)
    used=0
    if [ "$day" -ge "$TODAY" ]; then used=$(num "${prev#*:}" 0); fi
    if [ -f "$f" ]; then
      c=$(cat "$f")
      if [ "${c%%:*}" = "$TODAY" ]; then
        live=$(num "${c#*:}" 0)
        [ "$live" -gt "$used" ] && used=$live
      fi
    fi
    if [ "$used" -lt "$limit" ] && [ "$paused" != "1" ] && [ "$sched" = "0" ]; then
      for m in $macs; do
        if ip neigh show 2>/dev/null | grep -i "lladdr $m " | grep -qE 'REACHABLE|DELAY'; then used=$(( used + 1 )); break; fi
      done
    fi
    echo "$TODAY:$used" > "$f"
    if [ "$day" -le "$TODAY" ] && [ "$used" -gt 0 ] && [ "$prev" != "$TODAY:$used" ]; then
      echo "$TODAY:$used" > "$saved.new" && mv -f "$saved.new" "$saved"
    fi
    [ "$used" -ge "$limit" ] && quota=1
  fi
  block=0
  if [ "$paused" = "1" ] || [ "$sched" = "1" ] || [ "$quota" = "1" ]; then block=1; fi
  for m in $macs; do
    m=$(echo "$m" | tr 'A-Z' 'a-z')
    if [ "$block" = "1" ]; then
      if command -v nft >/dev/null 2>&1; then
        nft list chain inet fw4 forward 2>/dev/null | grep -qi "$m" || {
          nft insert rule inet fw4 forward ether saddr "$m" drop >/dev/null 2>&1
          nft insert rule inet fw4 forward ether daddr "$m" drop >/dev/null 2>&1
        }
      fi
      if command -v iptables >/dev/null 2>&1; then
        iptables -C FORWARD -m mac --mac-source "$m" -j DROP >/dev/null 2>&1 || iptables -I FORWARD 1 -m mac --mac-source "$m" -j DROP >/dev/null 2>&1
      fi
      if command -v conntrack >/dev/null 2>&1; then
        for ip in $(ip neigh show 2>/dev/null | grep -i "lladdr $m " | cut -d' ' -f1); do
          conntrack -D -s "$ip" >/dev/null 2>&1
          conntrack -D -d "$ip" >/dev/null 2>&1
        done
      fi
    else
      if command -v nft >/dev/null 2>&1; then
        nft -a list chain inet fw4 forward 2>/dev/null | grep -i "ether [sd]addr $m drop" | sed -n 's/.*# handle \([0-9]*\).*/\1/p' | while read -r h; do
          nft delete rule inet fw4 forward handle "$h" >/dev/null 2>&1
        done
      fi
      if command -v iptables >/dev/null 2>&1; then
        while iptables -D FORWARD -m mac --mac-source "$m" -j DROP >/dev/null 2>&1; do :; done
      fi
    fi
  done
done
[ "$reload" = "1" ] && /etc/init.d/firewall reload >/dev/null 2>&1
exit 0
''';

String crontabWithGuard(String current) {
  final lines = [
    for (final l in current.split('\n'))
      if (l.trim().isNotEmpty &&
          !l.contains('parental_pause_') &&
          !l.contains(guardPath))
        l,
    guardCron,
  ];
  return '${lines.join('\n')}\n';
}

typedef Neighbour = ({String ip, String mac});

const _reviewerDelay = Duration(milliseconds: 300);

final Expando<SafeApply> _sessionSafes = Expando<SafeApply>();

class ParentalWriter {
  ParentalWriter(
    this.session,
    this.queue,
    this.reviewer,
    this.source, {
    Ubus? ubus,
    SafeApply Function()? safe,
  }) : _ubus = ubus,
       _safe = safe;

  factory ParentalWriter.of(WidgetRef ref) => ParentalWriter(
    ref.read(activeSessionProvider),
    ref.read(writeQueueProvider),
    ref.read(reviewerProvider),
    ref.read(sourceProvider),
  );

  final Session? session;
  final WriteQueue queue;
  final bool reviewer;
  final RouterSource source;
  final Ubus? _ubus;
  final SafeApply Function()? _safe;

  Ubus get _bus {
    final bus = _ubus;
    if (bus != null) return bus;
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return SessionUbus(s);
  }

  SafeApply _newSafe() {
    final make = _safe;
    if (make != null) return make();
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return _sessionSafes[s] ??= SafeApply.forSession(s);
  }

  Future<String> wanZone(Map<String, Object?> firewall) async {
    final wans = <String>{};
    try {
      final net = (await source.network()).data;
      for (final i in net?.interfaces ?? const []) {
        if (i.wan == true && i.name != null) wans.add(i.name!);
      }
    } catch (_) {}
    for (final s in firewall.values) {
      if (s is! Map || s['.type'] != 'zone') continue;
      final nets = s['network'];
      final list = nets is List
          ? nets.map((e) => '$e')
          : '${nets ?? ''}'.split(' ');
      if (list.any(wans.contains) && s['name'] is String) {
        return s['name'] as String;
      }
    }
    return 'wan';
  }

  Future<ApplyResult> save(
    KidProfile person,
    RouterConfigs have, {
    bool filterChanged = false,
  }) async {
    if (reviewer) {
      await Future<void>.delayed(_reviewerDelay);
      return ApplyResult.done;
    }
    final zone = await wanZone(have.firewall);
    final ops = ParentalPlan.save(person, have, zone);
    final blocked = person.blockedNow();
    return _run(
      ops,
      after: () => _cut(
        checkedMacs(person.macs),
        dnsOnly: !blocked,
        skip: !blocked && !filterChanged,
      ),
    );
  }

  Future<ApplyResult> remove(String id, RouterConfigs have) async {
    if (reviewer) {
      await Future<void>.delayed(_reviewerDelay);
      return ApplyResult.done;
    }
    return _run(ParentalPlan.remove(id, have), removing: true);
  }

  Future<ApplyResult> _run(
    List<UciOp> ops, {
    bool removing = false,
    Future<void> Function()? after,
  }) {
    final bus = _bus;
    return queue.run(() async {
      if (!removing) await installGuard();
      if (ops.isEmpty) return ApplyResult.done;
      final uci = Uci(bus);
      final configs = {for (final o in ops) o.config}.toList();
      try {
        for (final o in ops) {
          await _stage(uci, o);
        }
      } catch (_) {
        for (final c in configs) {
          await uci.revert(c).then((_) {}, onError: (Object _) {});
        }
        rethrow;
      }
      final result = await _newSafe().run(
        configs,
        mode: ApplyMode.rollback,
        confirm: ConfirmStyle.auto,
      );
      if (result == ApplyResult.done || result == ApplyResult.unprotected) {
        if (configs.contains('firewall')) await _rc('firewall', 'reload');
        if (configs.contains('dhcp')) await _rc('dnsmasq', 'restart');
        if (after != null) await after().then((_) {}, onError: (Object _) {});
      }
      return result;
    });
  }

  Future<void> _stage(Uci uci, UciOp o) => switch (o) {
    AddSection(:final config, :final type, :final name, :final values) =>
      uci.add(config, type, name: name, values: values),
    SetOptions(:final config, :final section, :final values) => uci.set(
      config,
      section,
      values,
    ),
    DropSection(:final config, :final section) => uci.delete(config, section),
    DropOptions(:final config, :final section, :final options) => uci.delete(
      config,
      section,
      options: options,
    ),
    OrderFirst(:final config, :final sections) => uci.order(config, sections),
  };

  Future<void> _rc(String name, String action) => _bus
      .call('rc', 'init', {'name': name, 'action': action})
      .then((_) {}, onError: (Object _) {});

  Future<bool> _exists(String path) async {
    try {
      await _bus.call('file', 'stat', {'path': path});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _read(String path) async {
    try {
      final data = (await _bus.call('file', 'read', {'path': path}))['data'];
      return data is String ? data : null;
    } on CoreError catch (e) {
      if (e.kind == CoreErrorKind.notFound) return null;
      final stat = await _bus.call('file', 'stat', {'path': path});
      if (stat['size'] == 0) return '';
      rethrow;
    }
  }

  Future<List<Neighbour>> _neighbours() async {
    final data = (await source.module('diagnostics')).data;
    final list = data?.status['neighbours'];
    return [
      if (list is List)
        for (final item in list)
          if (readMap(item) case final row?)
            if ((readString(row['ip']), readString(row['mac'])) case (
              final ip?,
              final mac?,
            ))
              (ip: ip, mac: mac.toLowerCase()),
    ];
  }

  Future<void> _cut(
    List<String> macs, {
    required bool dnsOnly,
    bool skip = false,
  }) async {
    if (skip || macs.isEmpty || !await _exists(conntrackPath)) return;
    final ips = [
      for (final n in await _neighbours())
        if (macs.contains(n.mac)) n.ip,
    ];
    for (final argv in conntrackArgs(ips, dnsOnly: dnsOnly)) {
      await _bus
          .call('file', 'exec', {'command': conntrackPath, 'params': argv})
          .then((_) {}, onError: (Object _) {});
    }
  }

  Future<void> installGuard() async {
    const config = '/etc/config/parental';
    try {
      await _bus.call('file', 'stat', {'path': config});
    } on CoreError catch (e) {
      if (e.kind != CoreErrorKind.notFound) rethrow;
      await _bus.call('file', 'write', {
        'path': config,
        'append': true,
        'data': '\n',
        'mode': 384,
      });
    }
    final current = await _read(guardPath);
    final tab = await _read('/etc/crontabs/root') ?? '';
    final next = crontabWithGuard(tab);
    if (current != guardScript) {
      await _bus.call('file', 'write', {
        'path': guardPath,
        'data': guardScript,
        'mode': 493,
      });
    } else if (next == tab) {
      return;
    }
    if (next != tab) {
      await _bus.call('file', 'write', {
        'path': '/etc/crontabs/root',
        'data': next,
      });
    }
    await _rc('cron', 'enable');
    await _rc('cron', 'restart');
  }
}

List<List<String>> conntrackArgs(List<String> ips, {required bool dnsOnly}) => [
  for (final ip in ips)
    if (dnsOnly)
      for (final proto in const ['udp', 'tcp']) ...[
        ['-D', '-s', ip, '-p', proto, '--dport', '53'],
        ['-D', '-d', ip, '-p', proto, '--sport', '53'],
      ]
    else ...[
      ['-D', '-s', ip],
      ['-D', '-d', ip],
    ],
];
