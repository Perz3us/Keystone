#!/bin/sh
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
    if which iptables >/dev/null 2>&1; then
        iptables -D FORWARD -j KEYSTONE_QOS_FWD 2>/dev/null
        iptables -F KEYSTONE_QOS_FWD 2>/dev/null
        iptables -X KEYSTONE_QOS_FWD 2>/dev/null
        iptables -D FORWARD -j YALA_QOS_FWD 2>/dev/null
        iptables -F YALA_QOS_FWD 2>/dev/null
        iptables -X YALA_QOS_FWD 2>/dev/null
    fi
    if which ip6tables >/dev/null 2>&1; then
        ip6tables -D FORWARD -j KEYSTONE_QOS_FWD 2>/dev/null
        ip6tables -F KEYSTONE_QOS_FWD 2>/dev/null
        ip6tables -X KEYSTONE_QOS_FWD 2>/dev/null
        ip6tables -D FORWARD -j YALA_QOS_FWD 2>/dev/null
        ip6tables -F YALA_QOS_FWD 2>/dev/null
        ip6tables -X YALA_QOS_FWD 2>/dev/null
    fi
    rm -f /etc/nftables.d/10-keystone-qos.nft /etc/nftables.d/10-yala-qos.nft 2>/dev/null
}

apply_qos() {
    stop_qos

    if ! which tc >/dev/null 2>&1; then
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

    # Target: laptop (AA:BB:CC:DD:EE:01)
    for dev in $BRIDGES; do
        [ ! -d "/sys/class/net/$dev" ] && continue
        PORTS="$dev $(ls -1 "/sys/class/net/$dev/brif" 2>/dev/null)"
        # Resolve all IPv6 addresses for AA:BB:CC:DD:EE:01 from neighbor cache and host hints
        ALL_V6="fd00::20 $(ip -6 neigh show 2>/dev/null | grep -i "aa:bb:cc:dd:ee:01" | awk '{print $1}') $(ubus call luci-rpc getHostHints 2>/dev/null | grep -i -A 10 "aa:bb:cc:dd:ee:01" | grep -oE '([0-9a-fA-F]{1,4}:){1,7}:[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|fe80:[0-9a-fA-F:]+' 2>/dev/null)"
        ALL_V6=$(echo "$ALL_V6" | tr ' ' '\n' | sort -u)
        # Download: 10000 kbit/s
        tc class add dev "$dev" parent 1:1 classid 1:100 htb rate 10000kbit ceil 10000kbit 2>/dev/null
        tc qdisc add dev "$dev" parent 1:100 handle 100: fq_codel 2>/dev/null || tc qdisc add dev "$dev" parent 1:100 handle 100: pfifo_fast 2>/dev/null
        tc filter add dev "$dev" parent 1:0 prio 1 protocol ip u32 match ip dst 192.168.1.20 flowid 1:100 2>/dev/null
        for v6 in $ALL_V6; do
            [ -z "$v6" ] && continue
            tc filter add dev "$dev" parent 1:0 prio 1 protocol ipv6 u32 match ip6 dst "$v6" flowid 1:100 2>/dev/null
        done
        # Upload: 313 kbytes/s
        if [ "$HAS_NFT" -eq 1 ]; then
            for p in $PORTS; do
                # Match by MAC address (covers both IPv4 and IPv6 traffic)
                nft add rule netdev keystone_qos "${p}_upload" ether saddr aa:bb:cc:dd:ee:01 limit rate over 313 kbytes/second drop 2>/dev/null
                nft add rule netdev keystone_qos "${p}_upload" ip saddr 192.168.1.20 limit rate over 313 kbytes/second drop 2>/dev/null
                for v6 in $ALL_V6; do
                    [ -z "$v6" ] && continue
                    nft add rule netdev keystone_qos "${p}_upload" ip6 saddr "$v6" limit rate over 313 kbytes/second drop 2>/dev/null
                done
            done
        else
            tc filter add dev "$dev" parent ffff: protocol ip prio 1 u32 match ip src 192.168.1.20 police rate 2500kbit burst 64k drop flowid :1 2>/dev/null
            for v6 in $ALL_V6; do
                [ -z "$v6" ] && continue
                tc filter add dev "$dev" parent ffff: protocol ipv6 prio 1 u32 match ip6 src "$v6" police rate 2500kbit burst 64k drop flowid :1 2>/dev/null
            done
        fi
    done
    # Target: AA:BB:CC:DD:EE:02 (AA:BB:CC:DD:EE:02)
    for dev in $BRIDGES; do
        [ ! -d "/sys/class/net/$dev" ] && continue
        PORTS="$dev $(ls -1 "/sys/class/net/$dev/brif" 2>/dev/null)"
        # Resolve all IPv6 addresses for AA:BB:CC:DD:EE:02 from neighbor cache and host hints
        ALL_V6=" $(ip -6 neigh show 2>/dev/null | grep -i "aa:bb:cc:dd:ee:02" | awk '{print $1}') $(ubus call luci-rpc getHostHints 2>/dev/null | grep -i -A 10 "aa:bb:cc:dd:ee:02" | grep -oE '([0-9a-fA-F]{1,4}:){1,7}:[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|fe80:[0-9a-fA-F:]+' 2>/dev/null)"
        ALL_V6=$(echo "$ALL_V6" | tr ' ' '\n' | sort -u)
        # Download: 512 kbit/s
        tc class add dev "$dev" parent 1:1 classid 1:101 htb rate 512kbit ceil 512kbit 2>/dev/null
        tc qdisc add dev "$dev" parent 1:101 handle 101: fq_codel 2>/dev/null || tc qdisc add dev "$dev" parent 1:101 handle 101: pfifo_fast 2>/dev/null
        for v6 in $ALL_V6; do
            [ -z "$v6" ] && continue
            tc filter add dev "$dev" parent 1:0 prio 1 protocol ipv6 u32 match ip6 dst "$v6" flowid 1:101 2>/dev/null
        done
    done
    # Target: AA:BB:CC:DD:EE:03 (AA:BB:CC:DD:EE:03)
    for dev in $BRIDGES; do
        [ ! -d "/sys/class/net/$dev" ] && continue
        PORTS="$dev $(ls -1 "/sys/class/net/$dev/brif" 2>/dev/null)"
        # Resolve all IPv6 addresses for AA:BB:CC:DD:EE:03 from neighbor cache and host hints
        ALL_V6=" $(ip -6 neigh show 2>/dev/null | grep -i "aa:bb:cc:dd:ee:03" | awk '{print $1}') $(ubus call luci-rpc getHostHints 2>/dev/null | grep -i -A 10 "aa:bb:cc:dd:ee:03" | grep -oE '([0-9a-fA-F]{1,4}:){1,7}:[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|fe80:[0-9a-fA-F:]+' 2>/dev/null)"
        ALL_V6=$(echo "$ALL_V6" | tr ' ' '\n' | sort -u)
        # Upload: 125 kbytes/s
        if [ "$HAS_NFT" -eq 1 ]; then
            for p in $PORTS; do
                # Match by MAC address (covers both IPv4 and IPv6 traffic)
                nft add rule netdev keystone_qos "${p}_upload" ether saddr aa:bb:cc:dd:ee:03 limit rate over 125 kbytes/second drop 2>/dev/null
                for v6 in $ALL_V6; do
                    [ -z "$v6" ] && continue
                    nft add rule netdev keystone_qos "${p}_upload" ip6 saddr "$v6" limit rate over 125 kbytes/second drop 2>/dev/null
                done
            done
        else
            for v6 in $ALL_V6; do
                [ -z "$v6" ] && continue
                tc filter add dev "$dev" parent ffff: protocol ipv6 prio 1 u32 match ip6 src "$v6" police rate 1000kbit burst 64k drop flowid :1 2>/dev/null
            done
        fi
    done
}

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
