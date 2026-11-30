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

    return 0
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
