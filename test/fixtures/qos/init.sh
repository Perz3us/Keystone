#!/bin/sh /etc/rc.common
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
