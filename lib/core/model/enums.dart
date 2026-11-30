enum SectionError {
  missing('missing'),
  timeout('timeout'),
  badData('bad_data'),
  denied('denied'),
  unknown('');

  const SectionError(this.wire);

  final String wire;

  static SectionError from(Object? v) {
    if (v is String) {
      for (final value in SectionError.values) {
        if (value.wire == v) return value;
      }
    }
    return SectionError.unknown;
  }
}

enum AgentErrorCode {
  badParam('bad_param'),
  notFound('not_found'),
  unsupported('unsupported'),
  busy('busy'),
  internal('internal'),
  unknown('');

  const AgentErrorCode(this.wire);

  final String wire;

  static AgentErrorCode from(Object? v) {
    if (v is String) {
      for (final value in AgentErrorCode.values) {
        if (value.wire == v) return value;
      }
    }
    return AgentErrorCode.unknown;
  }
}

enum ModemSource {
  fiveGModem('5gmodem'),
  qmodem('qmodem'),
  qmodemScript('qmodem_script'),
  modemManager('modemmanager'),
  none('none'),
  unknown('');

  const ModemSource(this.wire);

  final String wire;

  static ModemSource from(Object? v) {
    if (v is String) {
      for (final value in ModemSource.values) {
        if (value.wire == v) return value;
      }
    }
    return ModemSource.unknown;
  }
}

enum PkgEngine {
  opkg('opkg'),
  apk('apk'),
  none('none'),
  unknown('');

  const PkgEngine(this.wire);

  final String wire;

  static PkgEngine from(Object? v) {
    if (v is String) {
      for (final value in PkgEngine.values) {
        if (value.wire == v) return value;
      }
    }
    return PkgEngine.unknown;
  }
}

enum FirewallKind {
  fw3('fw3'),
  fw4('fw4'),
  unknown('');

  const FirewallKind(this.wire);

  final String wire;

  static FirewallKind from(Object? v) {
    if (v is String) {
      for (final value in FirewallKind.values) {
        if (value.wire == v) return value;
      }
    }
    return FirewallKind.unknown;
  }
}

enum PlanKind {
  unlimited('unlimited'),
  capped('capped'),
  fairUse('fairuse'),
  unknown('');

  const PlanKind(this.wire);

  final String wire;

  static PlanKind from(Object? v) {
    if (v is String) {
      for (final value in PlanKind.values) {
        if (value.wire == v) return value;
      }
    }
    return PlanKind.unknown;
  }
}

enum ConnKind {
  wifi('wifi'),
  wired('wired'),
  unknown('');

  const ConnKind(this.wire);

  final String wire;

  static ConnKind from(Object? v) {
    if (v is String) {
      for (final value in ConnKind.values) {
        if (value.wire == v) return value;
      }
    }
    return ConnKind.unknown;
  }
}

enum Band {
  g2('2g'),
  g5('5g'),
  g6('6g'),
  g60('60g'),
  unknown('');

  const Band(this.wire);

  final String wire;

  static Band from(Object? v) {
    if (v is String) {
      for (final value in Band.values) {
        if (value.wire == v) return value;
      }
    }
    return Band.unknown;
  }
}

enum MacFilter {
  disable('disable'),
  allow('allow'),
  deny('deny'),
  unknown('');

  const MacFilter(this.wire);

  final String wire;

  static MacFilter from(Object? v) {
    if (v is String) {
      for (final value in MacFilter.values) {
        if (value.wire == v) return value;
      }
    }
    return MacFilter.unknown;
  }
}

enum ModemMode {
  fiveGSa('5g_sa'),
  fiveGNsa('5g_nsa'),
  fourG('4g'),
  threeG('3g'),
  twoG('2g'),
  none('none'),
  unknown('');

  const ModemMode(this.wire);

  final String wire;

  static ModemMode from(Object? v) {
    if (v is String) {
      for (final value in ModemMode.values) {
        if (value.wire == v) return value;
      }
    }
    return ModemMode.unknown;
  }
}

enum CellRole {
  pcell('pcell'),
  scell('scell'),
  nr('nr'),
  unknown('');

  const CellRole(this.wire);

  final String wire;

  static CellRole from(Object? v) {
    if (v is String) {
      for (final value in CellRole.values) {
        if (value.wire == v) return value;
      }
    }
    return CellRole.unknown;
  }
}

enum Rat {
  lte('lte'),
  nr('nr'),
  wcdma('wcdma'),
  gsm('gsm'),
  unknown('');

  const Rat(this.wire);

  final String wire;

  static Rat from(Object? v) {
    if (v is String) {
      for (final value in Rat.values) {
        if (value.wire == v) return value;
      }
    }
    return Rat.unknown;
  }
}

enum TempSource {
  thermal('thermal'),
  hwmon('hwmon'),
  modem('modem'),
  unknown('');

  const TempSource(this.wire);

  final String wire;

  static TempSource from(Object? v) {
    if (v is String) {
      for (final value in TempSource.values) {
        if (value.wire == v) return value;
      }
    }
    return TempSource.unknown;
  }
}

enum IfaceKind {
  lan('lan'),
  wan('wan'),
  mobile('mobile'),
  vpn('vpn'),
  other('other'),
  unknown('');

  const IfaceKind(this.wire);

  final String wire;

  static IfaceKind from(Object? v) {
    if (v is String) {
      for (final value in IfaceKind.values) {
        if (value.wire == v) return value;
      }
    }
    return IfaceKind.unknown;
  }
}

enum Duplex {
  full('full'),
  half('half'),
  unknown('');

  const Duplex(this.wire);

  final String wire;

  static Duplex from(Object? v) {
    if (v is String) {
      for (final value in Duplex.values) {
        if (value.wire == v) return value;
      }
    }
    return Duplex.unknown;
  }
}

enum TrafficSource {
  bandix('bandix'),
  keystoneDevices('keystone.devices'),
  nlbwmon('nlbwmon'),
  unknown('');

  const TrafficSource(this.wire);

  final String wire;

  static TrafficSource from(Object? v) {
    if (v is String) {
      for (final value in TrafficSource.values) {
        if (value.wire == v) return value;
      }
    }
    return TrafficSource.unknown;
  }
}

enum ModuleId {
  wireless('wireless'),
  firewall('firewall'),
  services('services'),
  vpn('vpn'),
  packages('packages'),
  backup('backup'),
  reboot('reboot'),
  parental('parental'),
  diagnostics('diagnostics'),
  sqm('sqm'),
  adguard('adguard'),
  logs('logs'),
  storage('storage'),
  system('system'),
  passwall('passwall'),
  phone('phone'),
  tools('tools'),
  bandix('bandix'),
  unknown('');

  const ModuleId(this.wire);

  final String wire;

  static ModuleId from(Object? v) {
    if (v is String) {
      for (final value in ModuleId.values) {
        if (value.wire == v) return value;
      }
    }
    return ModuleId.unknown;
  }
}

List<T> readEnumList<T>(Object? v, T Function(Object? value) parse) {
  if (v is! List) return <T>[];
  final out = <T>[];
  for (final entry in v) {
    if (entry is String) out.add(parse(entry));
  }
  return out;
}
