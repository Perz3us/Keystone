// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/modules/services_system/services_parse.dart';
import 'package:keystone/modules/services_system/services_provider.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart'
    show parseMac;
import 'package:keystone/utils/error_words.dart';

import 'dhcp_models.dart';
import 'dhcp_parse.dart';
import 'dhcp_writer.dart';

const notRunningText = "The address service isn't running on this router.";

class DhcpState {
  const DhcpState({
    this.dns = const DnsSettings(),
    this.summary,
    this.endpoint,
    this.fixed = const [],
    this.given = const [],
    this.subnets = const [],
    this.devices = const [],
    this.dhcp = const {},
    this.dnsmasqStopped = false,
    this.restarting = false,
    this.loading = false,
    this.error,
  });

  final DnsSettings dns;
  final String? summary;
  final String? endpoint;
  final List<FixedAddress> fixed;
  final List<GivenAddress> given;
  final List<Subnet> subnets;
  final List<Device> devices;
  final Map<String, Map<String, Object?>> dhcp;
  final bool dnsmasqStopped;
  final bool restarting;
  final bool loading;
  final String? error;

  String get lookedUpBy {
    final s = summary;
    if (s != null && s.startsWith('ISP')) return 'Your internet provider';
    if (s != null) return s;
    return dns.servers.isEmpty
        ? 'Your internet provider'
        : dns.servers.join(', ');
  }

  FixedAddress? fixedFor(String mac) {
    final m = parseMac(mac);
    return m == null
        ? null
        : fixed.where((f) => fixedMacs([f]).contains(m)).firstOrNull;
  }
}

class DhcpNotifier extends AutoDisposeFamilyNotifier<DhcpState, String?> {
  bool _restarting = false;
  bool _ready = false;
  bool _askedExtra = false;
  final Map<String, Sections> _extra = {};
  Map<String, Map<String, Object?>>? _demoDhcp;
  DhcpWriter Function()? writerFor;
  Ubus Function()? busFor;
  int Function() now = () => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  bool get _reviewer => ref.read(reviewerProvider);

  @override
  DhcpState build(String? routerId) {
    final async = ref.watch(moduleProvider((routerId, servicesQuery)));
    final devices =
        ref.watch(allDevicesProvider(routerId)).valueOrNull?.data?.devices ??
        const <Device>[];
    final net = ref.watch(networkProvider(routerId)).valueOrNull?.data;
    final live = async.valueOrNull?.data;
    _ready = live != null;
    final data = _demoDhcp == null ? live : _withDhcp(live, _demoDhcp!);
    if (live != null && !_askedExtra && !_reviewer) {
      _askedExtra = true;
      final missing = missingDoConfigs(live);
      if (missing.isNotEmpty) unawaited(_readExtra(missing));
    }
    final fixed = parseFixed(data);
    final sum = summaryOf(data, net, _extra);
    final dnsmasq = parseServices(
      data,
    ).where((s) => s.name == 'dnsmasq').firstOrNull;
    return DhcpState(
      dns: parseDns(data),
      summary: sum.summary,
      endpoint: sum.endpoint,
      fixed: fixed,
      given: parseGiven(devices, fixed, now()),
      subnets: parseSubnets(data, net),
      devices: devices,
      dhcp: _rawDhcp(data),
      dnsmasqStopped: dnsmasq != null && !dnsmasq.running,
      restarting: _restarting,
      loading: live == null && async.isLoading,
      error: live == null && async.hasError ? errorWords(async.error) : null,
    );
  }

  static Map<String, Map<String, Object?>> _rawDhcp(ModuleData? d) => {
    for (final e
        in (d?.configs['dhcp'] ?? const <String, UciSection>{}).entries)
      e.key: e.value.raw,
  };

  static ModuleData _withDhcp(
    ModuleData? d,
    Map<String, Map<String, Object?>> dhcp,
  ) => ModuleData.fromJson({
    ...?d?.raw,
    'configs': {...?readMap(d?.raw['configs']), 'dhcp': dhcp},
  });

  Ubus? get _bus {
    final inject = busFor;
    if (inject != null) return inject();
    final s = ref.read(activeSessionProvider);
    return s == null ? null : SessionUbus(s);
  }

  Future<void> _readExtra(List<String> configs) async {
    final bus = _bus;
    if (bus == null) return;
    var found = false;
    await Future.wait([
      for (final c in configs)
        bus.call('uci', 'get', {'config': c}).then((r) {
          final values = readMap(r['values']);
          if (values == null) return;
          _extra[c] = {
            for (final e in values.entries) e.key: ?readMap(e.value),
          };
          found = true;
        }, onError: (Object _) {}),
    ]);
    if (found) ref.invalidateSelf();
  }

  DhcpWriter _writer() =>
      writerFor?.call() ??
      DhcpWriter(
        ref.read(activeSessionProvider),
        ref.read(writeQueueProvider),
        _reviewer,
      );

  Future<void> refresh() async {
    _askedExtra = false;
    await Future.wait([
      ref
          .read(moduleProvider((arg, servicesQuery)).notifier)
          .refresh()
          .then((_) {}, onError: (Object _) {}),
      ref
          .read(allDevicesProvider(arg).notifier)
          .refresh()
          .then((_) {}, onError: (Object _) {}),
    ]);
  }

  Future<String> restart() async {
    if (state.dnsmasqStopped) return notRunningText;
    _restarting = true;
    state = _copy();
    String words;
    try {
      await _writer().restartDnsmasq();
      words = 'Restarted.';
    } catch (e) {
      words = "That didn't work: ${errorWords(e)}";
    }
    _restarting = false;
    state = _copy();
    return words;
  }

  DhcpState _copy() => DhcpState(
    dns: state.dns,
    summary: state.summary,
    endpoint: state.endpoint,
    fixed: state.fixed,
    given: state.given,
    subnets: state.subnets,
    devices: state.devices,
    dhcp: state.dhcp,
    dnsmasqStopped: state.dnsmasqStopped,
    restarting: _restarting,
    loading: state.loading,
    error: state.error,
  );

  Future<bool> saveLease({
    required String mac,
    required String ip,
    required String name,
    String ip6 = '',
    String duid = '',
    String leasetime = '',
  }) async {
    if (!_ready) return false;
    final dhcp = state.dhcp;
    final link = ref.keepAlive();
    try {
      final r = await _writer().saveLease(
        dhcp,
        mac: mac,
        ip: ip,
        name: name,
        ip6: ip6,
        duid: duid,
        leasetime: leasetime,
      );
      if (_reviewer) {
        final found = DhcpWriter.matches(dhcp, parseMac(mac) ?? mac, ip);
        _demoDhcp = {
          for (final e in dhcp.entries)
            if (!found.contains(e.key)) e.key: e.value,
          found.firstOrNull ?? 'demo_$mac': {
            '.type': 'host',
            'name': name,
            'mac': parseMac(mac) ?? mac,
            'ip': ip,
            if (ip6.isNotEmpty) 'ip6addr': ip6,
            if (duid.isNotEmpty) 'duid': duid,
            if (leasetime.isNotEmpty) 'leasetime': leasetime,
          },
        };
        ref.invalidateSelf();
      } else {
        await refresh();
      }
      return r == ApplyResult.done || r == ApplyResult.unprotected;
    } catch (_) {
      return false;
    } finally {
      link.close();
    }
  }

  Future<bool> removeLease(String mac) async {
    if (!_ready) return false;
    final dhcp = state.dhcp;
    final link = ref.keepAlive();
    try {
      final r = await _writer().removeLease(dhcp, mac);
      if (_reviewer) {
        final found = DhcpWriter.matches(dhcp, parseMac(mac) ?? mac, '');
        _demoDhcp = {
          for (final e in dhcp.entries)
            if (!found.contains(e.key)) e.key: e.value,
        };
        ref.invalidateSelf();
      } else {
        await refresh();
      }
      return r == ApplyResult.done || r == ApplyResult.unprotected;
    } catch (_) {
      return false;
    } finally {
      link.close();
    }
  }
}

final dhcpProvider = NotifierProvider.autoDispose
    .family<DhcpNotifier, DhcpState, String?>(DhcpNotifier.new);
