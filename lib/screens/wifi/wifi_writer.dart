import 'dart:async';

import 'package:keystone/core/reviewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/screens/wifi/channel_check.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';
import 'package:keystone/utils/self_device_guard.dart';

class ScanFailed implements Exception {
  const ScanFailed();
}

class UciSection {
  const UciSection(this.name, this.values);

  final String name;
  final Map<String, Object?> values;

  String? text(String option) => readString(values[option]);
}

class DhcpSettings {
  const DhcpSettings({
    this.start = '',
    this.limit = '',
    this.leasetime = '',
    this.ra = '',
    this.dhcpv6 = '',
    this.dns = const [],
  });

  final String start;
  final String limit;
  final String leasetime;
  final String ra;
  final String dhcpv6;
  final List<String> dns;

  Map<String, Object?> values() => {
    if (start.isNotEmpty) 'start': start,
    if (limit.isNotEmpty) 'limit': limit,
    if (leasetime.isNotEmpty) 'leasetime': leasetime,
    if (ra.isNotEmpty) 'ra': ra,
    if (dhcpv6.isNotEmpty) 'dhcpv6': dhcpv6,
    if (dns.isNotEmpty) 'dns': dns,
  };

  @override
  bool operator ==(Object other) =>
      other is DhcpSettings &&
      other.start == start &&
      other.limit == limit &&
      other.leasetime == leasetime &&
      other.ra == ra &&
      other.dhcpv6 == dhcpv6 &&
      other.dns.join(' ') == dns.join(' ');

  @override
  int get hashCode => Object.hash(start, limit, leasetime, ra, dhcpv6);
}

String _flag(bool on) => on ? '1' : '0';

class NetworkSettings {
  const NetworkSettings({
    required this.ssid,
    required this.encryption,
    required this.network,
    this.key,
    this.cipher = 'auto',
    this.ieee80211w = 1,
    this.isolate = false,
    this.hidden = false,
    this.ft = false,
    this.ftOverDs = false,
    this.ftLocal = false,
    this.rrm = false,
    this.bss = false,
    this.wmm = true,
    this.lowAck = true,
    this.m2u = false,
    this.wds = false,
    this.mobilityDomain = '',
    this.dtim = '',
    this.gtk = '',
    this.inactivity = '',
    this.maxListen = '',
    this.macfilter,
    this.maclist = const [],
    this.dhcp,
  });

  final String ssid;
  final String encryption;
  final String network;
  final String? key;
  final String cipher;
  final int ieee80211w;
  final bool isolate;
  final bool hidden;
  final bool ft;
  final bool ftOverDs;
  final bool ftLocal;
  final bool rrm;
  final bool bss;
  final bool wmm;
  final bool lowAck;
  final bool m2u;
  final bool wds;
  final String mobilityDomain;
  final String dtim;
  final String gtk;
  final String inactivity;
  final String maxListen;
  final MacFilter? macfilter;
  final List<String> maclist;
  final DhcpSettings? dhcp;

  bool get carriesKey => encryption != 'none' && encryption != 'owe';

  Map<String, Object?> values() => {
    'ssid': ssid,
    'encryption': carriesKey && cipher != 'auto'
        ? '$encryption+$cipher'
        : encryption,
    'ieee80211w': '$ieee80211w',
    'isolate': _flag(isolate),
    'hidden': _flag(hidden),
    'network': network,
    'ieee80211r': _flag(ft),
    'ft_over_ds': _flag(ftOverDs),
    'ft_psk_generate_local': _flag(ftLocal),
    'ieee80211k': _flag(rrm),
    'ieee80211v': _flag(bss),
    'wmm': _flag(wmm),
    'disassoc_low_ack': _flag(lowAck),
    'multicast_to_unicast': _flag(m2u),
    'wds': _flag(wds),
    if (mobilityDomain.isNotEmpty) 'mobility_domain': mobilityDomain,
    if (dtim.isNotEmpty) 'dtim_period': dtim,
    if (gtk.isNotEmpty) 'gtk_rekey': gtk,
    if (inactivity.isNotEmpty) 'inactivity_limit': inactivity,
    if (maxListen.isNotEmpty) 'max_listen_interval': maxListen,
    if (carriesKey && (key ?? '').isNotEmpty) 'key': key,
  };

  List<String> unset() => ['cipher', if (encryption == 'none') 'key'];
}

class GuestSetup {
  const GuestSetup({
    required this.radio,
    required this.settings,
    this.address = '192.168.2.1',
  });

  final String radio;
  final NetworkSettings settings;
  final String address;

  bool get ownNetwork => settings.network == 'guest';
}

class RadioCaps {
  const RadioCaps({this.countries, this.channels, this.htmodes, this.txpowers});

  final List<(String, String)>? countries;
  final List<int>? channels;
  final List<String>? htmodes;
  final List<(int, int)>? txpowers;
}

class WifiApply {
  const WifiApply({
    this.what,
    this.ids = const {},
    this.secondsLeft = 0,
    this.reachable = true,
  });

  final String? what;
  final Set<String> ids;
  final int secondsLeft;
  final bool reachable;

  bool get pending => what != null;
}

abstract interface class ApplySink {
  void begin(String what, Set<String> ids, SafeApply safe);

  void end(ApplyResult? result);
}

class WifiApplyNotifier extends FamilyNotifier<WifiApply, String?>
    implements ApplySink {
  SafeApply? _safe;
  Completer<ApplyResult?>? _done;
  StreamSubscription<ApplyPending>? _ticks;

  @override
  WifiApply build(String? arg) {
    ref.onDispose(() => _ticks?.cancel());
    return const WifiApply();
  }

  @override
  void begin(String what, Set<String> ids, SafeApply safe) {
    _ticks?.cancel();
    _safe = safe;
    _done = Completer<ApplyResult?>();
    _ticks = safe.pending.listen(
      (p) => state = WifiApply(
        what: what,
        ids: ids,
        secondsLeft: p.secondsLeft,
        reachable: p.reachable,
      ),
    );
  }

  @override
  void end(ApplyResult? result) {
    _ticks?.cancel();
    _ticks = null;
    _safe = null;
    final done = _done;
    _done = null;
    if (done != null && !done.isCompleted) done.complete(result);
    state = const WifiApply();
  }

  Future<bool> keep() async {
    final safe = _safe;
    final done = _done;
    if (safe == null || done == null) return false;
    safe.keep();
    return await done.future == ApplyResult.done;
  }

  bool undo() {
    final safe = _safe;
    if (safe == null) return false;
    safe.undo();
    return true;
  }
}

final wifiApplyProvider =
    NotifierProvider.family<WifiApplyNotifier, WifiApply, String?>(
      WifiApplyNotifier.new,
    );

const _reviewerDelay = Duration(milliseconds: 300);

class WifiWriter {
  WifiWriter(
    this.session,
    this.source,
    this.queue,
    this.reviewer, {
    this.sink,
    Ubus? ubus,
    SafeApply Function()? safe,
  }) : _ubus = ubus,
       _safe = safe;

  factory WifiWriter.of(WidgetRef ref) {
    final id = ref.read(activeRouterIdProvider);
    return WifiWriter(
      ref.read(activeSessionProvider),
      ref.read(sourceProvider),
      ref.read(writeQueueProvider),
      ref.read(reviewerProvider),
      sink: ref.read(wifiApplyProvider(id).notifier),
    );
  }

  final Session? session;
  final RouterSource source;
  final WriteQueue queue;
  final bool reviewer;
  final ApplySink? sink;
  final Ubus? _ubus;
  final SafeApply Function()? _safe;

  Ubus get _bus {
    final bus = _ubus;
    if (bus != null) return bus;
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return SessionUbus(s);
  }

  static final Expando<SafeApply> _sessionSafes = Expando<SafeApply>();

  SafeApply _newSafe() {
    final make = _safe;
    if (make != null) return make();
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return _sessionSafes[s] ??= SafeApply.forSession(s);
  }

  Future<String?> key(String id) async {
    try {
      return (await source.wifiKey(id)).data?.key;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>?> _values(String config) async {
    final reply = await Uci(_bus).get(config);
    return readMap(reply['values']);
  }

  Future<UciSection?> sectionConfig(String id) async {
    if (reviewer) return UciSection(id, const {});
    final values = await _values('wireless');
    final ifaces = uciSections(values, type: 'wifi-iface');
    final anon = RegExp(r'^@wifi-iface\[(\d+)\]$').firstMatch(id);
    Map<String, Object?>? hit;
    if (anon != null) {
      final n = int.parse(anon[1]!);
      if (n < ifaces.length) hit = ifaces[n];
    } else {
      for (final s in ifaces) {
        if (s['.name'] == id) hit = s;
      }
    }
    final name = readString(hit?['.name']);
    return hit == null || name == null ? null : UciSection(name, hit);
  }

  Future<UciSection?> radioConfig(String id) async {
    if (reviewer) return null;
    final values = await _values('wireless');
    final section = readMap(values?[id]);
    return section == null ? null : UciSection(id, section);
  }

  Future<List<String>> networks() async {
    if (reviewer) return const ['lan', 'wan', 'guest'];
    try {
      final names = [
        for (final s in uciSections(
          await _values('network'),
          type: 'interface',
        ))
          if (readString(s['.name']) case final n? when n != 'loopback') n,
      ];
      return names.isEmpty ? const ['lan', 'wan', 'guest'] : names;
    } catch (_) {
      return const ['lan', 'wan', 'guest'];
    }
  }

  Future<UciSection?> dhcpFor(String network) async {
    if (reviewer) return null;
    try {
      for (final s in uciSections(await _values('dhcp'), type: 'dhcp')) {
        final name = readString(s['.name']);
        if (name != null && (s['interface'] == network || name == network)) {
          return UciSection(name, s);
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<(String, String)?> lanAddress() async {
    if (reviewer) return null;
    try {
      for (final s in uciSections(
        await _values('network'),
        type: 'interface',
      )) {
        if (s['.name'] != 'lan') continue;
        final raw = s['ipaddr'];
        var ip = raw is List && raw.isNotEmpty ? '${raw.first}' : '$raw';
        var mask = readString(s['netmask']) ?? '255.255.255.0';
        final slash = ip.indexOf('/');
        if (slash > 0) {
          final bits = int.tryParse(ip.substring(slash + 1));
          ip = ip.substring(0, slash);
          if (bits != null && bits >= 0 && bits <= 32) {
            final m = bits == 0 ? 0 : (0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF;
            mask = [24, 16, 8, 0].map((s) => (m >> s) & 255).join('.');
          }
        }
        return (ip, mask);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<Map<String, Object?>?> _probe(String method, String device) async {
    final pinned = session;
    pinned?.pinSession();
    try {
      return await _bus.call('iwinfo', method, {'device': device});
    } catch (_) {
      return null;
    } finally {
      pinned?.unpinSession();
    }
  }

  Future<List<Object?>?> _list(String method, String device) async {
    final results = (await _probe(method, device))?['results'];
    return results is List ? results : null;
  }

  Future<RadioCaps> radioCaps(String radio, {String? ifname}) async {
    if (reviewer) return const RadioCaps();
    final device = ifname ?? radio;
    final results = await Future.wait<Object?>([
      _list('countrylist', device),
      _list('freqlist', device),
      _probe('info', device),
      _list('txpowerlist', device),
    ]);
    final countries = <(String, String)>[
      for (final e in (results[0] as List<Object?>?) ?? const <Object?>[])
        if (readMap(e) case final m?)
          if ((readString(m['code']) ?? readString(m['iso3166'])) != null)
            (
              (readString(m['code']) ?? readString(m['iso3166']))!,
              readString(m['country']) ?? readString(m['name']) ?? '',
            ),
    ];
    final channels = <int>[
      for (final e in (results[1] as List<Object?>?) ?? const <Object?>[])
        if (readMap(e) case final m? when m['restricted'] != true)
          ?readInt(m['channel']),
    ];
    final modes = readStrings(
      (results[2] as Map<String, Object?>?)?['htmodes'],
    );
    final powers = <(int, int)>[
      for (final e in (results[3] as List<Object?>?) ?? const <Object?>[])
        if (readMap(e) case final m?)
          if (readInt(m['dbm']) case final d?) (d, readInt(m['mw']) ?? 0),
    ];
    return RadioCaps(
      countries: countries.isEmpty ? null : countries,
      channels: channels.isEmpty ? null : channels,
      htmodes: modes.isEmpty ? null : modes,
      txpowers: powers.isEmpty ? null : powers,
    );
  }

  Future<List<Map<String, Object?>>> scan(String device) async {
    final pinned = session;
    pinned?.pinSession();
    try {
      final reply = await _bus.call('iwinfo', 'scan', {
        'device': device,
      }, timeout: const Duration(seconds: 25));
      final results = reply['results'];
      return [
        if (results is List)
          for (final e in results) ?readMap(e),
      ];
    } on CoreError catch (e) {
      final status = e.ubusStatus;
      if (e.kind == CoreErrorKind.notFound ||
          e.kind == CoreErrorKind.methodMissing ||
          (e.kind == CoreErrorKind.ubus &&
              (status == 2 || status == 5 || status == 8))) {
        throw const ScanUnsupported();
      }
      throw const ScanFailed();
    } catch (_) {
      throw const ScanFailed();
    } finally {
      pinned?.unpinSession();
    }
  }

  Future<ApplyResult> _commit(
    List<String> configs,
    Future<void> Function(Uci uci) stage, {
    required String what,
    Set<String> ids = const {},
    bool direct = false,
  }) async {
    if (reviewer) {
      await Future<void>.delayed(_reviewerDelay);
      return ApplyResult.done;
    }
    final bus = _bus;
    return queue.run(() async {
      final uci = Uci(bus);
      try {
        await stage(uci);
      } catch (_) {
        for (final c in configs) {
          await uci.revert(c).then((_) {}, onError: (Object _) {});
        }
        rethrow;
      }
      final safe = _newSafe();
      if (!direct) sink?.begin(what, ids, safe);
      ApplyResult? result;
      try {
        result = await safe.run(
          configs,
          mode: direct ? ApplyMode.direct : ApplyMode.rollback,
          confirm: ConfirmStyle.auto,
        );
        return result;
      } finally {
        if (!direct) sink?.end(result);
      }
    });
  }

  Future<String> _real(Uci uci, String id) async {
    if (!id.startsWith('@wifi-iface[')) return id;
    final found = await sectionConfig(id);
    if (found == null) throw CoreError.notFound();
    return found.name;
  }

  Future<void> _drop(
    Uci uci,
    String config,
    String section,
    List<String> options,
  ) async {
    if (options.isEmpty) return;
    try {
      await uci.delete(config, section, options: options);
    } on CoreError catch (e) {
      if (e.kind != CoreErrorKind.notFound && e.kind != CoreErrorKind.ubus) {
        rethrow;
      }
    }
  }

  Future<ApplyResult> setRadioDisabled(
    String radio,
    bool disabled, {
    String? what,
    bool direct = false,
  }) => _commit(
    const ['wireless'],
    (uci) => uci.set('wireless', radio, {'disabled': _flag(disabled)}),
    what: what ?? radio,
    ids: {radio},
    direct: direct,
  );

  Future<ApplyResult> setNetworkDisabled(
    String id,
    bool disabled, {
    required String what,
    bool direct = false,
  }) => _commit(
    const ['wireless'],
    (uci) async => uci.set('wireless', await _real(uci, id), {
      'disabled': _flag(disabled),
    }),
    what: what,
    ids: {id},
    direct: direct,
  );

  Future<ApplyResult> saveRadio(
    String radio, {
    required bool disabled,
    required String channel,
    required String htmode,
    required String country,
    int? txpower,
    required String what,
    bool direct = false,
  }) => _commit(
    const ['wireless'],
    (uci) async {
      await uci.set('wireless', radio, {
        'disabled': _flag(disabled),
        'channel': channel,
        'htmode': htmode,
        'country': country,
        if (txpower != null) 'txpower': '$txpower',
      });
      if (txpower == null) await _drop(uci, 'wireless', radio, ['txpower']);
    },
    what: what,
    ids: {radio},
    direct: direct,
  );

  Future<void> _stageDhcp(Uci uci, String section, DhcpSettings dhcp) async {
    final values = dhcp.values();
    if (values.isNotEmpty) await uci.set('dhcp', section, values);
    if (dhcp.dns.isEmpty) await _drop(uci, 'dhcp', section, ['dns']);
  }

  Future<ApplyResult> saveNetwork(
    String id,
    NetworkSettings settings, {
    required String what,
    bool direct = false,
    String? dhcpSection,
    DhcpSettings? dhcp,
  }) => _commit(
    ['wireless', if (dhcp != null && dhcpSection != null) 'dhcp'],
    (uci) async {
      final name = await _real(uci, id);
      await uci.set('wireless', name, settings.values());
      await _drop(uci, 'wireless', name, settings.unset());
      if (dhcp != null && dhcpSection != null) {
        await _stageDhcp(uci, dhcpSection, dhcp);
      }
    },
    what: what,
    ids: {id},
    direct: direct,
  );

  Map<String, Object?> _fresh(
    String radio,
    NetworkSettings s, {
    bool enabled = false,
  }) => {
    'device': radio,
    'mode': 'ap',
    ...s.values(),
    if (enabled) 'disabled': '0',
    if (s.macfilter != null && s.macfilter != MacFilter.disable)
      'macfilter': s.macfilter!.wire,
    if (s.maclist.isNotEmpty) 'maclist': s.maclist,
  };

  Future<ApplyResult> addNetwork(
    String radio,
    NetworkSettings settings, {
    String? dhcpSection,
  }) {
    final dhcp = settings.dhcp;
    return _commit(
      ['wireless', if (dhcp != null && dhcpSection != null) 'dhcp'],
      (uci) async {
        await uci.add(
          'wireless',
          'wifi-iface',
          values: _fresh(radio, settings),
        );
        if (dhcp != null && dhcpSection != null) {
          await _stageDhcp(uci, dhcpSection, dhcp);
        }
      },
      what: settings.ssid,
      ids: {radio},
    );
  }

  Future<ApplyResult> removeNetwork(
    String id, {
    required String what,
    bool direct = false,
  }) => _commit(
    const ['wireless'],
    (uci) async => uci.delete('wireless', await _real(uci, id)),
    what: what,
    ids: {id},
    direct: direct,
  );

  Future<ApplyResult> saveAccess(
    String id,
    MacFilter filter,
    List<String> macs, {
    required String what,
  }) => _commit(
    const ['wireless'],
    (uci) async {
      final name = await _real(uci, id);
      await uci.set('wireless', name, {
        'macfilter': filter.wire,
        if (macs.isNotEmpty) 'maclist': macs,
      });
      if (macs.isEmpty) await _drop(uci, 'wireless', name, ['maclist']);
    },
    what: what,
    ids: {id},
  );

  bool _named(Map<String, Object?> s, String name) => s['.name'] == name;

  bool _listed(Object? value, String item) =>
      value is List ? value.contains(item) : value == item;

  Future<void> _stageGuestParts(Uci uci, GuestSetup g) async {
    final network = uciSections(await _values('network'));
    if (!network.any((s) => _named(s, 'guest') && s['.type'] == 'interface')) {
      await uci.add(
        'network',
        'interface',
        name: 'guest',
        values: {
          'proto': 'static',
          'ipaddr': g.address,
          'netmask': '255.255.255.0',
        },
      );
    }
    final dhcp = uciSections(await _values('dhcp'));
    if (!dhcp.any((s) => _named(s, 'guest') && s['.type'] == 'dhcp')) {
      await uci.add(
        'dhcp',
        'dhcp',
        name: 'guest',
        values: {
          'interface': 'guest',
          'start': '100',
          'limit': '150',
          'leasetime': '12h',
        },
      );
    }
    final fw = uciSections(await _values('firewall'));
    final zones = [
      for (final s in fw)
        if (s['.type'] == 'zone') s,
    ];
    if (!zones.any((s) => s['name'] == 'guest')) {
      await uci.add(
        'firewall',
        'zone',
        values: {
          'name': 'guest',
          'network': ['guest'],
          'input': 'REJECT',
          'output': 'ACCEPT',
          'forward': 'REJECT',
        },
      );
    }
    final rules = {
      for (final s in fw)
        if (s['.type'] == 'rule') '${s['name']}',
    };
    if (!rules.contains('Allow-Guest-DHCP')) {
      await uci.add(
        'firewall',
        'rule',
        values: {
          'name': 'Allow-Guest-DHCP',
          'src': 'guest',
          'proto': 'udp',
          'dest_port': '67',
          'target': 'ACCEPT',
        },
      );
    }
    if (!rules.contains('Allow-Guest-DNS')) {
      await uci.add(
        'firewall',
        'rule',
        values: {
          'name': 'Allow-Guest-DNS',
          'src': 'guest',
          'proto': 'tcp udp',
          'dest_port': '53',
          'target': 'ACCEPT',
        },
      );
    }
    final forwarded = fw.any(
      (s) => s['.type'] == 'forwarding' && s['src'] == 'guest',
    );
    if (!forwarded) {
      var wan = 'wan';
      for (final z in zones) {
        if (_listed(z['network'], 'wan') && z['name'] != null) {
          wan = '${z['name']}';
        }
      }
      await uci.add(
        'firewall',
        'forwarding',
        values: {'src': 'guest', 'dest': wan},
      );
    }
  }

  Future<ApplyResult> setupGuest(GuestSetup g) => _commit(
    g.ownNetwork
        ? const ['network', 'dhcp', 'firewall', 'wireless']
        : const ['wireless'],
    (uci) async {
      if (g.ownNetwork) await _stageGuestParts(uci, g);
      await uci.add(
        'wireless',
        'wifi-iface',
        values: _fresh(g.radio, g.settings, enabled: true),
      );
    },
    what: g.settings.ssid,
    ids: {g.radio},
  );
}

String? applyText(ApplyResult result, {String? done, bool direct = false}) {
  switch (result) {
    case ApplyResult.done:
      return direct ? 'Saved. This phone may need to rejoin the Wi-Fi.' : done;
    case ApplyResult.unprotected:
      return "Saved. This router can't undo changes by itself, so there was "
          'no safety net.';
    case ApplyResult.rolledBack:
      return 'The router lost touch with this phone after the change, so it '
          'put the old settings back.';
    case ApplyResult.undone:
      return 'Put back the old settings.';
  }
}

Future<(DevicesData?, Device?)> locatePhone(WidgetRef ref, String? id) async {
  final sub = ref.listenManual(devicesProvider(id), (_, _) {});
  try {
    try {
      await ref.read(devicesProvider(id).notifier).refresh();
    } catch (_) {}
    final data = sub.read().valueOrNull?.data;
    final local = await phoneAddresses();
    return (data, thisPhone(data, local));
  } finally {
    sub.close();
  }
}

Future<WifiData?> currentWifi(WidgetRef ref, String? id) async {
  final sub = ref.listenManual(wifiProvider(id), (_, _) {});
  try {
    var data = sub.read().valueOrNull?.data;
    if (data == null) {
      try {
        await ref.read(wifiProvider(id).notifier).refresh();
      } catch (_) {}
      data = sub.read().valueOrNull?.data;
    }
    return data;
  } finally {
    sub.close();
  }
}

bool canEditWifi(Access? access) => access?.canWriteUci ?? true;

String wifiUser(WidgetRef ref) =>
    ref.read(shownRouterProvider)?.username ?? 'root';

class WifiLoad {
  const WifiLoad(this.loading, this.failed);

  final bool loading;
  final bool failed;
}

WifiLoad wifiLoadOf(AsyncValue<Reply<WifiData>> async, SessionState? session) {
  final error = async.error;
  final waiting =
      !async.hasValue &&
      error is CoreError &&
      error.kind == CoreErrorKind.sessionLost &&
      (session == null ||
          session is SessionSignedOut ||
          session is SessionSigningIn);
  return WifiLoad(
    !async.hasValue && (!async.hasError || waiting),
    async.hasError && !async.hasValue && !waiting,
  );
}
