// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';

typedef Script = FutureOr<Json> Function(String call, Json params);

class Bus implements Ubus {
  Bus(this.script);

  final Script script;
  final List<String> calls = <String>[];
  final List<Json> sent = <Json>[];
  bool hasConfirm = true;

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    final name = '$object.$method';
    calls.add(name);
    sent.add(params);
    return script(name, params);
  }

  @override
  Future<Json> list(String object) async => {
    'uci': {
      'apply': <String, Object?>{},
      if (hasConfirm) 'confirm': <String, Object?>{},
    },
  };

  Json lastOf(String name) => sent[calls.lastIndexOf(name)];
}

Json _dhcp(List<String> servers, {String name = 'cfg01'}) => {
  'values': {
    'lan': {'.type': 'dhcp', '.name': 'lan', '.index': 0},
    name: {
      '.type': 'dnsmasq',
      '.name': name,
      '.index': 1,
      'server': servers,
      'port': '53',
    },
  },
};

RouterSide _side(Bus bus, {List<ApplyPending>? ticks}) {
  var now = DateTime(2026, 11, 28);
  final apply = SafeApply(
    ubus: bus,
    pin: () {},
    unpin: () {},
    signIn: () async {},
    now: () => now,
    sleep: (d) async {
      await Future<void>.delayed(Duration.zero);
      now = now.add(d);
    },
  );
  if (ticks != null) apply.pending.listen(ticks.add);
  return RouterSide(bus, apply);
}

CoreError _status(int n) => CoreError.fromUbusStatus(n);

void main() {
  group('configure', () {
    late List<String> live;
    late Bus bus;

    Bus make({
      List<String> original = const ['8.8.8.8', '/lan/10.0.0.1', '127.0.0.1'],
      bool stick = true,
    }) {
      live = [...original];
      return bus = Bus((call, params) {
        switch (call) {
          case 'uci.get':
            return _dhcp(live);
          case 'uci.set':
            if (stick) {
              live = List<String>.from(
                (params['values']! as Map)['server']! as List,
              );
            }
            return {};
          default:
            return {};
        }
      });
    }

    test(
      'stages server on the real section, keeps old, applies with rollback, confirms',
      () async {
        final result = await _side(
          make(),
        ).configure('127.0.0.1', keepOld: true);
        expect(result.outcome, DnsOutcome.success);
        expect(result.message, 'Router DNS forwarding configured.');
        expect(result.servers, ['127.0.0.1', '8.8.8.8', '/lan/10.0.0.1']);
        expect(bus.lastOf('uci.set'), {
          'config': 'dhcp',
          'section': 'cfg01',
          'values': {
            'server': ['127.0.0.1', '8.8.8.8', '/lan/10.0.0.1'],
          },
        });
        expect(bus.lastOf('uci.apply'), {'rollback': true, 'timeout': 30});
        expect(bus.calls, contains('uci.confirm'));
        expect(bus.calls, isNot(contains('uci.rollback')));
      },
    );

    test(
      'only conditional rules are kept when old servers are dropped',
      () async {
        final result = await _side(
          make(),
        ).configure('127.0.0.1', keepOld: false);
        expect(result.servers, ['127.0.0.1', '/lan/10.0.0.1']);
      },
    );

    test('a wrong readback rolls back with the readback message', () async {
      final result = await _side(
        make(original: ['8.8.8.8'], stick: false),
      ).configure('127.0.0.1', keepOld: true);
      expect(result.outcome, DnsOutcome.failed);
      expect(
        result.message,
        'The router did not keep the new settings, so they were undone.',
      );
      expect(bus.calls, contains('uci.rollback'));
      expect(bus.calls, isNot(contains('uci.confirm')));
    });

    test('a refused apply reverts dhcp and says so', () async {
      final bus = Bus((call, params) {
        if (call == 'uci.apply') throw _status(2);
        return call == 'uci.get' ? _dhcp(['8.8.8.8']) : {};
      });
      final result = await _side(bus).configure('127.0.0.1', keepOld: true);
      expect(
        result.message,
        'The router refused the change, so the pending edits were dropped.',
      );
      expect(bus.calls, contains('uci.revert'));
      expect(bus.lastOf('uci.revert'), {'config': 'dhcp'});
    });

    test('a router without uci confirm applies unprotected', () async {
      final bus = make()..hasConfirm = false;
      final result = await _side(bus).configure('127.0.0.1', keepOld: true);
      expect(result.outcome, DnsOutcome.success);
      expect(result.unprotected, isTrue);
      expect(bus.lastOf('uci.apply'), {'rollback': false});
    });

    test('never confirmed: rolled back', () async {
      final bus = Bus((call, params) {
        if (call == 'session.access') throw CoreError.unreachable();
        return call == 'uci.get' ? _dhcp(['8.8.8.8']) : {};
      });
      final result = await _side(bus).configure('127.0.0.1', keepOld: true);
      expect(result.outcome, DnsOutcome.rolledBack);
      expect(bus.calls, isNot(contains('uci.confirm')));
    });

    test(
      'losing the connection after an unprotected apply is ambiguous',
      () async {
        final bus = Bus((call, params) {
          if (call == 'uci.apply') throw CoreError.unreachable();
          return call == 'uci.get' ? _dhcp(['8.8.8.8']) : {};
        })..hasConfirm = false;
        final result = await _side(bus).configure('127.0.0.1', keepOld: true);
        expect(result.outcome, DnsOutcome.ambiguous);
        expect(result.message, contains('did not confirm it clearly'));
      },
    );

    test('read failure, unparsable config and staging failures', () async {
      var result = await _side(
        Bus((c, p) => throw CoreError.timeout()),
      ).configure('x', keepOld: true);
      expect(
        result.message,
        startsWith('Couldn\'t read the router\'s DNS settings:'),
      );

      result = await _side(
        Bus((c, p) => {'values': 5}),
      ).configure('x', keepOld: true);
      expect(result.message, 'Couldn\'t read the router\'s DNS settings.');

      result = await _side(
        Bus((c, p) => c == 'uci.set' ? throw _status(6) : _dhcp(['1.1.1.1'])),
      ).configure('x', keepOld: true);
      expect(
        result.message,
        'The dnsmasq forwarder settings could not be written.',
      );

      result = await _side(
        Bus(
          (c, p) =>
              c == 'uci.set' ? throw CoreError.timeout() : _dhcp(['1.1.1.1']),
        ),
      ).configure('x', keepOld: true);
      expect(
        result.message,
        startsWith('Exception while staging UCI configuration:'),
      );
    });

    test('with no dnsmasq section it stages on the anonymous name', () async {
      final bus = Bus(
        (c, p) => c == 'uci.get' ? {'values': <String, Object?>{}} : {},
      );
      await _side(bus).configure('127.0.0.1', keepOld: true);
      expect(bus.lastOf('uci.set')['section'], '@dnsmasq[0]');
    });

    test(
      'the only mutating calls are the staging and the apply flow',
      () async {
        await _side(make()).configure('127.0.0.1', keepOld: true);
        const allowed = {
          'uci.get',
          'uci.set',
          'uci.apply',
          'uci.confirm',
          'session.access',
        };
        expect(bus.calls.toSet().difference(allowed), isEmpty);
      },
    );
  });

  group('revert', () {
    test('removes only the matched rule and keeps the order', () async {
      var live = ['9.9.9.9', '127.0.0.1', '/lan/10.0.0.1', '8.8.8.8'];
      final bus = Bus((call, params) {
        if (call == 'uci.get') return _dhcp(live);
        if (call == 'uci.set') {
          live = List<String>.from(
            (params['values']! as Map)['server']! as List,
          );
        }
        return {};
      });
      final result = await _side(bus).revert('127.0.0.1');
      expect(result.outcome, DnsOutcome.success);
      expect(result.message, 'Router DNS forwarding removed.');
      expect(result.servers, ['9.9.9.9', '/lan/10.0.0.1', '8.8.8.8']);
      expect(bus.calls, contains('uci.confirm'));
    });

    test('removing the last server deletes the option', () async {
      var live = ['127.0.0.1'];
      final bus = Bus((call, params) {
        if (call == 'uci.get') return _dhcp(live);
        if (call == 'uci.delete') live = [];
        return {};
      });
      final result = await _side(bus).revert('127.0.0.1');
      expect(result.outcome, DnsOutcome.success);
      expect(bus.lastOf('uci.delete'), {
        'config': 'dhcp',
        'section': 'cfg01',
        'options': ['server'],
      });
    });

    test('a vanished rule aborts without writing', () async {
      final bus = Bus((c, p) => _dhcp(['8.8.8.8']));
      final result = await _side(bus).revert('127.0.0.1');
      expect(
        result.message,
        'The forwarding rule is already gone from the router, so there was nothing to undo.',
      );
      expect(
        bus.calls.where(
          (c) => c == 'uci.set' || c == 'uci.delete' || c == 'uci.apply',
        ),
        isEmpty,
      );
    });

    test('a duplicated rule aborts without writing', () async {
      final bus = Bus((c, p) => _dhcp(['127.0.0.1', 'localhost']));
      final result = await _side(bus).revert('127.0.0.1');
      expect(
        result.message,
        'More than one forwarding rule matches, so nothing was undone.',
      );
      expect(
        bus.calls.where(
          (c) => c == 'uci.set' || c == 'uci.delete' || c == 'uci.apply',
        ),
        isEmpty,
      );
    });

    test('a rule that is still there after the apply is undone', () async {
      final bus = Bus(
        (c, p) => c == 'uci.get' ? _dhcp(['127.0.0.1', '8.8.8.8']) : {},
      );
      final result = await _side(bus).revert('127.0.0.1');
      expect(
        result.message,
        'The router did not keep the removal, so it was undone.',
      );
      expect(bus.calls, contains('uci.rollback'));
    });
  });

  group('service', () {
    test('rc list gives the name and enabled flag', () async {
      final bus = Bus(
        (c, p) => {
          'AdGuardHome': {'enabled': true, 'running': false},
          'dnsmasq': {'enabled': true},
        },
      );
      final service = await _side(bus).service();
      expect(service.name, 'AdGuardHome');
      expect(service.enabled, isTrue);
      expect(service.manageable, isTrue);
    });

    test(
      'rc missing falls back to getInitList, then the enabled exec',
      () async {
        final bus = Bus((c, p) {
          if (c == 'rc.list') throw _status(4);
          if (c == 'luci.getInitList') {
            return {
              'adguardhome': {'index': 50},
            };
          }
          if (c == 'file.exec') return {'code': 0};
          throw _status(4);
        });
        final service = await _side(bus).service();
        expect(service.name, 'adguardhome');
        expect(service.enabled, isTrue);
        expect(bus.lastOf('file.exec'), {
          'command': '/etc/init.d/adguardhome',
          'params': ['enabled'],
        });
      },
    );

    test('a non-zero exit code is disabled', () async {
      final bus = Bus((c, p) {
        if (c == 'rc.list') return {'adguardhome': <String, Object?>{}};
        return {'code': 1};
      });
      expect((await _side(bus).service()).enabled, isFalse);
    });

    test(
      'no init script found is not manageable, unreadable keeps the rows',
      () async {
        expect(
          (await _side(
            Bus((c, p) => {'dnsmasq': <String, Object?>{}}),
          ).service()).manageable,
          isFalse,
        );
        expect(
          (await _side(Bus((c, p) => throw _status(6))).service()).manageable,
          isTrue,
        );
      },
    );

    test('actions use rc init, then file exec', () async {
      var bus = Bus((c, p) => {'result': 0});
      expect(await _side(bus).serviceAction('adguardhome', 'restart'), isTrue);
      expect(bus.lastOf('rc.init'), {
        'name': 'adguardhome',
        'action': 'restart',
      });
      expect(bus.calls, isNot(contains('file.exec')));

      bus = Bus((c, p) {
        if (c == 'rc.init') throw _status(4);
        return {'code': 0};
      });
      expect(await _side(bus).serviceAction('adguardhome', 'start'), isTrue);
      expect(bus.lastOf('file.exec'), {
        'command': '/etc/init.d/adguardhome',
        'params': ['start'],
      });

      bus = Bus((c, p) => c == 'rc.init' ? {'result': 1} : {'code': 3});
      expect(await _side(bus).serviceAction('adguardhome', 'stop'), isFalse);
    });

    test('memory comes from %MEM times the memory total', () async {
      final bus = Bus((c, p) {
        if (c == 'luci.getProcessList') {
          return {
            'result': [
              {'COMMAND': '/sbin/init', '%MEM': '0.1'},
              {'COMMAND': '/usr/bin/AdGuardHome -c x', '%MEM': '2.0'},
            ],
          };
        }
        return {
          'memory': {'total': 256 * 1024 * 1024},
        };
      });
      expect(await _side(bus).memoryMb(), closeTo(5.12, 1e-9));
    });

    test('no adguard process means no figure', () async {
      final bus = Bus((c, p) => {'result': <Object?>[]});
      expect(await _side(bus).memoryMb(), isNull);
    });

    test('a denied read is not called again', () async {
      final bus = Bus((c, p) {
        if (c == 'luci.getProcessList') throw _status(6);
        return {'memory': <String, Object?>{}};
      });
      final side = _side(bus);
      await side.memoryMb();
      await side.memoryMb();
      expect(bus.calls.where((c) => c == 'luci.getProcessList'), hasLength(1));
    });

    test('the firewall is read once until a dns write', () async {
      final bus = Bus((c, p) {
        if (c == 'uci.get' && p['config'] == 'firewall') {
          return {
            'values': {
              'r': {'.type': 'redirect', 'src_dport': '53'},
            },
          };
        }
        return {'result': <Object?>[]};
      });
      final side = _side(bus);
      expect((await side.facts()).dnat, isTrue);
      await side.facts();
      expect(bus.calls.where((c) => c == 'uci.get'), hasLength(1));
    });

    test('router ipv6 addresses come from the interface dump', () async {
      final bus = Bus(
        (c, p) => {
          'interface': [
            {
              'ipv6-address': [
                {'address': 'fd12::1'},
              ],
              'ipv6-prefix-assignment': [
                {
                  'local-address': {'address': '2001:db8::1'},
                },
              ],
            },
            {'interface': 'wan'},
          ],
        },
      );
      expect(await _side(bus).v6Addresses(), {'fd12::1', '2001:db8::1'});
    });
  });

  group('demo', () {
    test('answers with the fixed results and touches nothing', () async {
      final side = RouterSide.demo();
      expect((await side.facts()).memoryMb, 5.4);
      expect((await side.service()).enabled, isTrue);
      expect(await side.serviceAction('adguardhome', 'restart'), isTrue);
      final current = (await side.dnsmasq(forwarder: '127.0.0.1')).servers;
      expect(current, ['127.0.0.1', '1.1.1.1']);
      expect((await side.configure('127.0.0.1', keepOld: true)).servers, [
        '127.0.0.1',
        '1.1.1.1',
      ]);
      expect((await side.configure('127.0.0.1', keepOld: false)).servers, [
        '127.0.0.1',
      ]);
      final reverted = await side.revert('127.0.0.1');
      expect(reverted.outcome, DnsOutcome.success);
      expect(reverted.servers, ['1.1.1.1']);
      expect(await side.v6Addresses(), isEmpty);
    });
  });
}
