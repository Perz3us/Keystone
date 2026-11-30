// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';

String zoneName(String zone) => switch (zone.toLowerCase()) {
  'wan' => 'the internet',
  'lan' => 'your home network',
  'guest' => 'guest Wi-Fi',
  '' || '*' => 'anywhere',
  _ => zone,
};

bool _isOn(String? value, bool fallback) {
  if (value == null) return fallback;
  final v = value.trim().toLowerCase();
  if (v == '1' || v == 'true' || v == 'on' || v == 'yes') return true;
  if (v == '0' || v == 'false' || v == 'off' || v == 'no') return false;
  return fallback;
}

String _upper(String? value, String fallback) {
  final v = value?.trim() ?? '';
  return v.isEmpty ? fallback : v.toUpperCase();
}

String _family(String? value) {
  final v = (value ?? '').trim().toLowerCase();
  return switch (v) {
    'ipv4' || 'ip4' || '4' => 'ipv4',
    'ipv6' || 'ip6' || '6' => 'ipv6',
    _ => 'any',
  };
}

class FirewallDefaults {
  const FirewallDefaults({
    this.section,
    this.input = 'ACCEPT',
    this.output = 'ACCEPT',
    this.forward = 'REJECT',
    this.synFlood = false,
    this.flowOffloading = false,
    this.flowOffloadingHw = false,
  });

  final String? section;
  final String input;
  final String output;
  final String forward;
  final bool synFlood;
  final bool flowOffloading;
  final bool flowOffloadingHw;
}

class FirewallZone {
  const FirewallZone({
    required this.name,
    required this.input,
    required this.output,
    required this.forward,
    required this.masq,
    required this.masq6,
    required this.networks,
  });

  final String name;
  final String input;
  final String output;
  final String forward;
  final bool masq;
  final bool masq6;
  final List<String> networks;
}

class ZoneLink {
  const ZoneLink({required this.src, required this.dest});

  final String src;
  final String dest;
}

class PortForward {
  const PortForward({
    this.section = '',
    this.name = '',
    this.src = 'wan',
    this.srcPort = '',
    this.dest = 'lan',
    this.destIp = '',
    this.destPort = '',
    this.proto = 'tcp',
    this.srcIp = '',
    this.reflection = true,
    this.enabled = true,
    this.family = 'any',
    this.options = const <String, Object?>{},
  });

  final String section;
  final String name;
  final String src;
  final String srcPort;
  final String dest;
  final String destIp;
  final String destPort;
  final String proto;
  final String srcIp;
  final bool reflection;
  final bool enabled;
  final String family;
  final Map<String, Object?> options;
}

class FirewallRule {
  const FirewallRule({
    this.section = '',
    this.name = '',
    this.src = '',
    this.dest = '',
    this.target = 'DROP',
    this.enabled = true,
    this.proto = 'any',
    this.srcMac = const <String>[],
    this.srcIp = '',
    this.destIp = '',
    this.destPort = '',
    this.family = 'any',
    this.options = const <String, Object?>{},
  });

  final String section;
  final String name;
  final String src;
  final String dest;
  final String target;
  final bool enabled;
  final String proto;
  final List<String> srcMac;
  final String srcIp;
  final String destIp;
  final String destPort;
  final String family;
  final Map<String, Object?> options;
}

class FirewallConfig {
  const FirewallConfig({
    this.backend = FirewallKind.unknown,
    this.defaults = const FirewallDefaults(),
    this.zones = const <FirewallZone>[],
    this.forwardings = const <ZoneLink>[],
    this.forwards = const <PortForward>[],
    this.rules = const <FirewallRule>[],
    this.readable = false,
    this.detail,
  });

  factory FirewallConfig.from(
    ModuleData data, {
    Map<String, SectionError> errors = const <String, SectionError>{},
  }) {
    final backend = FirewallKind.from(data.status['backend']);
    final sections = <UciSection>[...?data.configs['firewall']?.values]
      ..sort((a, b) => (a.index ?? 1 << 30).compareTo(b.index ?? 1 << 30));
    String text(UciSection s, String key) => s.option(key)?.trim() ?? '';
    String joined(UciSection s, String key) => s.list(key).join(' ').trim();

    var defaults = const FirewallDefaults();
    var seenDefaults = false;
    final zones = <FirewallZone>[];
    final forwardings = <ZoneLink>[];
    final forwards = <PortForward>[];
    final rules = <FirewallRule>[];
    for (final s in sections) {
      final section = s.name ?? '';
      switch (s.type) {
        case 'defaults' when !seenDefaults:
          seenDefaults = true;
          defaults = FirewallDefaults(
            section: section,
            input: _upper(s.option('input'), 'ACCEPT'),
            output: _upper(s.option('output'), 'ACCEPT'),
            forward: _upper(s.option('forward'), 'REJECT'),
            synFlood:
                _isOn(s.option('syn_flood'), false) ||
                _isOn(s.option('synflood_protect'), false),
            flowOffloading: _isOn(s.option('flow_offloading'), false),
            flowOffloadingHw: _isOn(s.option('flow_offloading_hw'), false),
          );
        case 'zone':
          final name = text(s, 'name');
          zones.add(
            FirewallZone(
              name: name.isEmpty ? section : name,
              input: _upper(s.option('input'), 'REJECT'),
              output: _upper(s.option('output'), 'ACCEPT'),
              forward: _upper(s.option('forward'), 'REJECT'),
              masq: _isOn(s.option('masq'), false),
              masq6: _isOn(s.option('masq6'), false),
              networks: s.list('network'),
            ),
          );
        case 'forwarding':
          forwardings.add(ZoneLink(src: text(s, 'src'), dest: text(s, 'dest')));
        case 'redirect':
          if (text(s, 'target').toUpperCase() == 'SNAT') break;
          final srcPort = text(s, 'src_dport');
          final proto = joined(s, 'proto').toLowerCase();
          forwards.add(
            PortForward(
              section: section,
              name: text(s, 'name'),
              src: text(s, 'src').isEmpty ? 'wan' : text(s, 'src'),
              srcPort: srcPort,
              dest: text(s, 'dest').isEmpty ? 'lan' : text(s, 'dest'),
              destIp: text(s, 'dest_ip'),
              destPort: text(s, 'dest_port').isEmpty
                  ? srcPort
                  : text(s, 'dest_port'),
              proto: proto.isEmpty ? 'tcp' : proto,
              srcIp: text(s, 'src_ip'),
              reflection: _isOn(s.option('reflection'), true),
              enabled: _isOn(s.option('enabled'), true),
              family: _family(s.option('family')),
              options: s.options,
            ),
          );
        case 'rule':
          final proto = joined(s, 'proto').toLowerCase();
          rules.add(
            FirewallRule(
              section: section,
              name: text(s, 'name'),
              src: text(s, 'src'),
              dest: text(s, 'dest'),
              target: _upper(s.option('target'), 'DROP'),
              enabled: _isOn(s.option('enabled'), true),
              proto: proto.isEmpty ? 'any' : proto,
              srcMac: [
                for (final m in s.list('src_mac'))
                  for (final one in m.split(RegExp(r'\s+')))
                    if (one.isNotEmpty) one.toUpperCase().replaceAll('-', ':'),
              ],
              srcIp: text(s, 'src_ip'),
              destIp: text(s, 'dest_ip'),
              destPort: text(s, 'dest_port'),
              family: _family(s.option('family')),
              options: s.options,
            ),
          );
      }
    }
    final readable = seenDefaults || zones.isNotEmpty;
    String? detail;
    if (!readable) {
      if (errors['firewall'] == SectionError.denied) {
        detail = "This sign-in can't read them.";
      } else if (errors['firewall'] == SectionError.missing ||
          !data.configs.containsKey('firewall')) {
        detail = 'This router has no firewall settings.';
      }
    }
    return FirewallConfig(
      backend: backend,
      defaults: defaults,
      zones: zones,
      forwardings: forwardings,
      forwards: forwards,
      rules: rules,
      readable: readable,
      detail: detail,
    );
  }

  final FirewallKind backend;
  final FirewallDefaults defaults;
  final List<FirewallZone> zones;
  final List<ZoneLink> forwardings;
  final List<PortForward> forwards;
  final List<FirewallRule> rules;
  final bool readable;
  final String? detail;

  FirewallZone? zone(String name) {
    final wanted = name.toLowerCase();
    for (final z in zones) {
      if (z.name.toLowerCase() == wanted) return z;
    }
    return null;
  }

  String? get primaryLanZone {
    for (final f in forwardings) {
      if (f.dest.toLowerCase() == 'wan' &&
          f.src.isNotEmpty &&
          f.src.toLowerCase() != 'wan') {
        return f.src;
      }
    }
    final lan = zone('lan');
    if (lan != null) return lan.name;
    for (final z in zones) {
      if (!z.masq && !z.name.toLowerCase().contains('wan')) return z.name;
    }
    return null;
  }
}
