import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/agent_source.dart';
import 'package:keystone/core/source/rpcd/rpcd_source.dart';
import 'package:keystone/core/source/source.dart';

class SourcePicker implements RouterSource {
  SourcePicker(this._agent, this._makeRpcd);

  final AgentSource _agent;
  final RpcdSource Function() _makeRpcd;

  RpcdSource? _rpcd;
  Future<bool>? _probe;
  int _generation = 0;
  bool _agentOn = false;
  Set<String> _methods = <String>{};
  Reply<Info>? _infoReply;

  Info? caps;
  String? agentHint;

  RpcdSource get _fallback => _rpcd ??= _makeRpcd();

  void reset() {
    _clear();
    _rpcd = null;
  }

  void _clear() {
    _generation++;
    _probe = null;
    _agentOn = false;
    _methods = <String>{};
    _infoReply = null;
    caps = null;
    agentHint = null;
  }

  Future<bool> _ensureProbed() {
    final existing = _probe;
    if (existing != null) return existing;
    late final Future<bool> probe;
    probe = _doProbe().then(
      (decided) {
        if (!decided && identical(_probe, probe)) _probe = null;
        return decided;
      },
      onError: (Object error) {
        if (identical(_probe, probe)) _probe = null;
        throw error;
      },
    );
    _probe = probe;
    return probe;
  }

  Future<bool> _doProbe() async {
    final generation = _generation;
    try {
      final reply = await _agent.info();
      final info = reply.data;
      if (info != null && info.api.contains(1)) {
        if (generation != _generation) return false;
        _agentOn = true;
        _methods = info.methods.toSet();
        _infoReply = reply;
        caps = info;
        return true;
      }
      if (info != null && generation == _generation) agentHint = 'update';
    } on CoreError catch (error) {
      final off =
          (error.kind == CoreErrorKind.notFound && error.agentCode == null) ||
          error.kind == CoreErrorKind.denied;
      if (error.kind == CoreErrorKind.notFound &&
          error.agentCode == null &&
          generation == _generation) {
        agentHint = 'missing';
      }
      if (!off) {
        final transient =
            error.kind == CoreErrorKind.methodMissing ||
            error.kind == CoreErrorKind.timeout ||
            (error.kind == CoreErrorKind.agent &&
                error.agentCode == AgentErrorCode.internal);
        if (transient) return false;
        rethrow;
      }
    }
    final reply = await _fallback.info();
    if (generation != _generation) return true;
    if (reply.errors.values.contains(SectionError.timeout)) {
      return false;
    }
    _infoReply = reply;
    caps = reply.data;
    return true;
  }

  Future<Reply<T>> _route<T>(
    String method,
    Future<Reply<T>> Function() viaAgent,
    Future<Reply<T>> Function(RpcdSource rpcd) viaRpcd,
  ) async {
    final decided = await _ensureProbed();
    final generation = _generation;
    if (decided && _agentOn && _methods.contains(method)) {
      try {
        return await viaAgent();
      } on CoreError catch (error) {
        if (error.kind == CoreErrorKind.notFound && error.agentCode == null) {
          if (generation == _generation) _clear();
          return viaRpcd(_fallback);
        }
        if (error.kind == CoreErrorKind.methodMissing ||
            error.kind == CoreErrorKind.timeout ||
            (error.kind == CoreErrorKind.agent &&
                error.agentCode == AgentErrorCode.internal)) {
          return viaRpcd(_fallback);
        }
        rethrow;
      }
    }
    return viaRpcd(_fallback);
  }

  @override
  Future<Reply<Info>> info() async {
    final decided = await _ensureProbed();
    final cached = _infoReply;
    if (decided && cached != null) return cached;
    return _fallback.info();
  }

  @override
  Future<Reply<Home>> home({String? rev}) => _route(
    'home',
    () => _agent.home(rev: rev),
    (r) => r.home(rev: rev, caps: caps),
  );

  @override
  Future<Reply<DevicesData>> devices({bool offline = false, String? rev}) =>
      _route(
        'devices',
        () => _agent.devices(offline: offline, rev: rev),
        (r) => r.devices(offline: offline, rev: rev),
      );

  @override
  Future<Reply<DeviceDetail>> device(String mac, {String? rev}) => _route(
    'device',
    () => _agent.device(mac, rev: rev),
    (r) => r.device(mac, rev: rev),
  );

  @override
  Future<Reply<WifiData>> wifi({String? rev}) =>
      _route('wifi', () => _agent.wifi(rev: rev), (r) => r.wifi(rev: rev));

  @override
  Future<Reply<WifiKey>> wifiKey(String id) =>
      _route('wifi_key', () => _agent.wifiKey(id), (r) => r.wifiKey(id));

  @override
  Future<Reply<Modem>> modem({String? id, bool full = false, String? rev}) =>
      _route(
        'modem',
        () => _agent.modem(id: id, full: full, rev: rev),
        (r) => r.modem(id: id, full: full, rev: rev, caps: caps),
      );

  @override
  Future<Reply<RouterStatus>> router({String? rev}) => _route(
    'router',
    () => _agent.router(rev: rev),
    (r) => r.router(rev: rev, caps: caps),
  );

  @override
  Future<Reply<NetworkData>> network({String? rev}) => _route(
    'network',
    () => _agent.network(rev: rev),
    (r) => r.network(rev: rev),
  );

  @override
  Future<Reply<TrafficData>> traffic(String period, {String? rev}) => _route(
    'traffic',
    () => _agent.traffic(period, rev: rev),
    (r) => r.traffic(period, rev: rev),
  );

  @override
  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  }) => _route(
    'module',
    () => _agent.module(id, params: params, rev: rev),
    (r) => r.module(id, params: params, rev: rev, caps: caps),
  );

  @override
  Future<Reply<DiagResult>> diag(String tool, String host, {int? count}) =>
      _route(
        'diag',
        () => _agent.diag(tool, host, count: count),
        (r) => r.diag(tool, host, count: count),
      );
}
