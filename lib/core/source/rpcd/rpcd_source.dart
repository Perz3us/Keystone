import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/devices.dart';
import 'package:keystone/core/source/rpcd/diag.dart';
import 'package:keystone/core/source/rpcd/home.dart';
import 'package:keystone/core/source/rpcd/info.dart';
import 'package:keystone/core/source/rpcd/modem.dart';
import 'package:keystone/core/source/rpcd/module.dart';
import 'package:keystone/core/source/rpcd/network.dart';
import 'package:keystone/core/source/rpcd/router.dart';
import 'package:keystone/core/source/rpcd/traffic.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/rpcd/wifi.dart';
import 'package:keystone/core/source/source.dart';

class RpcdSource implements RouterSource {
  RpcdSource(this._ubus, {DateTime Function() clock = DateTime.now})
    : _clock = clock;

  final Ubus _ubus;
  final DateTime Function() _clock;
  final RpcdState _state = RpcdState();

  Future<void> _coreCheck(Rpc rpc) async {
    if (_state.coreChecked) return;
    final results = await Future.wait([
      rpc.attempt(() => rpc.sysBoard()),
      rpc.attempt(() => rpc.sysInfo()),
      rpc.attempt(() => rpc.uci('network')),
    ]);
    if (results.every((r) => r.$2?.kind == CoreErrorKind.denied)) {
      throw CoreError.denied();
    }
    _state.coreChecked = true;
  }

  Future<Reply<T>> _run<T>(
    String? rev,
    Future<Json> Function(Rpc rpc) build,
    T Function(Json json) parse, {
    bool plain = false,
  }) async {
    final rpc = Rpc(_ubus, _state, _clock);
    await _coreCheck(rpc);
    final data = await build(rpc);
    if (rpc.allFailed) throw rpc.firstError!;
    double? up;
    String? newRev;
    if (!plain) {
      newRev = revOf(data);
      try {
        up = readDouble((await rpc.sysInfo())['uptime']);
      } on CoreError catch (error) {
        if (sectionOf(error) == null) rethrow;
      }
    }
    final at = _clock();
    if (newRev != null && rev == newRev) {
      return Reply<T>(
        data: null,
        same: true,
        rev: newRev,
        up: up,
        errors: rpc.errors,
        origin: Origin.rpcd,
        at: at,
      );
    }
    final T model;
    try {
      model = parse(data);
    } on Object {
      throw CoreError.badReply();
    }
    return Reply<T>(
      data: model,
      same: false,
      rev: newRev,
      up: up,
      errors: rpc.errors,
      origin: Origin.rpcd,
      at: at,
    );
  }

  ModemStack? _stack(Info? caps) {
    if (caps == null || caps.modem == ModemSource.unknown) return null;
    return ModemStack(caps.modem.wire, <Json>[
      for (final m in caps.modems)
        if (m.id != null)
          <String, Object?>{'id': m.id, 'label': m.label ?? m.id},
    ]);
  }

  @override
  Future<Reply<Info>> info() => _run<Info>(null, buildInfo, Info.fromJson);

  @override
  Future<Reply<Home>> home({String? rev, Info? caps}) =>
      _run<Home>(rev, (rpc) => buildHome(rpc, _stack(caps)), Home.fromJson);

  @override
  Future<Reply<DevicesData>> devices({bool offline = false, String? rev}) =>
      _run<DevicesData>(
        rev,
        (rpc) => buildDevices(rpc, offline: offline),
        DevicesData.fromJson,
      );

  @override
  Future<Reply<DeviceDetail>> device(String mac, {String? rev}) async {
    if (!macParam.hasMatch(mac)) {
      throw CoreError.agent(
        AgentErrorCode.badParam,
        'mac must look like aa:bb:cc:dd:ee:ff',
      );
    }
    return await _run<DeviceDetail>(
      rev,
      (rpc) => buildDevice(rpc, mac),
      DeviceDetail.fromJson,
    );
  }

  @override
  Future<Reply<WifiData>> wifi({String? rev}) =>
      _run<WifiData>(rev, buildWifi, WifiData.fromJson);

  @override
  Future<Reply<WifiKey>> wifiKey(String id) async {
    if (!wifiIdPattern.hasMatch(id)) {
      throw CoreError.agent(AgentErrorCode.badParam, 'id has bad characters');
    }
    return await _run<WifiKey>(
      null,
      (rpc) => buildWifiKey(rpc, id),
      WifiKey.fromJson,
      plain: true,
    );
  }

  @override
  Future<Reply<Modem>> modem({
    String? id,
    bool full = false,
    String? rev,
    Info? caps,
  }) {
    return _run<Modem>(rev, (rpc) async {
      final stack = _stack(caps) ?? await detectModem(rpc);
      return buildModem(rpc, stack, id: id, full: full);
    }, Modem.fromJson);
  }

  @override
  Future<Reply<RouterStatus>> router({String? rev, Info? caps}) =>
      _run<RouterStatus>(
        rev,
        (rpc) => buildRouter(rpc, _stack(caps)),
        RouterStatus.fromJson,
      );

  @override
  Future<Reply<NetworkData>> network({String? rev}) =>
      _run<NetworkData>(rev, buildNetwork, NetworkData.fromJson);

  @override
  Future<Reply<TrafficData>> traffic(String period, {String? rev}) async {
    if (!trafficPeriods.contains(period)) {
      throw CoreError.agent(AgentErrorCode.badParam, 'unknown period');
    }
    return await _run<TrafficData>(
      rev,
      (rpc) => buildTraffic(rpc, period),
      TrafficData.fromJson,
    );
  }

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
    Info? caps,
  }) async {
    final checked = validateModule(id, params);
    return _run<ModuleData>(
      rev,
      (rpc) => buildModule(rpc, id, checked, _stack(caps)),
      ModuleData.fromJson,
    );
  }

  @override
  Future<Reply<DiagResult>> diag(String tool, String host, {int? count}) async {
    validateDiag(tool, host, count);
    return await _run<DiagResult>(
      null,
      (rpc) => buildDiag(rpc, tool, host, count),
      DiagResult.fromJson,
      plain: true,
    );
  }
}
