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

enum Origin { agent, rpcd, demo, cache }

class Reply<T> {
  const Reply({
    required this.data,
    required this.same,
    required this.rev,
    required this.up,
    required this.errors,
    required this.origin,
    required this.at,
  });

  final T? data;
  final bool same;
  final String? rev;
  final double? up;
  final Map<String, SectionError> errors;
  final Origin origin;
  final DateTime at;
}

abstract interface class RouterSource {
  Future<Reply<Info>> info();

  Future<Reply<Home>> home({String? rev});

  Future<Reply<DevicesData>> devices({bool offline = false, String? rev});

  Future<Reply<DeviceDetail>> device(String mac, {String? rev});

  Future<Reply<WifiData>> wifi({String? rev});

  Future<Reply<WifiKey>> wifiKey(String id);

  Future<Reply<Modem>> modem({String? id, bool full = false, String? rev});

  Future<Reply<RouterStatus>> router({String? rev});

  Future<Reply<NetworkData>> network({String? rev});

  Future<Reply<TrafficData>> traffic(String period, {String? rev});

  Future<Reply<ModuleData>> module(
    String id, {
    Map<String, Object?> params = const {},
    String? rev,
  });

  Future<Reply<DiagResult>> diag(String tool, String host, {int? count});
}
