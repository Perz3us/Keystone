// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/modules/sqm/sqm_tc.dart';

import 'harness.dart';

void main() {
  test('a cake root with backlog and drops reads those numbers', () {
    final r = parseTc(tcCake(backlog: 3, dropped: 12))!;
    expect(r.kind, 'cake');
    expect(r.waiting, 3);
    expect(r.dropped, 12);
    expect(r.shaping, isTrue);
  });

  test('scaled sizes are read like plain ones', () {
    for (final size in ['3Kb', '1Mb', '12b']) {
      final r = parseTc(
        'qdisc cake 8001: root refcnt 2 bandwidth 85Mbit\n'
        ' Sent 1Mb bytes 10 pkt (dropped 6, overlimits 0 requeues 0)\n'
        ' backlog $size 2p requeues 0\n',
      )!;
      expect(r.waiting, 2);
      expect(r.dropped, 6);
    }
  });

  test('fq_codel reads the same way', () {
    final r = parseTc(
      'qdisc fq_codel 8001: root refcnt 2 limit 10240p flows 1024\n'
      ' Sent 10 bytes 2 pkt (dropped 4, overlimits 0 requeues 0)\n'
      ' backlog 0b 5p requeues 0\n',
    )!;
    expect(r.kind, 'fq_codel');
    expect(r.waiting, 5);
    expect(r.dropped, 4);
  });

  test('idle qdiscs are readings that are not shaping', () {
    for (final text in [
      'qdisc noqueue 0: root refcnt 2\n',
      'qdisc pfifo_fast 0: root refcnt 2 bands 3\n'
          ' Sent 1 bytes 1 pkt (dropped 0, overlimits 0 requeues 0)\n',
      '',
    ]) {
      expect(parseTc(text)!.shaping, isFalse);
    }
  });

  test('an mq root with children is not shaping', () {
    final r = parseTc(
      'qdisc mq 0: root\n'
      ' Sent 1 bytes 1 pkt (dropped 0, overlimits 0 requeues 0)\n'
      'qdisc fq_codel 0: parent :1 limit 10240p\n'
      ' Sent 1 bytes 1 pkt (dropped 0, overlimits 0 requeues 0)\n',
    )!;
    expect(r.kind, 'mq');
    expect(r.shaping, isFalse);
  });

  test('the root wins over the ingress block that comes first', () {
    final r = parseTc(
      'qdisc ingress ffff: parent ffff:fff1 ----------------\n'
      ' Sent 5 bytes 1 pkt (dropped 99, overlimits 0 requeues 0)\n'
      ' backlog 0b 77p requeues 0\n'
      'qdisc cake 8001: root refcnt 2 bandwidth 85Mbit\n'
      ' Sent 1 bytes 1 pkt (dropped 2, overlimits 0 requeues 0)\n'
      ' backlog 0b 1p requeues 0\n',
    )!;
    expect(r.kind, 'cake');
    expect(r.dropped, 2);
    expect(r.waiting, 1);
  });

  test('without a root word the first non ingress block is used', () {
    final r = parseTc(
      'qdisc ingress ffff: parent ffff:fff1\n'
      'qdisc cake 8001: refcnt 2\n'
      ' Sent 1 bytes 1 pkt (dropped 7, overlimits 0 requeues 0)\n',
    )!;
    expect(r.kind, 'cake');
    expect(r.dropped, 7);
  });

  test('truncated output gives no reading', () {
    expect(
      parseTc('qdisc cake 8001: root refcnt 2 bandwidth 85Mbit\n'),
      isNull,
    );
  });

  test('only a safe device name reaches the router', () async {
    final ubus = FakeUbus((name, params) => execOk(tcCake()));
    for (final bad in ['', 'a b', 'eth0;reboot', 'x' * 16, r'$(id)', '../x']) {
      expect(await readTc(ubus, bad), isNull);
    }
    expect(ubus.log, isEmpty);
    expect(await readTc(ubus, 'eth0.2'), isNotNull);
    expect(ubus.log.single.params['params'], [
      '-s',
      'qdisc',
      'show',
      'dev',
      'eth0.2',
    ]);
  });

  test('tc is tried at /usr/sbin then /sbin', () async {
    final ubus = FakeUbus(
      (name, params) => params['command'] == '/sbin/tc'
          ? execOk(tcCake())
          : CoreError.notFound(),
    );
    final r = await readTc(ubus, 'wan');
    expect(r!.kind, 'cake');
    expect([for (final c in ubus.log) c.command], ['/usr/sbin/tc', '/sbin/tc']);
  });

  test('tc missing on both paths gives no reading', () async {
    final ubus = FakeUbus((name, params) => CoreError.notFound());
    expect(await readTc(ubus, 'wan'), isNull);
    expect(ubus.log, hasLength(2));
  });

  test('a throw or a failed run with no output gives no reading', () async {
    expect(
      await readTc(FakeUbus((n, p) => CoreError.timeout()), 'wan'),
      isNull,
    );
    expect(await readTc(FakeUbus((n, p) => execFail()), 'wan'), isNull);
  });
}
