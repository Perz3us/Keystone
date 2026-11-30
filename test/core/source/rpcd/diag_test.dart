import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';

import 'fixture_ubus.dart';

void main() {
  test('ping returns output and code with no rev', () async {
    final ubus = FixtureUbus();
    final reply = await sourceFor(ubus).diag('ping', '127.0.0.1', count: 2);
    expect(reply.data!.output, contains('2 packets transmitted'));
    expect(reply.data!.code, 0);
    expect(reply.rev, isNull);
    final call = ubus.calls('file.exec').single;
    expect(call.params, {
      'command': '/bin/ping',
      'params': ['-c', '2', '-W', '2', '127.0.0.1'],
    });
    expectReadOnly(ubus);
  });

  test('ping6 falls back to ping -6 when /bin/ping6 is absent', () async {
    final ubus = FixtureUbus(statuses: {'file__stat__bin_ping6': 4});
    await sourceFor(ubus).diag('ping6', '::1');
    expect(ubus.calls('file.exec').single.params['params'], [
      '-6',
      '-c',
      '4',
      '-W',
      '2',
      '::1',
    ]);
  });

  test('bad input gives badParam and calls nothing', () async {
    final ubus = FixtureUbus();
    final source = sourceFor(ubus);
    final bad = <(String, String, int?)>[
      ('ping', '-c1', null),
      ('ping', ';id', null),
      ('ping', r'$(id)', null),
      ('ping', '`id`', null),
      ('ping', 'a' * 254, null),
      ('ping', '', null),
      ('ping', 'x', 0),
      ('ping', 'x', 11),
      ('rm', 'x', null),
    ];
    for (final (tool, host, count) in bad) {
      await expectLater(
        source.diag(tool, host, count: count),
        throwsA(
          isA<CoreError>().having(
            (e) => e.agentCode,
            'code',
            AgentErrorCode.badParam,
          ),
        ),
        reason: '$tool $host $count',
      );
    }
    expect(ubus.log, isEmpty);
  });

  test('exec denied is a denied error', () async {
    final ubus = FixtureUbus(overlays: ['synthetic/exec_denied']);
    await expectLater(
      sourceFor(ubus).diag('nslookup', 'example.com'),
      throwsA(
        isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.denied),
      ),
    );
  });
}
