// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/modules/diagnostics/dns_speed.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';

import '../system_backup_upgrade/support.dart' show FakeUbus, execOk;
import 'fakes.dart';

void main() {
  test('query bytes for a domain', () {
    expect(dnsQuery(0x1234, 'google.com'), [
      0x12,
      0x34,
      0x01,
      0x00,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      6,
      ...'google'.codeUnits,
      3,
      ...'com'.codeUnits,
      0,
      0,
      1,
      0,
      1,
    ]);
  });

  test('reply header parse', () {
    List<int> reply(int id, int flags2, {bool response = true}) => [
      id >> 8,
      id & 0xff,
      response ? 0x81 : 0x01,
      flags2,
      ...List.filled(8, 0),
    ];
    expect(dnsHeader([1, 2, 3]), isNull);
    expect(dnsHeader(reply(7, 0x83)), (id: 7, response: true, rcode: 3));
    expect(goodReply(reply(7, 0x80), 7), isTrue);
    expect(goodReply(reply(7, 0x83), 7), isTrue);
    expect(goodReply(reply(7, 0x85), 7), isTrue);
    expect(goodReply(reply(7, 0x82), 7), isFalse);
    expect(goodReply(reply(8, 0x80), 7), isFalse);
    expect(goodReply(reply(7, 0x80, response: false), 7), isFalse);
  });

  test('median', () {
    expect(median([]), isNull);
    expect(median([30, 10, 20]), 20);
    expect(median([40, 10, 30, 20]), 25);
  });

  test('sorting and the fastest', () {
    const rows = [
      DnsRow('Zed', 'z', status: DnsStatus.done, median: 10),
      DnsRow('Bee', 'b', status: DnsStatus.failed),
      DnsRow('Ant', 'a', status: DnsStatus.done, median: 10),
      DnsRow('Cat', 'c', status: DnsStatus.untested),
      DnsRow('Dog', 'd', status: DnsStatus.done, median: 5),
      DnsRow('Ape', 'e', status: DnsStatus.failed),
    ];
    expect(sortRows(rows).map((r) => r.name), [
      'Dog',
      'Ant',
      'Zed',
      'Cat',
      'Ape',
      'Bee',
    ]);
    expect(const DnsSpeedState(rows: rows).fastest?.name, 'Dog');
    expect(const DnsSpeedState().shown.map((r) => r.name), [
      'AdGuard DNS',
      'CleanBrowsing',
      'Cloudflare',
      'Control D',
      'Google Public DNS',
      'NextDNS',
      'OpenDNS',
      'Quad9',
    ]);
  });

  group('run', () {
    test('from this phone: router first, three samples each', () async {
      final asked = <String>[];
      final speed = DnsSpeed(
        routerHost: '192.168.1.1',
        probe: (server, domain, limit, stop) async {
          asked.add('${server.address} $domain');
          return server.address == '9.9.9.9' ? null : 10.0 + asked.length;
        },
      );
      final emitted = <List<DnsRow>>[];
      await speed.run(
        DnsVantage.phone,
        emit: emitted.add,
        stopped: () => false,
        stop: Completer<void>().future,
      );
      expect(asked.take(3), [
        '192.168.1.1 cloudflare.com',
        '192.168.1.1 google.com',
        '192.168.1.1 wikipedia.org',
      ]);
      expect(asked.length, 27);
      expect(emitted[1].first.status, DnsStatus.testing);
      final last = emitted.last;
      expect(last.first.router, isTrue);
      expect(last.first.median, 12);
      expect(last.last.name, 'Quad9');
      expect(last.last.status, DnsStatus.failed);
    });

    test('a server that is not an address gets no answer', () async {
      final speed = DnsSpeed(
        routerHost: 'router.lan',
        probe: (server, domain, limit, stop) async => 5,
      );
      expect(
        await speed.sample(
          DnsVantage.phone,
          const DnsRow('x', 'router.lan'),
          'google.com',
          Completer<void>().future,
        ),
        isNull,
      );
    });

    test('stop mid-run ends at the next sample', () async {
      var stop = false;
      var asked = 0;
      final speed = DnsSpeed(
        routerHost: '192.168.1.1',
        probe: (server, domain, limit, s) async {
          if (++asked == 4) stop = true;
          return 5;
        },
      );
      final emitted = <List<DnsRow>>[];
      await speed.run(
        DnsVantage.phone,
        emit: emitted.add,
        stopped: () => stop,
        stop: Completer<void>().future,
      );
      expect(asked, 4);
      expect(emitted.last[1].status, isNot(DnsStatus.done));
    });

    test('from the router: own DNS by diag, others by nslookup at the '
        'fixed server', () async {
      final ubus = FakeUbus(
        (name, params) =>
            execOk(lookupOk((params['params'] as List).first as String)),
      );
      final source = FakeSource();
      final speed = DnsSpeed(
        tools: Tools(source, ubus: ubus),
        routerHost: '192.168.1.1',
        probe: (a, b, c, d) => fail('no UDP from the router side'),
      );
      final emitted = <List<DnsRow>>[];
      await speed.run(
        DnsVantage.router,
        emit: emitted.add,
        stopped: () => false,
        stop: Completer<void>().future,
      );
      expect(source.diags.map((d) => '${d.$1} ${d.$2}'), [
        'nslookup cloudflare.com',
        'nslookup google.com',
        'nslookup wikipedia.org',
      ]);
      expect(ubus.execs.length, 24);
      expect(ubus.execs.first.command, '/usr/bin/nslookup');
      expect(ubus.execs.first.args, ['cloudflare.com', '94.140.14.14']);
      final servers = {for (final e in ubus.execs) e.args[1]};
      expect(servers, {for (final (_, s) in dnsProviders) s});
      expect(emitted.last.every((r) => r.median != null), isTrue);
    });

    test('from the router while not connected: no answer', () async {
      final speed = DnsSpeed(routerHost: '192.168.1.1');
      expect(
        await speed.sample(
          DnsVantage.router,
          const DnsRow('x', '1.1.1.1'),
          'google.com',
          Completer<void>().future,
        ),
        isNull,
      );
    });

    test('nslookup falls back to /bin/nslookup', () async {
      final ubus = FakeUbus(
        (name, params) => params['command'] == '/usr/bin/nslookup'
            ? CoreError.notFound()
            : execOk(lookupOk('google.com')),
      );
      final r = await Tools(
        FakeSource(),
        ubus: ubus,
      ).lookupAt('google.com', '8.8.8.8');
      expect(r.success, isTrue);
      expect(ubus.execs.map((e) => e.command), [
        '/usr/bin/nslookup',
        '/bin/nslookup',
      ]);
    });
  });
}
