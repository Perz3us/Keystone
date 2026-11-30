// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/source.dart';

typedef Json = Map<String, Object?>;

typedef DiagAnswer = Object? Function(String tool, String host, int? count);

String pingOk(String host, {int sent = 2, int got = 2, double avg = 12.3}) {
  final lines = [
    'PING $host ($host): 56 data bytes',
    for (var i = 0; i < got; i++)
      '64 bytes from $host: seq=$i ttl=57 time=${avg.toStringAsFixed(1)} ms',
    '',
    '--- $host ping statistics ---',
    '$sent packets transmitted, $got packets received, '
        '${((sent - got) * 100 / sent).round()}% packet loss',
    if (got > 0)
      'round-trip min/avg/max = ${avg.toStringAsFixed(1)}/'
          '${avg.toStringAsFixed(1)}/${(avg + 1).toStringAsFixed(1)} ms',
  ];
  return lines.join('\n');
}

String pingLost(String host, {int sent = 2}) =>
    pingOk(host, sent: sent, got: 0);

String lookupOk(String name) =>
    'Server:\t\t127.0.0.1\nAddress:\t127.0.0.1:53\n\n'
    'Non-authoritative answer:\nName:\t$name\nAddress: 192.168.50.10\n';

Object? healthyDiag(String tool, String host, int? count) => switch (tool) {
  'ping' || 'ping6' => (pingOk(host, sent: count ?? 4, got: count ?? 4), 0),
  'nslookup' => (lookupOk(host), 0),
  _ => (' 1  192.168.1.1  1.0 ms\n', 0),
};

Json wanIface({
  String name = 'wan',
  String proto = 'dhcp',
  bool up = true,
  List<String> ipv4 = const ['192.168.10.2'],
  List<String> ipv6 = const [],
  String? gateway = '192.168.10.1',
  bool wan = true,
  String device = 'eth0.2',
}) => {
  'name': name,
  'proto': proto,
  'up': up,
  'device': device,
  'ipv4': ipv4,
  'ipv6': ipv6,
  'gateway': ?gateway,
  'wan': wan,
};

const Json lanIface = {
  'name': 'lan',
  'proto': 'static',
  'up': true,
  'device': 'br-lan',
  'ipv4': ['192.168.1.1'],
  'ipv6': <String>[],
  'gateway': '',
  'wan': false,
};

Json defaultRoute({String gateway = '192.168.10.1', String iface = 'wan'}) => {
  'iface': iface,
  'destination': '0.0.0.0',
  'gateway': gateway,
  'mask': '0.0.0.0',
};

Json diagnosticsStatus({
  List<Json>? routes,
  List<Json> neighbours = const [],
  Json? conntrack,
}) => {
  'id': 'diagnostics',
  'status': {
    'routes': {
      'v4': routes ?? [defaultRoute()],
    },
    'neighbours': neighbours,
    'conntrack': ?conntrack,
  },
};

Json firewallConfig({
  bool forwarding = true,
  String? forwardingEnabled,
  String masq = '1',
  String? mtuFix,
}) => {
  'id': 'firewall',
  'configs': {
    'firewall': {
      'wan': {'.type': 'zone', 'name': 'wan', 'masq': masq, 'mtu_fix': ?mtuFix},
      if (forwarding)
        'fwd': {
          '.type': 'forwarding',
          'src': 'lan',
          'dest': 'wan',
          'enabled': ?forwardingEnabled,
        },
    },
  },
};

Reply<T> reply<T>(T data) => Reply<T>(
  data: data,
  same: false,
  rev: null,
  up: null,
  errors: const {},
  origin: Origin.rpcd,
  at: DateTime(2026),
);

class FakeSource implements RouterSource {
  FakeSource({
    this.infoError,
    List<Json>? interfaces,
    Json? diagnostics,
    Json? firewall,
    this.status,
    this.logs = const {},
    DiagAnswer? diag,
    this.gate,
  }) : interfaces = interfaces ?? [wanIface(), lanIface],
       diagnostics = diagnostics ?? diagnosticsStatus(),
       firewall = firewall ?? firewallConfig(),
       answer = diag ?? healthyDiag;

  Object? infoError;
  List<Json>? interfaces;
  Json? diagnostics;
  Json? firewall;
  Json? status;
  Map<String, List<String>> logs;
  DiagAnswer answer;
  Completer<void>? gate;
  final Map<String, Completer<void>> holds = {};
  final List<String> calls = [];
  final List<(String, String, int?)> diags = [];

  @override
  Future<Reply<Info>> info() async {
    calls.add('info');
    final error = infoError;
    if (error != null) throw error;
    return reply(Info.fromJson(const {'api': 1}));
  }

  @override
  Future<Reply<NetworkData>> network({String? rev}) async {
    calls.add('network');
    final list = interfaces;
    if (list == null) throw CoreError.timeout();
    return reply(NetworkData.fromJson({'interfaces': list}));
  }

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) async {
    calls.add(params.isEmpty ? 'module $id' : 'module $id ${params['kind']}');
    final Json? data = switch (id) {
      'diagnostics' => diagnostics,
      'firewall' => firewall,
      'logs' =>
        logs[params['kind']] == null
            ? null
            : {
                'id': 'logs',
                'status': {
                  'lines': [
                    for (final text in logs[params['kind']]!)
                      {'source': 'test', 'text': text},
                  ],
                },
              },
      _ => null,
    };
    if (data == null) throw CoreError.notFound();
    return reply(ModuleData.fromJson(data));
  }

  @override
  Future<Reply<RouterStatus>> router({String? rev}) async {
    calls.add('router');
    final data = status;
    if (data == null) throw CoreError.timeout();
    return reply(RouterStatus.fromJson(data));
  }

  @override
  Future<Reply<DiagResult>> diag(String tool, String host, {int? count}) async {
    calls.add('diag $tool $host');
    diags.add((tool, host, count));
    final wait = gate;
    if (wait != null) await wait.future;
    final hold = holds[host];
    if (hold != null) await hold.future;
    final out = answer(tool, host, count);
    if (out is Exception || out is Error) throw out!;
    final (text, code) = out as (String, int);
    return reply(DiagResult.fromJson({'output': text, 'code': code}));
  }

  @override
  Future<Reply<Home>> home({String? rev}) => throw UnimplementedError();

  @override
  Future<Reply<DevicesData>> devices({bool offline = false, String? rev}) =>
      throw UnimplementedError();

  @override
  Future<Reply<DeviceDetail>> device(String mac, {String? rev}) =>
      throw UnimplementedError();

  @override
  Future<Reply<WifiData>> wifi({String? rev}) => throw UnimplementedError();

  @override
  Future<Reply<WifiKey>> wifiKey(String id) => throw UnimplementedError();

  @override
  Future<Reply<Modem>> modem({String? id, bool full = false, String? rev}) =>
      throw UnimplementedError();

  @override
  Future<Reply<TrafficData>> traffic(String period, {String? rev}) =>
      throw UnimplementedError();
}

class AppStub {
  AppStub({this.reviewer = false});

  bool reviewer;
}
