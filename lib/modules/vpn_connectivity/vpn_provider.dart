// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/utils/error_words.dart';

import 'vpn_models.dart';
import 'vpn_parse.dart';
import 'vpn_writer.dart';

const vpnQuery = ModuleQuery('vpn', polls: false);

class VpnState {
  const VpnState({
    this.data = const VpnData(),
    this.pending = const {},
    this.ready = false,
    this.loading = false,
    this.error,
  });

  final VpnData data;
  final Set<String> pending;
  final bool ready;
  final bool loading;
  final String? error;

  List<VpnItem> get items => vpnItems(data);
}

class VpnNotifier extends AutoDisposeFamilyNotifier<VpnState, String?> {
  Set<String> _pending = {};
  final Map<String, bool> _demo = {};
  final Configs _extra = {};
  bool _askedExtra = false;
  VpnWriter Function()? writerFor;
  Ubus Function()? busFor;

  bool get _reviewer => ref.read(reviewerProvider);

  @override
  VpnState build(String? routerId) {
    final async = ref.watch(moduleProvider((routerId, vpnQuery)));
    final net = ref.watch(networkProvider(routerId)).valueOrNull?.data;
    final reply = async.valueOrNull;
    final live = reply?.data;
    if (live != null &&
        reply!.origin == Origin.agent &&
        !_askedExtra &&
        !_reviewer) {
      _askedExtra = true;
      final missing = missingConfigs(live);
      if (missing.isNotEmpty) unawaited(_readExtra(missing));
    }
    return VpnState(
      data: _withDemo(parseVpn(live, net, _extra)),
      pending: _pending,
      ready: live != null,
      loading: live == null && async.isLoading,
      error: live == null && async.hasError ? errorWords(async.error) : null,
    );
  }

  VpnData _withDemo(VpnData d) {
    if (_demo.isEmpty) return d;
    bool? on(VpnKind k, String id) => _demo['${k.name}/$id'];
    final ts = on(VpnKind.tailscale, 'tailscale');
    final dns = on(VpnKind.nextdns, 'nextdns');
    final cf = on(VpnKind.cloudflared, 'cloudflared');
    return VpnData(
      wireguard: d.wireguard,
      openvpn: [
        for (final o in d.openvpn)
          switch (on(VpnKind.openvpn, o.name)) {
            final v? => OvpnLink(name: o.name, enabled: v, running: v),
            null => o,
          },
      ],
      tailscale: ts == null
          ? d.tailscale
          : TailscaleLink(
              configured: true,
              running: ts,
              node: d.tailscale.node,
              ip: d.tailscale.ip,
              state: ts ? 'Running' : 'Stopped',
              peers: d.tailscale.peers,
              section: d.tailscale.section,
            ),
      nextdns: dns == null ? d.nextdns : _flip(d.nextdns, dns),
      cloudflared: cf == null ? d.cloudflared : _flip(d.cloudflared, cf),
    );
  }

  static DaemonLink _flip(DaemonLink l, bool on) => DaemonLink(
    configured: true,
    enabled: on,
    running: on,
    label: l.label,
    section: l.section,
  );

  Ubus? get _bus {
    final inject = busFor;
    if (inject != null) return inject();
    final s = ref.read(activeSessionProvider);
    return s == null ? null : SessionUbus(s);
  }

  Future<void> _readExtra(List<String> configs) async {
    final bus = _bus;
    if (bus == null) return;
    final link = ref.keepAlive();
    var found = false;
    await Future.wait([
      for (final c in configs)
        bus.call('uci', 'get', {'config': c}).then((r) {
          final values = readMap(r['values']);
          if (values == null) return;
          _extra[c] = {
            for (final e in values.entries)
              if (readMap(e.value) case final m?) e.key: UciSection.fromJson(m),
          };
          found = true;
        }, onError: (Object _) {}),
    ]);
    if (found) ref.invalidateSelf();
    link.close();
  }

  VpnWriter _writer() =>
      writerFor?.call() ??
      VpnWriter(
        ref.read(activeSessionProvider),
        ref.read(writeQueueProvider),
        _reviewer,
      );

  Future<void> refresh() => _again()();

  Future<void> Function() _again() {
    final module = ref.read(moduleProvider((arg, vpnQuery)).notifier);
    final net = ref.read(networkProvider(arg).notifier);
    return () {
      _askedExtra = false;
      return Future.wait([
        module.refresh().then((_) {}, onError: (Object _) {}),
        net.refresh().then((_) {}, onError: (Object _) {}),
      ]);
    };
  }

  void _push() => state = VpnState(
    data: state.data,
    pending: _pending,
    ready: state.ready,
    loading: state.loading,
    error: state.error,
  );

  Future<bool> toggle(VpnItem item, bool on) async {
    if (!state.ready || _pending.contains(item.key)) return false;
    final reviewer = _reviewer;
    final again = _again();
    final d = state.data;
    final w = _writer();
    final Future<void> Function() job;
    switch (item.kind) {
      case VpnKind.openvpn:
        if (!d.openvpn.any((o) => o.name == item.id)) return false;
        job = () => w.openvpn(
          item.id,
          on,
          othersOn: d.openvpn.any((o) => o.name != item.id && o.enabled),
        );
      case VpnKind.tailscale:
        job = () => w.tailscale(on, section: d.tailscale.section);
      case VpnKind.nextdns:
        job = () => w.nextdns(on, section: d.nextdns.section);
      case VpnKind.cloudflared:
        job = () => w.cloudflared(on, section: d.cloudflared.section);
      case VpnKind.wireguard:
        return false;
    }
    final link = ref.keepAlive();
    _pending = {..._pending, item.key};
    _push();
    var good = true;
    try {
      await job();
      if (reviewer) _demo[item.key] = on;
    } catch (_) {
      good = false;
    }
    if (!reviewer) await again();
    _pending = {..._pending}..remove(item.key);
    if (reviewer) {
      ref.invalidateSelf();
    } else {
      _push();
    }
    link.close();
    return good;
  }
}

final vpnProvider = NotifierProvider.autoDispose
    .family<VpnNotifier, VpnState, String?>(VpnNotifier.new);
