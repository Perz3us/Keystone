// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/modules/adguard_home/data/router_dns.dart';

const String _defaultService = 'adguardhome';

class AghService {
  const AghService({
    required this.name,
    required this.enabled,
    required this.manageable,
  });

  final String name;
  final bool? enabled;
  final bool manageable;
}

class RouterFacts {
  const RouterFacts({this.service, this.memoryMb, this.dnat});

  factory RouterFacts.fromJson(Map<String, Object?> json) {
    final name = readString(json['service']);
    return RouterFacts(
      service: name == null
          ? null
          : AghService(
              name: name,
              enabled: readBool(json['enabled']),
              manageable: readBool(json['manageable']) ?? true,
            ),
      memoryMb: readDouble(json['memory_mb']),
      dnat: readBool(json['dnat']),
    );
  }

  final AghService? service;
  final double? memoryMb;
  final bool? dnat;

  Map<String, Object?> toJson() => <String, Object?>{
    'service': service?.name,
    'enabled': service?.enabled,
    'manageable': service?.manageable,
    'memory_mb': memoryMb,
    'dnat': dnat,
  };
}

enum DnsOutcome { success, rolledBack, ambiguous, failed }

class DnsResult {
  const DnsResult(
    this.outcome,
    this.message, {
    this.servers = const [],
    this.unprotected = false,
  });

  final DnsOutcome outcome;
  final String message;
  final List<String> servers;
  final bool unprotected;
}

const Set<CoreErrorKind> _gone = {
  CoreErrorKind.denied,
  CoreErrorKind.methodMissing,
  CoreErrorKind.notFound,
};

const Set<CoreErrorKind> _refused = {..._gone, CoreErrorKind.ubus};

const Duration _demoDelay = Duration(milliseconds: 300);

class RouterSide {
  RouterSide(Ubus ubus, SafeApply apply)
    : _bus = ubus,
      _apply = apply,
      demo = false;

  RouterSide.demo() : _bus = null, _apply = null, demo = true;

  final Ubus? _bus;
  final SafeApply? _apply;
  final bool demo;
  final Set<String> _dead = <String>{};
  bool? _dnat;
  bool _dnatRead = false;

  Ubus get _u => _bus!;

  Future<T?> _read<T>(String key, Future<T?> Function() task) async {
    if (_dead.contains(key)) return null;
    try {
      return await task();
    } on CoreError catch (e) {
      if (_gone.contains(e.kind)) _dead.add(key);
      return null;
    }
  }

  Future<Json> _exec(String command, List<String> params) =>
      _u.call('file', 'exec', {'command': command, 'params': params});

  Future<AghService> service() async {
    if (demo) {
      return const AghService(
        name: _defaultService,
        enabled: true,
        manageable: true,
      );
    }
    final entries =
        await _read('rc', () => _u.call('rc', 'list', {})) ??
        await _read('luci.init', () => _u.call('luci', 'getInitList', {}));
    if (entries == null) {
      return const AghService(
        name: _defaultService,
        enabled: null,
        manageable: true,
      );
    }
    final name = const [
      'adguardhome',
      'AdGuardHome',
    ].where(entries.containsKey).firstOrNull;
    if (name == null) {
      return const AghService(
        name: _defaultService,
        enabled: null,
        manageable: false,
      );
    }
    final listed = readBool(readMap(entries[name])?['enabled']);
    final enabled =
        listed ??
        await _read<bool>('enabled', () async {
          final reply = await _exec('/etc/init.d/$name', ['enabled']);
          return readInt(reply['code']) == 0;
        });
    return AghService(name: name, enabled: enabled, manageable: true);
  }

  Future<double?> memoryMb() async {
    if (demo) return 5.4;
    final list = await _read(
      'proc',
      () => _u.call('luci', 'getProcessList', {}),
    );
    final result = list?['result'];
    if (result is! List) return null;
    for (final item in result) {
      final process = readMap(item);
      final command = readString(process?['COMMAND']) ?? '';
      if (!command.contains('AdGuardHome') &&
          !command.contains('adguardhome')) {
        continue;
      }
      final percent = readDouble(process?['%MEM']);
      final info = await _read('sys', () => _u.call('system', 'info', {}));
      final total = readInt(readMap(info?['memory'])?['total']);
      if (percent == null || total == null) return null;
      return percent / 100 * total / 1048576;
    }
    return null;
  }

  Future<bool?> _firewall() async {
    if (_dnatRead) return _dnat;
    final reply = await _read('fw', () => Uci(_u).get('firewall'));
    if (reply == null) return null;
    _dnatRead = true;
    return _dnat = hasDnat(uciSections(readMap(reply['values'])));
  }

  Future<RouterFacts> facts() async => RouterFacts(
    service: await service(),
    memoryMb: await memoryMb(),
    dnat: demo ? false : await _firewall(),
  );

  Future<bool> serviceAction(String name, String action) async {
    if (demo) {
      await Future<void>.delayed(_demoDelay);
      return true;
    }
    final viaRc = await _read<bool>('rc.init', () async {
      final reply = await _u.call('rc', 'init', {
        'name': name,
        'action': action,
      });
      final result = reply['result'];
      return result == null || result == 0 || result == true;
    });
    if (viaRc ?? false) return true;
    final reply = await _read(
      'init.exec',
      () => _exec('/etc/init.d/$name', [action]),
    );
    return readInt(reply?['code']) == 0;
  }

  Future<Set<String>> v6Addresses() async {
    if (demo) return <String>{};
    final dump = await _read(
      'v6',
      () => _u.call('network.interface', 'dump', {}),
    );
    final out = <String>{};
    final interfaces = dump?['interface'];
    for (final item in interfaces is List ? interfaces : const []) {
      final iface = readMap(item);
      for (final key in const ['ipv6-address', 'ipv6-prefix-assignment']) {
        final entries = iface?[key];
        for (final entry in entries is List ? entries : const []) {
          final map = readMap(entry);
          final address =
              readString(map?['address']) ??
              readString(readMap(map?['local-address'])?['address']);
          if (address != null) out.add(address);
        }
      }
    }
    return out;
  }

  Future<List<Section>?> _dhcp() async {
    final reply = await Uci(_u).get('dhcp');
    final values = readMap(reply['values']);
    return values == null ? null : uciSections(values);
  }

  Future<({List<String> servers, int port, bool dnat})> dnsmasq({
    required String forwarder,
  }) async {
    if (demo) return (servers: [forwarder, '1.1.1.1'], port: 5353, dnat: false);
    final sections = await _dhcp();
    final section = dnsmasqSection(sections ?? const []);
    return (
      servers: serversOf(section),
      port: dnsmasqPort(section),
      dnat: await _firewall() ?? false,
    );
  }

  Future<DnsResult> configure(String forwarder, {required bool keepOld}) =>
      _change(
        forwarder,
        plan: (current) =>
            configuredServers(forwarder, current, keepOld: keepOld),
        refuse: (_) => null,
        right: (live, servers) => live.any((s) => targetsAdGuard(s, forwarder)),
        stageFailed: 'The dnsmasq forwarder settings could not be written.',
        mismatch:
            'The router did not keep the new settings, so they were undone.',
        done: 'Router DNS forwarding configured.',
        crash: 'DNS setup failed',
      );

  Future<DnsResult> revert(String forwarder) => _change(
    forwarder,
    plan: (current) => planRevert(forwarder, current).remaining,
    refuse: (current) {
      final check = planRevert(forwarder, current);
      if (check.state == RevertState.missing) {
        return 'The forwarding rule is already gone from the router, so there was nothing to undo.';
      }
      return check.state == RevertState.ambiguous
          ? 'More than one forwarding rule matches, so nothing was undone.'
          : null;
    },
    right: (live, servers) =>
        !live.any((s) => targetsAdGuard(s, forwarder)) &&
        listEquals(live, servers),
    stageFailed: 'The updated forwarder settings could not be written.',
    mismatch: 'The router did not keep the removal, so it was undone.',
    done: 'Router DNS forwarding removed.',
    crash: 'DNS revert failed',
  );

  Future<DnsResult> _change(
    String forwarder, {
    required List<String> Function(List<String> current) plan,
    required String? Function(List<String> current) refuse,
    required bool Function(List<String> live, List<String> planned) right,
    required String stageFailed,
    required String mismatch,
    required String done,
    required String crash,
  }) async {
    if (demo) {
      await Future<void>.delayed(_demoDelay);
      final current = [forwarder, '1.1.1.1'];
      final servers = plan(current);
      return DnsResult(DnsOutcome.success, done, servers: servers);
    }
    try {
      _dnatRead = false;
      final List<Section>? sections;
      try {
        sections = await _dhcp();
      } on CoreError catch (e) {
        return DnsResult(
          DnsOutcome.failed,
          "Couldn't read the router's DNS settings: ${e.message}",
        );
      }
      if (sections == null) {
        return const DnsResult(
          DnsOutcome.failed,
          "Couldn't read the router's DNS settings.",
        );
      }
      final dnsmasq = dnsmasqSection(sections);
      final current = serversOf(dnsmasq);
      final refusal = refuse(current);
      if (refusal != null) return DnsResult(DnsOutcome.failed, refusal);
      final servers = plan(current);
      final name = readString(dnsmasq?['.name']) ?? '@dnsmasq[0]';
      final uci = Uci(_u);
      try {
        if (servers.isEmpty) {
          await uci.delete('dhcp', name, options: ['server']);
        } else {
          await uci.set('dhcp', name, {'server': servers});
        }
      } on CoreError catch (e) {
        return DnsResult(
          DnsOutcome.failed,
          _refused.contains(e.kind)
              ? stageFailed
              : 'Exception while staging UCI configuration: ${e.message}',
        );
      }
      return await _commit(
        servers,
        (live) => right(live, servers),
        mismatch: mismatch,
        done: done,
      );
    } catch (e) {
      return DnsResult(DnsOutcome.failed, '$crash: $e');
    }
  }

  Future<DnsResult> _commit(
    List<String> servers,
    bool Function(List<String> live) right, {
    required String mismatch,
    required String done,
  }) async {
    final apply = _apply!;
    var pending = false;
    var checked = false;
    final ticks = apply.pending.listen((tick) {
      pending = true;
      if (!tick.reachable) {
        checked = false;
        return;
      }
      if (checked) return;
      checked = true;
      unawaited(_verdict(apply, right));
    });
    try {
      final result = await apply.run(
        const ['dhcp'],
        mode: ApplyMode.rollback,
        confirm: ConfirmStyle.ask,
        timeout: const Duration(seconds: 30),
      );
      switch (result) {
        case ApplyResult.done:
          return DnsResult(DnsOutcome.success, done, servers: servers);
        case ApplyResult.unprotected:
          return DnsResult(
            DnsOutcome.success,
            done,
            servers: servers,
            unprotected: true,
          );
        case ApplyResult.undone:
          return DnsResult(DnsOutcome.failed, mismatch);
        case ApplyResult.rolledBack:
          return const DnsResult(
            DnsOutcome.rolledBack,
            'The router could not be reached after the change, so it went back to the old settings after 30 seconds.',
          );
      }
    } on CoreError catch (e) {
      final linkDown =
          e.kind == CoreErrorKind.unreachable ||
          e.kind == CoreErrorKind.timeout;
      if (pending || linkDown) {
        return const DnsResult(
          DnsOutcome.ambiguous,
          'The change was applied, but the router did not confirm it clearly. Check the router status.',
        );
      }
      return const DnsResult(
        DnsOutcome.failed,
        'The router refused the change, so the pending edits were dropped.',
      );
    } finally {
      await ticks.cancel();
    }
  }

  Future<void> _verdict(
    SafeApply apply,
    bool Function(List<String> live) right,
  ) async {
    try {
      final sections = await _dhcp();
      final live = serversOf(dnsmasqSection(sections ?? const []));
      if (sections != null && right(live)) {
        apply.keep();
        return;
      }
    } on CoreError {
      apply.undo();
      return;
    }
    apply.undo();
  }
}
