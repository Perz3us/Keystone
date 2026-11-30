// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/source/rpcd/devices.dart'
    show blockEnded, stopDate;
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/screens/devices/device_access.dart';
import 'package:keystone/screens/devices/qos_script.dart';
import 'package:keystone/screens/devices/rate_cap.dart';
import 'package:keystone/utils/client_naming_helper.dart';

const blockPrefix = 'Keystone_Block_';
const _oldBlockPrefix = 'Yala_Block_';
const _banRule = 'Ban_Client_List';

String _up(String mac) => mac.toUpperCase().replaceAll('-', ':');

String quoteSh(String s) => "'${s.replaceAll("'", "'\\''")}'";

final _macForm = RegExp(r'^[0-9A-Fa-f]{1,2}([:-][0-9A-Fa-f]{1,2}){5}$');
final _ifaceForm = RegExp(r'^[A-Za-z0-9._-]*$');

String _shMac(String mac) =>
    _macForm.hasMatch(mac) ? mac : throw ArgumentError.value(mac, 'mac');

String _shIface(String iface) => _ifaceForm.hasMatch(iface)
    ? iface
    : throw ArgumentError.value(iface, 'iface');

List<String> _macs(Object? v) => [
  for (final m in v is List ? v : [?v]) _up('$m'),
];

typedef FwRule = ({
  String key,
  String name,
  bool enabled,
  String target,
  List<String> macs,
  String family,
  String? stop,
});

List<FwRule> fwRules(Json? values) => [
  for (final MapEntry(:key, :value) in (values ?? const {}).entries)
    if (readMap(value) case final s? when s['.type'] == 'rule')
      (
        key: readString(s['.name']) ?? key,
        name: readString(s['name']) ?? '',
        enabled: s['enabled'] != '0',
        target: (readString(s['target']) ?? '').toUpperCase(),
        macs: _macs(s['src_mac']),
        family: (readString(s['family']) ?? '').toLowerCase(),
        stop: readString(s['stop_date']),
      ),
];

bool _ours(FwRule r) =>
    r.name.startsWith(blockPrefix) || r.name.startsWith(_oldBlockPrefix);

bool ended(FwRule r, [DateTime? now]) =>
    blockEnded(r.stop, now ?? DateTime.now());

bool _drops(FwRule r) =>
    r.enabled &&
    const {'DROP', 'REJECT', 'STOP'}.contains(r.target) &&
    !ended(r);

List<FwRule> blocksOf(String mac, List<FwRule> rules) {
  final want = canonicalMac(mac);
  final bare = want.replaceAll(':', '').toLowerCase();
  return [
    for (final r in rules)
      if (_drops(r) &&
          (r.macs.any((m) => canonicalMac(m) == want) ||
              r.name.toLowerCase().contains(bare)))
        r,
  ];
}

Set<String> blockedMacs(List<FwRule> rules) => {
  for (final r in rules)
    if (_drops(r))
      for (final m in r.macs)
        if (m.isNotEmpty) canonicalMac(m),
};

DeviceAccess policyOf(String mac, List<FwRule> rules) {
  final want = canonicalMac(mac);
  final families = <String>{};
  for (final r in blocksOf(want, rules)) {
    if (const {'', 'any', 'all'}.contains(r.family)) {
      families.addAll(const ['ipv4', 'ipv6']);
    } else {
      families.add(r.family);
    }
  }
  if (families.isEmpty) return DeviceAccess.open(want);
  final v4 = families.contains('ipv4');
  final v6 = families.contains('ipv6');
  return DeviceAccess(mac: want, internetOn: !(v4 && v6), v4On: !v4, v6On: !v6);
}

sealed class FwOp {
  const FwOp();
}

class FwAdd extends FwOp {
  const FwAdd(this.values);
  final Map<String, Object?> values;
}

class FwSet extends FwOp {
  const FwSet(this.key, this.values, {this.drop = const []});
  final String key;
  final Map<String, Object?> values;
  final List<String> drop;
}

class FwDelete extends FwOp {
  const FwDelete(this.key);
  final String key;
}

String blockName(String mac, String family) {
  final bare = _up(mac).replaceAll(':', '');
  return switch (family) {
    'ipv4' => '${blockPrefix}IPv4_$bare',
    'ipv6' => '${blockPrefix}IPv6_$bare',
    _ => '$blockPrefix$bare',
  };
}

List<FwOp> policyOps(
  DeviceAccess p,
  List<FwRule> rules, {
  required bool ipv6,
  DateTime? until,
}) {
  final mac = canonicalMac(p.mac);
  final cut = p.level;
  if (cut == CutLevel.none) {
    return [
      for (final r in blocksOf(mac, rules))
        if (r.macs.length > 1)
          FwSet(r.key, {
            'src_mac': [
              for (final m in r.macs)
                if (canonicalMac(m) != mac) m,
            ],
          })
        else
          FwDelete(r.key),
    ];
  }
  if (cut == CutLevel.v6Only && !ipv6) return const [];
  final family = switch (cut) {
    CutLevel.v4Only => 'ipv4',
    CutLevel.v6Only => 'ipv6',
    _ => 'any',
  };
  final name = blockName(mac, family);
  final values = <String, Object?>{
    'name': name,
    'src': '*',
    'dest': 'wan',
    'src_mac': [mac],
    'target': 'DROP',
    'enabled': '1',
    if (family != 'any') 'family': family,
    if (until != null) ...{'stop_date': stopDate(until), 'utc_time': '1'},
  };
  for (final r in rules) {
    if (r.name == name ||
        (_ours(r) && r.macs.any((m) => canonicalMac(m) == mac))) {
      return [
        FwSet(
          r.key,
          values,
          drop: until == null && r.stop != null
              ? const ['stop_date', 'utc_time']
              : const [],
        ),
      ];
    }
  }
  return [FwAdd(values)];
}

const blockHook = r'''
nft_on=
if nft list table inet fw4 >/dev/null 2>&1; then
  nft_on=1
  nft add chain inet fw4 keystone_block '{ type filter hook prerouting priority -300; policy accept; }'
  nft flush chain inet fw4 keystone_block
fi
for sec in $(uci -q show firewall | grep -E "\.name='?(Keystone_Block_|Yala_Block_|Pause_Internet_|nointernet_wireless_clients)" | cut -d. -f2); do
  [ "$(uci -q get firewall.$sec.enabled)" = 0 ] && continue
  fam=$(uci -q get firewall.$sec.family)
  for m in $(uci -q get firewall.$sec.src_mac); do
    if [ -n "$nft_on" ]; then
      case "$fam" in ipv4|ipv6) proto="meta nfproto $fam";; *) proto=;; esac
      nft add rule inet fw4 keystone_block ether saddr "$m" $proto fib daddr type != '{ local, broadcast, multicast }' counter drop
      continue
    fi
    rule="PREROUTING -m mac --mac-source $m -m addrtype ! --dst-type LOCAL -m addrtype ! --dst-type BROADCAST -m addrtype ! --dst-type MULTICAST -j DROP"
    for ipt in iptables ip6tables; do
      case "$fam:$ipt" in ipv4:ip6tables|ipv6:iptables) continue;; esac
      while $ipt -t raw -D $rule 2>/dev/null; do :; done
      $ipt -t raw -I $rule 2>/dev/null
    done
  done
done
true
''';

String _fill(String template, Map<String, String> values) =>
    template.replaceAllMapped(
      RegExp('@(${values.keys.join('|')})@'),
      (m) => values[m[1]]!,
    );

String blockFlush(String mac) => _fill(
  r'''
mkdir -p /etc/keystone
cat > /etc/keystone/block.fw <<'KS_EOF'
@hook@
KS_EOF
if ! uci -q get firewall.keystone_block >/dev/null; then
  uci set firewall.keystone_block=include
  uci set firewall.keystone_block.type=script
  uci set firewall.keystone_block.path=/etc/keystone/block.fw
  uci set firewall.keystone_block.fw4_compatible=1
  uci set firewall.keystone_block.reload=1
  uci commit firewall
fi
/etc/init.d/firewall reload >/dev/null 2>&1
command -v conntrack >/dev/null 2>&1 || exit 0
for ip in $( (ip neigh show; awk '{print $3, $2}' /tmp/dhcp.leases) 2>/dev/null | grep -i @mac@ | awk '{print $1}' | sort -u); do
  conntrack -D -s "$ip" >/dev/null 2>&1
  conntrack -D -d "$ip" >/dev/null 2>&1
done
exit 0
''',
  {'hook': blockHook, 'mac': quoteSh(_shMac(mac))},
);

const _eachHostapdSocket = r'''
for sock in /var/run/hostapd/* /var/run/hostapd-*/*; do
  [ -S "$sock" ] || continue
  dir="${sock%/*}"; ifc="${sock##*/}"
''';

String _liveDrops(String upper, String lower) => _fill(
  r'''
(
  for a in "@U@" "@L@"; do
    for hook in input forward; do
      nft add rule inet fw4 $hook ether saddr "$a" drop
    done
    for chain in INPUT FORWARD; do
      iptables -I $chain -m mac --mac-source "$a" -j DROP
    done
  done
  for chain in INPUT FORWARD; do
    ebtables -I $chain -s "@U@" -j DROP
  done
) >/dev/null 2>&1 &
exit 0
''',
  {'U': upper, 'L': lower},
);

String banScript(String mac, {required bool ruleSaved}) {
  _shMac(mac);
  final upper = _up(mac);
  final lower = mac.toLowerCase();
  if (ruleSaved) return _liveDrops(upper, lower);
  return _fill(
    r'''
sec=$(uci show firewall 2>/dev/null | grep -i "name=['\"]*@RULE@['\"]*" | head -n 1 | cut -d. -f2)
if [ -z "$sec" ]; then
  sec=$(uci add firewall rule)
  uci set firewall.$sec.name="@RULE@"
fi
uci get firewall.$sec.src_mac 2>/dev/null | grep -qi "@U@" || uci add_list firewall.$sec.src_mac="@U@"
for opt in "src=*" "dest=*" target=DROP enabled=1; do
  uci set "firewall.$sec.$opt"
done
uci commit firewall
/etc/init.d/firewall reload >/dev/null 2>&1 &

@DROPS@''',
    {'RULE': _banRule, 'U': upper, 'DROPS': _liveDrops(upper, lower)},
  );
}

String kickScript(String mac, String iface) => _fill(
  '''
(
  hcli=/usr/sbin/hostapd_cli
  if [ -n "@IF@" ]; then
    \$hcli -i "@IF@" deny_acl ADD "@U@"
    \$hcli -i "@IF@" deauth "@U@"
  fi
$_eachHostapdSocket  \$hcli -p "\$dir" -i "\$ifc" deny_acl ADD "@U@"
  \$hcli -p "\$dir" -i "\$ifc" deauth "@U@"
done
  for dev in \$(iw dev 2>/dev/null | awk '\$1=="Interface"{print \$2}'); do
    iw dev "\$dev" station del "@L@"
    iw dev "\$dev" station del "@U@"
  done
) >/dev/null 2>&1 &
exit 0
''',
  {'IF': _shIface(iface), 'U': _up(_shMac(mac)), 'L': mac.toLowerCase()},
);

String unbanScript(String mac) => _fill(
  '''
(
  hcli=/usr/sbin/hostapd_cli
$_eachHostapdSocket  for a in "@U@" "@L@"; do
    \$hcli -p "\$dir" -i "\$ifc" deny_acl REMOVE "\$a"
  done
done
  for a in "@U@" "@L@"; do
    for hook in input forward; do
      for h in \$(nft -a list chain inet fw4 \$hook 2>/dev/null | grep -i "ether saddr \$a drop" | sed -n 's/.* # handle //p'); do
        nft delete rule inet fw4 \$hook handle "\$h"
      done
    done
    for chain in INPUT FORWARD; do
      iptables -D \$chain -m mac --mac-source "\$a" -j DROP
    done
  done
  for chain in INPUT FORWARD; do
    ebtables -D \$chain -s "@U@" -j DROP
  done
) >/dev/null 2>&1 &
exit 0
''',
  {'U': _up(_shMac(mac)), 'L': mac.toLowerCase()},
);

String dropRuleScript(String mac, List<String> prefixes) => _fill(
  r'''
changed=
for sec in $(uci show firewall 2>/dev/null | grep -E ".name='?(@PREFIXES@)" | cut -d. -f2); do
  uci get firewall.$sec.src_mac 2>/dev/null | grep -qi "@U@" || continue
  uci del_list firewall.$sec.src_mac="@U@" 2>/dev/null
  uci del_list firewall.$sec.src_mac="@L@" 2>/dev/null
  left=$(uci get firewall.$sec.src_mac 2>/dev/null | tr ' ' '\n' | grep -c .)
  [ "$left" -eq 0 ] && uci delete firewall.$sec
  changed=1
done
if [ -n "$changed" ]; then
  uci commit firewall
  /etc/init.d/firewall reload >/dev/null 2>&1
fi
exit 0
''',
  {
    'PREFIXES': prefixes.join('|'),
    'U': _up(_shMac(mac)),
    'L': mac.toLowerCase(),
  },
);

String dropFilterScript(String mac) => _fill(
  r'''
changed=
for sec in $(uci show wireless 2>/dev/null | grep -iE "\.macfilter='?(deny|2)'?" | cut -d. -f2 | cut -d= -f1); do
  uci get wireless.$sec.maclist 2>/dev/null | grep -qiE "@U@|@L@" || continue
  uci del_list wireless.$sec.maclist="@U@" 2>/dev/null
  uci del_list wireless.$sec.maclist="@L@" 2>/dev/null
  changed=1
done
if [ -n "$changed" ]; then
  uci commit wireless
  ( wifi reload || ubus call network.wireless reload ) >/dev/null 2>&1 &
fi
exit 0
''',
  {'U': _up(_shMac(mac)), 'L': mac.toLowerCase()},
);

String leaseScript(String mac) => _fill(
  r'''
for f in /tmp/dhcp.leases /var/dhcp.leases /tmp/dnsmasq.leases; do
  [ -f "$f" ] && sed -i "/@U@/d; /@L@/d" "$f" 2>/dev/null
done
/etc/init.d/dnsmasq reload 2>/dev/null
kick='{"addr":"@L@","reason":5,"deauth":true,"ban_time":3500}'
sent=
for obj in $(ubus list 'hostapd.*' 2>/dev/null); do
  ubus call "$obj" get_clients 2>/dev/null | grep -qi "@L@" || continue
  ubus call "$obj" del_client "$kick" >/dev/null 2>&1 && sent=1
done
if [ -z "$sent" ]; then
  for obj in $(ubus list 'hostapd.*' 2>/dev/null); do
    ubus call "$obj" del_client "$kick" >/dev/null 2>&1
  done
  for dev in $(iw dev 2>/dev/null | awk '$1=="Interface"{print $2}'); do
    iw dev "$dev" station del "@L@" 2>/dev/null
  done
fi
exit 0
''',
  {'U': _up(_shMac(mac)), 'L': mac.toLowerCase().replaceAll('-', ':')},
);

const timeProbe = r'''
if nft list table inet fw4 >/dev/null 2>&1; then exit 0; fi
for d in /usr/lib/iptables /usr/lib/xtables; do
  [ -e "$d/libxt_time.so" ] || continue
  grep -qw time /proc/net/ip_tables_matches 2>/dev/null && exit 0
  [ -d /sys/module/xt_time ] && exit 0
  ls /lib/modules/*/xt_time.ko >/dev/null 2>&1 && exit 0
done
exit 1
''';

Future<bool> firewallCanTime(Ubus bus) async {
  try {
    final reply = await bus.call('file', 'exec', {
      'command': '/bin/sh',
      'params': ['-c', timeProbe],
    });
    return reply['code'] == 0;
  } catch (_) {
    return false;
  }
}

class DeviceWriter {
  DeviceWriter(this.bus, this.safe, {Future<bool> Function()? canTime})
    : canTime = canTime ?? (() => firewallCanTime(bus));

  final Ubus bus;
  final SafeApply Function() safe;
  final Future<bool> Function() canTime;

  Future<bool> _ok(Future<Object?> call) async {
    try {
      await call;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _sh(String script) async {
    try {
      final reply = await bus.call('file', 'exec', {
        'command': '/bin/sh',
        'params': ['-c', script],
      });
      final code = reply['code'];
      return code is! int || code == 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _reload() => _ok(
    bus.call('rc', 'init', const {'name': 'firewall', 'action': 'reload'}),
  );

  Future<List<FwRule>> rules() async =>
      fwRules(readMap((await Uci(bus).get('firewall'))['values']));

  Future<List<FwRule>> pruned() async {
    final all = await rules();
    final gone = [
      for (final r in all)
        if (_ours(r) && ended(r)) r.key,
    ];
    if (gone.isEmpty) return all;
    final uci = Uci(bus);
    try {
      for (final key in gone) {
        await uci.delete('firewall', key);
      }
      await safe().run(const ['firewall'], mode: ApplyMode.direct);
    } catch (_) {
      await _ok(uci.revert('firewall'));
      return all;
    }
    return [
      for (final r in all)
        if (!gone.contains(r.key)) r,
    ];
  }

  Future<bool> setPolicy(DeviceAccess p, {required bool ipv6}) async {
    final uci = Uci(bus);
    final end = p.blocked ? p.endsAt : null;
    final until = end != null && await canTime() ? end : null;
    final ops = policyOps(p, await rules(), ipv6: ipv6, until: until);
    if (ops.isEmpty) return true;
    try {
      for (final op in ops) {
        switch (op) {
          case FwAdd(:final values):
            await uci.add('firewall', 'rule', values: values);
          case FwSet(:final key, :final values, :final drop):
            await uci.set('firewall', key, values);
            if (drop.isNotEmpty) {
              await uci.delete('firewall', key, options: drop);
            }
          case FwDelete(:final key):
            await uci.delete('firewall', key);
        }
      }
    } catch (_) {
      await _ok(uci.revert('firewall'));
      rethrow;
    }
    final result = await safe().run(
      const ['firewall'],
      mode: ApplyMode.rollback,
      confirm: ConfirmStyle.auto,
    );
    if (result != ApplyResult.done && result != ApplyResult.unprotected) {
      return false;
    }
    final blocked = p.blocked;
    if (!blocked || !await _sh(blockFlush(p.mac))) await _reload();
    final now = policyOf(p.mac, await rules());
    final got = now.level;
    final want = p.level;
    return (got == CutLevel.everything) == (want == CutLevel.everything) &&
        (got == CutLevel.none) == (want == CutLevel.none);
  }

  Future<List<String>> _hostapds([String? iface]) async {
    final out = <String>[
      if (iface != null && iface.isNotEmpty)
        iface.startsWith('hostapd.') ? iface : 'hostapd.$iface',
    ];
    try {
      for (final o in (await bus.list('hostapd.*')).keys) {
        if (o.startsWith('hostapd.') && !out.contains(o)) out.add(o);
      }
    } catch (_) {}
    return out;
  }

  Future<bool> _delClient(String mac, {String? iface, required Json args}) =>
      _hostapds(iface).then((objects) async {
        var any = false;
        for (final o in objects) {
          if (await _ok(
            bus.call(o, 'del_client', {'addr': _up(mac), ...args}),
          )) {
            any = true;
          }
        }
        return any;
      });

  Future<bool> _kick(String mac, String? iface, int seconds) async {
    final ms = (seconds <= 0 ? 0 : seconds) * 1000;
    final hostapd = await _delClient(
      mac,
      iface: iface,
      args: {'reason': 1, 'deauth': true, 'ban_time': ms},
    );
    final shell = await _sh(kickScript(mac, iface ?? ''));
    return hostapd || shell;
  }

  Future<bool> _banRuleSaved(String mac) async {
    final uci = Uci(bus);
    final u = _up(mac);
    try {
      final values = readMap((await uci.get('firewall'))['values']) ?? {};
      String? key;
      var macs = <String>[];
      for (final MapEntry(key: k, :value) in values.entries) {
        final s = readMap(value);
        final name = readString(s?['name']) ?? '';
        if (name == _banRule ||
            (key == null && name.startsWith('Ban_Client_'))) {
          key = readString(s?['.name']) ?? k;
          macs = _macs(s?['src_mac']);
          if (name == _banRule) break;
        }
      }
      const rule = {
        'name': _banRule,
        'src': '*',
        'dest': '*',
        'target': 'DROP',
        'enabled': '1',
      };
      if (key == null) {
        await uci.add(
          'firewall',
          'rule',
          values: {
            ...rule,
            'src_mac': [u],
          },
        );
      } else if (!macs.contains(u)) {
        await uci.set('firewall', key, {
          ...rule,
          'src_mac': [...macs, u],
        });
      }
      await uci.commit('firewall');
      await bus.call('rc', 'init', const {
        'name': 'firewall',
        'action': 'reload',
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _banRuleAndDrops(String mac) async {
    final saved = await _banRuleSaved(mac);
    final shell = await _sh(banScript(mac, ruleSaved: saved));
    return saved || shell;
  }

  Future<bool> ban(String mac, {String? iface, int seconds = 300}) async {
    final done = await Future.wait([
      _kick(mac, iface, seconds),
      _banRuleAndDrops(mac),
    ]);
    return done[0] || done[1];
  }

  bool _hits(List<String> macs, String mac) =>
      macs.any((m) => m == _up(mac) || m.toLowerCase() == mac.toLowerCase());

  Future<bool> _dropRule(String mac, List<String> prefixes) async {
    final uci = Uci(bus);
    Json values;
    try {
      values = readMap((await uci.get('firewall'))['values']) ?? {};
    } catch (_) {
      return _sh(dropRuleScript(mac, prefixes));
    }
    var changed = false;
    try {
      for (final MapEntry(:key, :value) in values.entries) {
        final s = readMap(value);
        if (s == null) continue;
        final name = readString(s['name']) ?? '';
        final macs = [..._macs(s['src_mac']), ..._macs(s['dest_mac'])];
        if (!_hits(macs, mac) || !prefixes.any(name.startsWith)) continue;
        final section = readString(s['.name']) ?? key;
        final left = [
          for (final m in macs)
            if (!_hits([m], mac)) m,
        ];
        if (macs.length > 1 && left.isNotEmpty) {
          await uci.set('firewall', section, {'src_mac': left});
        } else {
          await uci.delete('firewall', section);
        }
        changed = true;
      }
      if (!changed) return true;
      await uci.commit('firewall');
      await bus.call('rc', 'init', const {
        'name': 'firewall',
        'action': 'reload',
      });
      return true;
    } catch (_) {
      return _sh(dropRuleScript(mac, prefixes));
    }
  }

  Future<bool> _dropFilter(String mac) async {
    final uci = Uci(bus);
    Json values;
    try {
      values = readMap((await uci.get('wireless'))['values']) ?? {};
    } catch (_) {
      return _sh(dropFilterScript(mac));
    }
    var changed = false;
    try {
      for (final MapEntry(:key, :value) in values.entries) {
        final s = readMap(value);
        final filter = readString(s?['macfilter'])?.toLowerCase();
        if (s == null || (filter != 'deny' && filter != '2')) continue;
        final macs = _macs(s['maclist']);
        if (!_hits(macs, mac)) continue;
        await uci.set('wireless', readString(s['.name']) ?? key, {
          'maclist': [
            for (final m in macs)
              if (!_hits([m], mac)) m,
          ],
        });
        changed = true;
      }
      if (changed) {
        await uci.commit('wireless');
        await bus.call('network.wireless', 'up', const {});
      }
    } catch (_) {}
    return true;
  }

  Future<bool> unban(String mac) async {
    final hostapd = await _delClient(
      mac,
      args: {'reason': 1, 'deauth': false, 'ban_time': 0},
    );
    await _sh(unbanScript(mac));
    final done = await Future.wait([
      _dropRule(mac, const ['Ban_Client_', 'Kick_Client_']),
      _dropFilter(mac),
    ]);
    return (hostapd || done[0]) && done[1];
  }

  Future<bool> _put(String path, String data) async {
    if (await _ok(bus.call('file', 'write', {'path': path, 'data': data}))) {
      return true;
    }
    return _sh("cat << 'EOF' > $path\n$data\nEOF");
  }

  Future<bool> setLimits(List<RateCap> all) async {
    if (!await _put(qosScriptPath, qosScript(all))) return false;
    await _put(qosInitPath, qosInitScript);
    final on = all.any((l) => l.throttles);
    return _sh(
      '$oldQosScriptPath stop 2>/dev/null; '
      '$oldQosInitPath disable 2>/dev/null; '
      'rm -f $oldQosScriptPath $oldQosInitPath 2>/dev/null; '
      'chmod +x $qosScriptPath $qosInitPath 2>/dev/null; '
      '$qosScriptPath ${on ? 'apply' : 'stop'} 2>/dev/null; '
      '$qosInitPath ${on ? 'enable' : 'disable'} 2>/dev/null; '
      'rm -f $oldQosNftPath 2>/dev/null',
    );
  }

  Future<bool> refreshLease(String mac) async {
    try {
      await bus.call('file', 'exec', {
        'command': '/bin/sh',
        'params': ['-c', leaseScript(mac)],
      });
      return true;
    } catch (_) {
      return false;
    }
  }
}
