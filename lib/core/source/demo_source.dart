import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/envelope.dart';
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

class DemoSource implements RouterSource {
  DemoSource({
    Future<String> Function(String path)? load,
    DateTime Function() clock = DateTime.now,
    Random? random,
  }) : _load = load ?? rootBundle.loadString,
       _clock = clock,
       _random = random ?? Random();

  final Future<String> Function(String path) _load;
  final DateTime Function() _clock;
  final Random _random;
  final Map<String, Map<String, Object?>> _envelopes =
      <String, Map<String, Object?>>{};
  static final Map<String, int> _calls = <String, int>{};

  static const Set<String> _rateKeys = <String>{'rx_rate', 'tx_rate'};
  static const Set<String> _counterParents = <String>{'wan_bytes', 'bytes'};

  Future<Map<String, Object?>> _envelope(String name) async {
    final cached = _envelopes[name];
    if (cached != null) return cached;
    final decoded = jsonDecode(await _load('assets/demo/$name.json'));
    if (decoded is! Map<String, Object?>) throw CoreError.badReply();
    return _envelopes[name] = decoded;
  }

  Object? _alive(Object? value, String? key, String? parent, int calls) {
    if (value is Map) {
      return <String, Object?>{
        for (final entry in value.entries)
          '${entry.key}': _alive(entry.value, '${entry.key}', key, calls),
      };
    }
    if (value is List) {
      return <Object?>[
        for (final item in value) _alive(item, null, key, calls),
      ];
    }
    if (value is num) {
      if (_rateKeys.contains(key) || parent == 'rates') {
        return (value * (0.7 + _random.nextDouble() * 0.6)).round();
      }
      if (_counterParents.contains(parent) && (key == 'rx' || key == 'tx')) {
        return value + calls * 25000 + _random.nextInt(1000);
      }
    }
    return value;
  }

  Future<Reply<T>> _reply<T>(
    String name,
    T Function(Map<String, Object?> json) parse,
  ) async {
    final calls = _calls[name] = (_calls[name] ?? 0) + 1;
    final envelope = Envelope.fromJson(await _envelope(name));
    final data = envelope.data;
    if (data == null) throw CoreError.badReply();
    final live = _alive(data, null, null, calls) as Map<String, Object?>;
    return Reply<T>(
      data: parse(live),
      same: false,
      rev: null,
      up: (envelope.up ?? 0) + calls * 3,
      errors: envelope.errors,
      origin: Origin.demo,
      at: _clock(),
    );
  }

  @override
  Future<Reply<Info>> info() => _reply('info', Info.fromJson);

  @override
  Future<Reply<Home>> home({String? rev}) => _reply('home', Home.fromJson);

  @override
  Future<Reply<DevicesData>> devices({bool offline = false, String? rev}) =>
      _reply('devices', DevicesData.fromJson);

  @override
  Future<Reply<DeviceDetail>> device(String mac, {String? rev}) =>
      _reply('device', DeviceDetail.fromJson);

  @override
  Future<Reply<WifiData>> wifi({String? rev}) =>
      _reply('wifi', WifiData.fromJson);

  @override
  Future<Reply<WifiKey>> wifiKey(String id) =>
      _reply('wifi_key', WifiKey.fromJson);

  @override
  Future<Reply<Modem>> modem({String? id, bool full = false, String? rev}) =>
      _reply('modem', Modem.fromJson);

  @override
  Future<Reply<RouterStatus>> router({String? rev}) =>
      _reply('router', RouterStatus.fromJson);

  @override
  Future<Reply<NetworkData>> network({String? rev}) =>
      _reply('network', NetworkData.fromJson);

  @override
  Future<Reply<TrafficData>> traffic(String period, {String? rev}) =>
      _reply('traffic', TrafficData.fromJson);

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) {
    const named = <String>{
      'logs',
      'packages',
      'firewall',
      'backup',
      'reboot',
      'diagnostics',
      'parental',
      'sqm',
      'services',
      'vpn',
    };
    return _reply(
      named.contains(id) ? 'module_$id' : 'module',
      ModuleData.fromJson,
    );
  }

  @override
  Future<Reply<DiagResult>> diag(String tool, String host, {int? count}) async {
    try {
      return await _reply('diag_$tool', DiagResult.fromJson);
    } catch (_) {
      return _reply('diag', DiagResult.fromJson);
    }
  }
}
