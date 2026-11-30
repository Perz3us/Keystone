// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/screens/devices/rate_cap.dart';

const qosScriptPath = '/usr/sbin/keystone-qos';
const qosInitPath = '/etc/init.d/keystone-qos';
const oldQosScriptPath = '/usr/sbin/yala-qos';
const oldQosInitPath = '/etc/init.d/yala-qos';
const oldQosNftPath = '/etc/nftables.d/10-yala-qos.nft';

final _macForm = RegExp(r'^[0-9A-Fa-f]{1,2}([:-][0-9A-Fa-f]{1,2}){5}$');
final _v4Form = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
final _v6Form = RegExp(r'^[0-9A-Fa-f.]*:[0-9A-Fa-f:.]*$');

String _fill(String template, Map<String, Object> values) {
  var out = template;
  values.forEach((key, value) => out = out.replaceAll('{{$key}}', '$value'));
  return out;
}

const _head = r'''#!/bin/sh
# Keystone Client Bandwidth Throttling Manager
# Linux tc (HTB + fq_codel) for download shaping and nftables netdev ingress for upload shaping
# Automatically managed by Keystone - do not edit manually

# Detect all active bridge interfaces, fallback to br-lan
BRIDGES=$(ls -d /sys/class/net/*/bridge 2>/dev/null | awk -F'/' '{print $(NF-1)}')
[ -z "$BRIDGES" ] && BRIDGES="br-lan"

stop_qos() {
    for dev in $BRIDGES; do
        tc filter del dev "$dev" parent 1:0 prio 1 2>/dev/null
        for cid in $(seq 100 150); do
            tc class del dev "$dev" classid 1:$cid 2>/dev/null
        done
        if [ $(tc class show dev "$dev" 2>/dev/null | grep -c "class htb") -le 2 ]; then
            tc qdisc del dev "$dev" root 2>/dev/null
        fi
        tc qdisc del dev "$dev" ingress 2>/dev/null
    done
    if which nft >/dev/null 2>&1; then
        nft delete table netdev keystone_qos 2>/dev/null
        nft delete table netdev yala_qos 2>/dev/null
    fi
''';

String _dropChain(String tool) => _fill(
  r'''    if which {{t}} >/dev/null 2>&1; then
        {{t}} -D FORWARD -j KEYSTONE_QOS_FWD 2>/dev/null
        {{t}} -F KEYSTONE_QOS_FWD 2>/dev/null
        {{t}} -X KEYSTONE_QOS_FWD 2>/dev/null
        {{t}} -D FORWARD -j YALA_QOS_FWD 2>/dev/null
        {{t}} -F YALA_QOS_FWD 2>/dev/null
        {{t}} -X YALA_QOS_FWD 2>/dev/null
    fi
''',
  {'t': tool},
);

const _stopTail =
    r'''    rm -f /etc/nftables.d/10-keystone-qos.nft /etc/nftables.d/10-yala-qos.nft 2>/dev/null
}

apply_qos() {
    stop_qos

''';

const _setup = r'''    if ! which tc >/dev/null 2>&1; then
        logger -t keystone-qos "Warning: tc not found on system"
    fi
    HAS_NFT=0
    if which nft >/dev/null 2>&1; then
        HAS_NFT=1
        nft add table netdev keystone_qos 2>/dev/null
    fi
    for dev in $BRIDGES; do
        [ ! -d "/sys/class/net/$dev" ] && continue
        if ! tc qdisc show dev "$dev" 2>/dev/null | grep -q "htb 1:"; then
            tc qdisc add dev "$dev" root handle 1: htb default 10 2>/dev/null
            tc class add dev "$dev" parent 1: classid 1:1 htb rate 1000mbit 2>/dev/null
            tc class add dev "$dev" parent 1:1 classid 1:10 htb rate 1000mbit ceil 1000mbit 2>/dev/null
        fi
        if [ "$HAS_NFT" -eq 1 ]; then
            nft add chain netdev keystone_qos "${dev}_upload" '{ type filter hook ingress device "'$dev'" priority filter - 10; policy accept; }' 2>/dev/null
            for port in $(ls -1 "/sys/class/net/$dev/brif" 2>/dev/null); do
                nft add chain netdev keystone_qos "${port}_upload" '{ type filter hook ingress device "'$port'" priority filter - 10; policy accept; }' 2>/dev/null
            done
        else
            tc qdisc add dev "$dev" ingress 2>/dev/null
        fi
    done

''';

const _target = r'''    # Target: {{name}} ({{mac}})
    for dev in $BRIDGES; do
        [ ! -d "/sys/class/net/$dev" ] && continue
        PORTS="$dev $(ls -1 "/sys/class/net/$dev/brif" 2>/dev/null)"
        # Resolve all IPv6 addresses for {{mac}} from neighbor cache and host hints
        ALL_V6="{{v6}} $(ip -6 neigh show 2>/dev/null | grep -i "{{low}}" | awk '{print $1}') $(ubus call luci-rpc getHostHints 2>/dev/null | grep -i -A 10 "{{low}}" | grep -oE '([0-9a-fA-F]{1,4}:){1,7}:[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|fe80:[0-9a-fA-F:]+' 2>/dev/null)"
        ALL_V6=$(echo "$ALL_V6" | tr ' ' '\n' | sort -u)
''';

const _down = r'''        # Download: {{kbit}} kbit/s
        tc class add dev "$dev" parent 1:1 classid 1:{{id}} htb rate {{kbit}}kbit ceil {{kbit}}kbit 2>/dev/null
        tc qdisc add dev "$dev" parent 1:{{id}} handle {{id}}: fq_codel 2>/dev/null || tc qdisc add dev "$dev" parent 1:{{id}} handle {{id}}: pfifo_fast 2>/dev/null
''';

const _downIp =
    r'''        tc filter add dev "$dev" parent 1:0 prio 1 protocol ip u32 match ip dst {{ip}} flowid 1:{{id}} 2>/dev/null
''';

const _downV6 = r'''        for v6 in $ALL_V6; do
            [ -z "$v6" ] && continue
            tc filter add dev "$dev" parent 1:0 prio 1 protocol ipv6 u32 match ip6 dst "$v6" flowid 1:{{id}} 2>/dev/null
        done
''';

const _upNft = r'''        # Upload: {{kb}} kbytes/s
        if [ "$HAS_NFT" -eq 1 ]; then
            for p in $PORTS; do
                # Match by MAC address (covers both IPv4 and IPv6 traffic)
                nft add rule netdev keystone_qos "${p}_upload" ether saddr {{low}} limit rate over {{kb}} kbytes/second drop 2>/dev/null
''';

const _upNftIp =
    r'''                nft add rule netdev keystone_qos "${p}_upload" ip saddr {{ip}} limit rate over {{kb}} kbytes/second drop 2>/dev/null
''';

const _upNftV6 = r'''                for v6 in $ALL_V6; do
                    [ -z "$v6" ] && continue
                    nft add rule netdev keystone_qos "${p}_upload" ip6 saddr "$v6" limit rate over {{kb}} kbytes/second drop 2>/dev/null
                done
            done
        else
''';

const _upTcIp =
    r'''            tc filter add dev "$dev" parent ffff: protocol ip prio 1 u32 match ip src {{ip}} police rate {{kbit}}kbit burst 64k drop flowid :1 2>/dev/null
''';

const _upTcV6 = r'''            for v6 in $ALL_V6; do
                [ -z "$v6" ] && continue
                tc filter add dev "$dev" parent ffff: protocol ipv6 prio 1 u32 match ip6 src "$v6" police rate {{kbit}}kbit burst 64k drop flowid :1 2>/dev/null
            done
        fi
''';

const _tail = r'''
case "$1" in
    apply|start)
        apply_qos
        ;;
    stop)
        stop_qos
        ;;
    restart)
        stop_qos
        apply_qos
        ;;
    *)
        apply_qos
        ;;
esac
''';

String _limitPart(RateCap limit, int id) {
  final mac = limit.mac.trim();
  final ip = limit.ipAddress.trim();
  final hasIp = _v4Form.hasMatch(ip);
  final down = (limit.downBps / 1000).round();
  final upKbit = (limit.upBps / 1000).round();
  final upKb = (limit.upBps / 8000).round();
  final values = <String, Object>{
    'name': (limit.hostname ?? limit.mac).replaceAll(RegExp(r'[\r\n]'), ' '),
    'mac': mac,
    'low': mac.toLowerCase(),
    'ip': ip,
    'id': id,
    'v6': [
      for (final a in limit.v6Addresses)
        if (_v6Form.hasMatch(a.trim())) a.trim(),
    ].join(' '),
  };
  final out = StringBuffer(_fill(_target, values));
  if (down > 0) {
    final v = {...values, 'kbit': down};
    out
      ..write(_fill(_down, v))
      ..write(hasIp ? _fill(_downIp, v) : '')
      ..write(_fill(_downV6, v));
  }
  if (upKb > 0) {
    final v = {...values, 'kb': upKb, 'kbit': upKbit};
    out
      ..write(_fill(_upNft, v))
      ..write(hasIp ? _fill(_upNftIp, v) : '')
      ..write(_fill(_upNftV6, v))
      ..write(hasIp ? _fill(_upTcIp, v) : '')
      ..write(_fill(_upTcV6, v));
  }
  out.write('    done\n');
  return out.toString();
}

String qosScript(List<RateCap> limits) {
  final active = [
    for (final l in limits)
      if (l.throttles && _macForm.hasMatch(l.mac.trim())) l,
  ];
  final out = StringBuffer()
    ..write(_head)
    ..write(_dropChain('iptables'))
    ..write(_dropChain('ip6tables'))
    ..write(_stopTail);
  if (active.isEmpty) {
    out.write('    return 0\n}\n');
  } else {
    out.write(_setup);
    for (var i = 0; i < active.length; i++) {
      out.write(_limitPart(active[i], 100 + i));
    }
    out.write('}\n');
  }
  return (out..write('\n$_tail')).toString();
}

const qosInitScript = r'''#!/bin/sh /etc/rc.common
# Keystone Client Bandwidth Throttling Service
START=99
USE_PROCD=0

start() {
    [ -x /usr/sbin/keystone-qos ] && /usr/sbin/keystone-qos apply
}

stop() {
    [ -x /usr/sbin/keystone-qos ] && /usr/sbin/keystone-qos stop
}

restart() {
    stop
    start
}
''';
