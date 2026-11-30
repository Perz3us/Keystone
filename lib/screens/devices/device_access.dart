// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/utils/client_naming_helper.dart';

enum CutLevel { none, v4Only, v6Only, everything }

typedef EffectiveAccess = ({bool net, bool v4, bool v6});

class DeviceAccess {
  const DeviceAccess({
    required this.mac,
    this.internetOn = true,
    this.v4On = true,
    this.v6On = true,
    this.endsAt,
  });

  factory DeviceAccess.open(String mac) => DeviceAccess(mac: canonicalMac(mac));

  factory DeviceAccess.denied(String mac, {DateTime? endsAt}) => DeviceAccess(
    mac: canonicalMac(mac),
    internetOn: false,
    v4On: false,
    v6On: false,
    endsAt: endsAt,
  );

  final String mac;
  final bool internetOn;
  final bool v4On;
  final bool v6On;
  final DateTime? endsAt;

  bool get lapsed => endsAt?.isBefore(DateTime.now()) ?? false;

  EffectiveAccess get effective {
    if (lapsed) return (net: true, v4: true, v6: true);
    return (net: internetOn, v4: internetOn && v4On, v6: internetOn && v6On);
  }

  CutLevel get level {
    final a = effective;
    if (!a.net || !(a.v4 || a.v6)) return CutLevel.everything;
    if (!a.v4) return CutLevel.v4Only;
    return a.v6 ? CutLevel.none : CutLevel.v6Only;
  }

  bool get blocked => level == CutLevel.everything;

  DeviceAccess forDevice(String other) => DeviceAccess(
    mac: other,
    internetOn: internetOn,
    v4On: v4On,
    v6On: v6On,
    endsAt: endsAt,
  );

  DeviceAccess endingAt(DateTime? when) => DeviceAccess(
    mac: mac,
    internetOn: internetOn,
    v4On: v4On,
    v6On: v6On,
    endsAt: when,
  );

  DeviceAccess setting({bool? internet, bool? v4, bool? v6}) => DeviceAccess(
    mac: mac,
    internetOn: internet ?? internetOn,
    v4On: v4 ?? v4On,
    v6On: v6 ?? v6On,
    endsAt: endsAt,
  );

  Map<String, dynamic> toJson() => {
    'targetMac': canonicalMac(mac),
    'internetAccess': internetOn,
    'ipv4Access': v4On,
    'ipv6Access': v6On,
    if (endsAt != null) 'scheduleExpiry': endsAt!.toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is DeviceAccess &&
      canonicalMac(other.mac) == canonicalMac(mac) &&
      other.internetOn == internetOn &&
      other.v4On == v4On &&
      other.v6On == v6On &&
      other.endsAt == endsAt;

  @override
  int get hashCode =>
      Object.hash(canonicalMac(mac), internetOn, v4On, v6On, endsAt);
}
