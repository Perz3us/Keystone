import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/modules/firewall_security/firewall_config.dart';

import 'support.dart';

void main() {
  test('parses a fw4 style config', () {
    final c = FirewallConfig.from(moduleOf(sample()));
    expect(c.readable, isTrue);
    expect(c.backend, FirewallKind.fw4);
    expect(c.defaults.section, 'cfg01');
    expect(c.defaults.forward, 'REJECT');
    expect(c.defaults.synFlood, isTrue);
    expect(c.zones.map((z) => z.name), ['lan', 'wan']);
    expect(c.zone('WAN')!.masq, isTrue);
    expect(c.zone('wan')!.networks, ['wan', 'wan6']);
    expect(c.forwardings.single.src, 'lan');
    final f = c.forwards.single;
    expect(f.name, 'SSH Forward');
    expect(f.destPort, '22');
    expect(f.reflection, isTrue);
    expect(f.enabled, isTrue);
    expect(f.family, 'any');
    expect(c.rules, hasLength(2));
    expect(c.rules.first.target, 'ACCEPT');
  });

  test('fw3 style config gives the same shape', () {
    final fw3 = {
      'cfg01': sec('defaults', 'cfg01', 0, {
        'input': 'ACCEPT',
        'syn_flood': '1',
      }),
      'cfg02': sec('zone', 'cfg02', 1, {
        'name': 'wan',
        'input': 'REJECT',
        'masq': '1',
        'network': 'wan wan6',
      }),
      'cfg03': sec('redirect', 'cfg03', 2, {
        'src': 'wan',
        'src_dport': '80',
        'dest_ip': '192.168.1.5',
        'proto': ['tcp', 'udp'],
      }),
    };
    final c = FirewallConfig.from(moduleOf(fw3, backend: 'fw3'));
    expect(c.backend, FirewallKind.fw3);
    expect(c.readable, isTrue);
    expect(c.defaults.synFlood, isTrue);
    expect(c.zones.single.name, 'wan');
    expect(c.forwards.single.proto, 'tcp udp');
    expect(c.forwards.single.destPort, '80');
    expect(c.forwards.single.dest, 'lan');
  });

  test('sections follow their index, not the map order', () {
    final s = sample();
    final shuffled = {'u2': s['u2']!, 'u1': s['u1']!, 'lan': s['lan']!};
    final c = FirewallConfig.from(moduleOf(shuffled));
    expect(c.rules.map((r) => r.name), ['Allow-DHCP-Renew', 'Block cam']);
  });

  test('missing options get defaults', () {
    final c = FirewallConfig.from(
      moduleOf({
        'd': sec('defaults', 'd', 0),
        'z': sec('zone', 'z', 1),
        'r': sec('rule', 'r', 2),
        'p': sec('redirect', 'p', 3),
      }),
    );
    expect(c.defaults.input, 'ACCEPT');
    expect(c.defaults.output, 'ACCEPT');
    expect(c.defaults.forward, 'REJECT');
    expect(c.defaults.synFlood, isFalse);
    expect(c.defaults.flowOffloading, isFalse);
    expect(c.zones.single.name, 'z');
    expect(c.rules.single.proto, 'any');
    expect(c.rules.single.enabled, isTrue);
    expect(c.forwards.single.src, 'wan');
    expect(c.forwards.single.proto, 'tcp');
    expect(c.forwards.single.reflection, isTrue);
  });

  test('flags read 1 and true as on', () {
    final c = FirewallConfig.from(
      moduleOf({
        'd': sec('defaults', 'd', 0, {
          'flow_offloading': 'true',
          'flow_offloading_hw': '1',
        }),
        'p': sec('redirect', 'p', 1, {'enabled': '0', 'reflection': '0'}),
      }),
    );
    expect(c.defaults.flowOffloading, isTrue);
    expect(c.defaults.flowOffloadingHw, isTrue);
    expect(c.forwards.single.enabled, isFalse);
    expect(c.forwards.single.reflection, isFalse);
  });

  test('src_mac as string or list, upper case with colons', () {
    final c = FirewallConfig.from(
      moduleOf({
        'a': sec('rule', 'a', 0, {'src_mac': 'aa-bb-cc-dd-ee-ff'}),
        'b': sec('rule', 'b', 1, {
          'src_mac': ['11:22:33:44:55:66', '77-88-99-aa-bb-cc'],
        }),
        'z': sec('zone', 'z', 2),
      }),
    );
    expect(c.rules[0].srcMac, ['AA:BB:CC:DD:EE:FF']);
    expect(c.rules[1].srcMac, ['11:22:33:44:55:66', '77:88:99:AA:BB:CC']);
  });

  test('unknown options are kept on the section', () {
    final c = FirewallConfig.from(
      moduleOf({
        'p': sec('redirect', 'p', 0, {'weird': 'x', 'src_dport': '1'}),
        'z': sec('zone', 'z', 1),
      }),
    );
    expect(c.forwards.single.options['weird'], 'x');
  });

  test('not readable without defaults and zones, with the reason', () {
    final none = FirewallConfig.from(moduleOf({}, withConfig: false));
    expect(none.readable, isFalse);
    expect(none.detail, 'This router has no firewall settings.');
    final denied = FirewallConfig.from(
      moduleOf({}, withConfig: false),
      errors: {'firewall': SectionError.denied},
    );
    expect(denied.detail, "This sign-in can't read them.");
    final empty = FirewallConfig.from(moduleOf({'r': sec('rule', 'r', 0)}));
    expect(empty.readable, isFalse);
    expect(empty.detail, isNull);
  });

  test('primary LAN zone', () {
    expect(FirewallConfig.from(moduleOf(sample())).primaryLanZone, 'lan');
    final byForwarding = FirewallConfig.from(
      moduleOf({
        'a': sec('zone', 'a', 0, {'name': 'home'}),
        'b': sec('zone', 'b', 1, {'name': 'wan'}),
        'f': sec('forwarding', 'f', 2, {'src': 'home', 'dest': 'wan'}),
      }),
    );
    expect(byForwarding.primaryLanZone, 'home');
    final byName = FirewallConfig.from(
      moduleOf({
        'a': sec('zone', 'a', 0, {'name': 'iot'}),
        'b': sec('zone', 'b', 1, {'name': 'lan'}),
      }),
    );
    expect(byName.primaryLanZone, 'lan');
    final fallback = FirewallConfig.from(
      moduleOf({
        'a': sec('zone', 'a', 0, {'name': 'internet', 'masq': '1'}),
        'b': sec('zone', 'b', 1, {'name': 'wan2'}),
        'c': sec('zone', 'c', 2, {'name': 'iot'}),
      }),
    );
    expect(fallback.primaryLanZone, 'iot');
    final none = FirewallConfig.from(
      moduleOf({
        'a': sec('zone', 'a', 0, {'name': 'wan', 'masq': '1'}),
      }),
    );
    expect(none.primaryLanZone, isNull);
  });
}
