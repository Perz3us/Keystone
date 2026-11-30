// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/utils/client_naming_helper.dart';

class RateCap {
  const RateCap({
    required this.mac,
    required this.ipAddress,
    this.v6Addresses = const [],
    required this.downAmount,
    this.downUnit = 'Mbps',
    required this.upAmount,
    this.upUnit = 'Mbps',
    this.enabled = true,
    this.hostname,
    required this.updatedAt,
  });

  factory RateCap.fromJson(Map<String, dynamic> json) {
    final v6 = json['ipv6Addresses'];
    final down = json['downloadValue'];
    final up = json['uploadValue'];
    final unitDown = json['downloadUnit'];
    final unitUp = json['uploadUnit'];
    final host = json['hostname'];
    return RateCap(
      mac: canonicalMac('${json['targetMac'] ?? ''}'),
      ipAddress: json['ipAddress'] is String ? json['ipAddress'] : '',
      v6Addresses: v6 is List ? [for (final a in v6) '$a'] : const [],
      downAmount: down is num ? down.toDouble() : 0,
      downUnit: unitDown is String ? unitDown : 'Mbps',
      upAmount: up is num ? up.toDouble() : 0,
      upUnit: unitUp is String ? unitUp : 'Mbps',
      enabled: json['enabled'] == true,
      hostname: host is String ? host : null,
      updatedAt:
          DateTime.tryParse('${json['updatedAt'] ?? ''}') ?? DateTime.now(),
    );
  }

  final String mac;
  final String ipAddress;
  final List<String> v6Addresses;
  final double downAmount;
  final String downUnit;
  final double upAmount;
  final String upUnit;
  final bool enabled;
  final String? hostname;
  final DateTime updatedAt;

  static double _toBps(double amount, String unit) =>
      amount <= 0 ? 0 : amount * (unit.toLowerCase() == 'kbps' ? 1e3 : 1e6);

  double get downBps => _toBps(downAmount, downUnit);

  double get upBps => _toBps(upAmount, upUnit);

  bool get throttles => enabled && (downBps > 0 || upBps > 0);

  Map<String, dynamic> toJson() => {
    'targetMac': mac,
    'ipAddress': ipAddress,
    'ipv6Addresses': v6Addresses,
    'downloadValue': downAmount,
    'downloadUnit': downUnit,
    'uploadValue': upAmount,
    'uploadUnit': upUnit,
    'enabled': enabled,
    'hostname': hostname,
    'updatedAt': updatedAt.toIso8601String(),
  };
}
