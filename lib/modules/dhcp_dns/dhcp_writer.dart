// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/services_system/services_writer.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart'
    show parseMac;

import 'dhcp_models.dart';
import 'dhcp_parse.dart';

final _leaseTime = RegExp(r'^(\d+[smhdw]?|infinite)$');
final Expando<SafeApply> _sessionSafes = Expando<SafeApply>();

class DhcpWriter {
  DhcpWriter(
    this.session,
    this.queue,
    this.reviewer, {
    Ubus? ubus,
    SafeApply Function()? safe,
  }) : _ubus = ubus,
       _safe = safe;

  factory DhcpWriter.of(WidgetRef ref) => DhcpWriter(
    ref.read(activeSessionProvider),
    ref.read(writeQueueProvider),
    ref.read(reviewerProvider),
  );

  final Session? session;
  final WriteQueue queue;
  final bool reviewer;
  final Ubus? _ubus;
  final SafeApply Function()? _safe;

  Ubus get _bus {
    final bus = _ubus;
    if (bus != null) return bus;
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return SessionUbus(s);
  }

  SafeApply _newSafe() {
    final make = _safe;
    if (make != null) return make();
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return _sessionSafes[s] ??= SafeApply.forSession(s);
  }

  static List<String> matches(
    Map<String, Map<String, Object?>> dhcp,
    String mac,
    String ip,
  ) => [
    for (final e in dhcp.entries)
      if (e.value['.type'] == 'host' &&
          (macsOf(e.value['mac']).any((m) => parseMac(m) == mac) ||
              (ip.isNotEmpty && e.value['ip'] == ip)))
        e.key,
  ];

  Future<ApplyResult> saveLease(
    Map<String, Map<String, Object?>> dhcp, {
    required String mac,
    required String ip,
    required String name,
    String ip6 = '',
    String duid = '',
    String leasetime = '',
  }) {
    final m = parseMac(mac);
    if (m == null) throw ArgumentError('Not a MAC address: $mac');
    if (ip.isNotEmpty && ipNumber(ip) == null) {
      throw ArgumentError('Not an IPv4 address: $ip');
    }
    if (leasetime.isNotEmpty && !_leaseTime.hasMatch(leasetime)) {
      throw ArgumentError('Not a lease time: $leasetime');
    }
    final values = <String, Object?>{
      if (name.isNotEmpty) 'name': name,
      'mac': m,
      if (ip.isNotEmpty) 'ip': ip,
      if (ip6.isNotEmpty) 'ip6addr': ip6,
      if (duid.isNotEmpty) 'duid': duid,
      if (leasetime.isNotEmpty) 'leasetime': leasetime,
    };
    final found = matches(dhcp, m, ip);
    return _run((uci) async {
      for (final extra in found.skip(1)) {
        await uci.delete('dhcp', extra);
      }
      if (found.isEmpty) {
        await uci.add('dhcp', 'host', values: values);
      } else {
        await uci.set('dhcp', found.first, values);
      }
    });
  }

  Future<ApplyResult> removeLease(
    Map<String, Map<String, Object?>> dhcp,
    String mac,
  ) {
    final m = parseMac(mac);
    if (m == null) throw ArgumentError('Not a MAC address: $mac');
    final found = matches(dhcp, m, '');
    return _run((uci) async {
      for (final s in found) {
        await uci.delete('dhcp', s);
      }
    });
  }

  Future<ApplyResult> _run(Future<void> Function(Uci uci) stage) async {
    if (reviewer) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return ApplyResult.done;
    }
    final bus = _bus;
    return queue.run(() async {
      final uci = Uci(bus);
      try {
        await stage(uci);
      } catch (_) {
        await uci.revert('dhcp').then((_) {}, onError: (Object _) {});
        rethrow;
      }
      final result = await _newSafe().run(
        ['dhcp'],
        mode: ApplyMode.rollback,
        confirm: ConfirmStyle.auto,
      );
      if (result == ApplyResult.done || result == ApplyResult.unprotected) {
        await ServicesWriter.rcInit(
          bus,
          'dnsmasq',
          'reload',
        ).then((_) {}, onError: (Object _) {});
      }
      return result;
    });
  }

  Future<void> restartDnsmasq() async {
    if (reviewer) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return;
    }
    final bus = _bus;
    await queue.run(() => ServicesWriter.rcInit(bus, 'dnsmasq', 'reload'));
  }
}
