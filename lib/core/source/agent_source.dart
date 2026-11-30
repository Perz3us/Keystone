import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/enums.dart';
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
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/source/source.dart';

class AgentSource implements RouterSource {
  AgentSource(this.session, {DateTime Function() clock = DateTime.now})
    : _clock = clock;

  static const String object = 'keystone.agent';

  final Session session;
  final DateTime Function() _clock;

  @override
  Future<Reply<Info>> info() {
    return _run<Info>('info', const <String, Object?>{}, Info.fromJson);
  }

  @override
  Future<Reply<Home>> home({String? rev}) {
    return _run<Home>('home', <String, Object?>{'rev': ?rev}, Home.fromJson);
  }

  @override
  Future<Reply<DevicesData>> devices({bool offline = false, String? rev}) {
    return _run<DevicesData>('devices', <String, Object?>{
      if (offline) 'offline': true,
      'rev': ?rev,
    }, DevicesData.fromJson);
  }

  @override
  Future<Reply<DeviceDetail>> device(String mac, {String? rev}) {
    return _run<DeviceDetail>('device', <String, Object?>{
      'mac': mac,
      'rev': ?rev,
    }, DeviceDetail.fromJson);
  }

  @override
  Future<Reply<WifiData>> wifi({String? rev}) {
    return _run<WifiData>('wifi', <String, Object?>{
      'rev': ?rev,
    }, WifiData.fromJson);
  }

  @override
  Future<Reply<WifiKey>> wifiKey(String id) {
    return _run<WifiKey>('wifi_key', <String, Object?>{
      'id': id,
    }, WifiKey.fromJson);
  }

  @override
  Future<Reply<Modem>> modem({String? id, bool full = false, String? rev}) {
    return _run<Modem>('modem', <String, Object?>{
      'id': ?id,
      if (full) 'full': true,
      'rev': ?rev,
    }, Modem.fromJson);
  }

  @override
  Future<Reply<RouterStatus>> router({String? rev}) {
    return _run<RouterStatus>('router', <String, Object?>{
      'rev': ?rev,
    }, RouterStatus.fromJson);
  }

  @override
  Future<Reply<NetworkData>> network({String? rev}) {
    return _run<NetworkData>('network', <String, Object?>{
      'rev': ?rev,
    }, NetworkData.fromJson);
  }

  @override
  Future<Reply<TrafficData>> traffic(String period, {String? rev}) {
    return _run<TrafficData>('traffic', <String, Object?>{
      'period': period,
      'rev': ?rev,
    }, TrafficData.fromJson);
  }

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) {
    return _run<ModuleData>('module', <String, Object?>{
      ...params,
      'id': id,
      'rev': ?rev,
    }, ModuleData.fromJson);
  }

  @override
  Future<Reply<DiagResult>> diag(String tool, String host, {int? count}) {
    return _run<DiagResult>('diag', <String, Object?>{
      'tool': tool,
      'host': host,
      'count': ?count,
    }, DiagResult.fromJson);
  }

  Future<Reply<T>> _run<T>(
    String method,
    Map<String, Object?> params,
    T Function(Map<String, Object?> json) parse,
  ) async {
    final raw = await session.call(object, method, params);
    final Envelope envelope;
    try {
      envelope = Envelope.fromJson(raw);
    } on Object {
      throw CoreError.badReply();
    }
    final at = _clock();
    final failure = envelope.error;
    if (failure != null) {
      if (failure.code == AgentErrorCode.notFound) {
        throw CoreError.notFound(
          agentMessage: failure.message,
          agentCode: AgentErrorCode.notFound,
        );
      }
      throw CoreError.agent(failure.code, failure.message);
    }
    if (envelope.same) {
      return Reply<T>(
        data: null,
        same: true,
        rev: envelope.rev,
        up: envelope.up,
        errors: envelope.errors,
        origin: Origin.agent,
        at: at,
      );
    }
    final data = envelope.data;
    if (data == null) throw CoreError.badReply();
    final T model;
    try {
      model = parse(data);
    } on Object {
      throw CoreError.badReply();
    }
    return Reply<T>(
      data: model,
      same: false,
      rev: envelope.rev,
      up: envelope.up,
      errors: envelope.errors,
      origin: Origin.agent,
      at: at,
    );
  }
}
