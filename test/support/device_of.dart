// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/devices.dart';

Device deviceOf({
  required String macAddress,
  String? ipAddress,
  String? hostname,
  String? staticLeaseName,
  bool isStaticLease = false,
  String conn = '',
  bool isConnected = false,
  double? rxSpeed,
  double? txSpeed,
  int? rxBytes,
  int? txBytes,
  String? ssid,
  int? signalDbm,
  String? ap,
}) => Device.fromJson(<String, Object?>{
  'mac': macAddress.toLowerCase(),
  'ipv4': ?ipAddress,
  'hostname': ?hostname,
  'online': isConnected,
  'conn': conn,
  'ssid': ?ssid,
  'signal': ?signalDbm,
  if (rxBytes != null || txBytes != null)
    'bytes': {'rx': rxBytes ?? 0, 'tx': txBytes ?? 0},
  if (rxSpeed != null || txSpeed != null)
    'rates': {'down': rxSpeed ?? 0, 'up': txSpeed ?? 0},
  'lease': {'static': isStaticLease, 'static_name': ?staticLeaseName},
  'ap': ?ap,
});
