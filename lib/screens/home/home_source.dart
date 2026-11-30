import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/modules/noobwrt/modem/signal_overview.dart';
import 'package:keystone/screens/devices/device_info.dart';
import 'package:keystone/screens/home/home_flow.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:keystone/utils/client_naming_helper.dart';

const historyLength = 50;

String? modemModeText(ModemMode? mode) => switch (mode) {
  ModemMode.fiveGSa => '5G SA',
  ModemMode.fiveGNsa => '5G NSA',
  ModemMode.fourG => 'LTE',
  ModemMode.threeG => '3G',
  ModemMode.twoG => '2G',
  _ => null,
};

HomeStatus homeStatusOf(
  Reply<Home>? reply, {
  required bool failed,
  String? address,
  DateTime? now,
  Internet? known,
  int? listed,
}) {
  final home = reply?.data;
  if (reply == null || home == null) {
    return HomeStatus.from(
      online: null,
      failed: failed,
      devices: listed ?? 0,
      address: address,
    );
  }
  final modem = home.modem;
  final internet = home.internet ?? known;
  final connected = modem?.connected == true;
  final devices = home.devices?.online ?? listed ?? 0;
  if (internet == null && !connected) {
    return HomeStatus.from(
      online: null,
      failed: false,
      devices: devices,
      address: address,
    );
  }
  final status = HomeStatus.from(
    online: internet?.up == true || connected,
    uptime: internet?.uptime,
    signalPercent: modem?.signalPct?.round(),
    operatorName: modem?.operatorName,
    mode: modemModeText(modem?.mode),
    devices: devices,
  );
  if (reply.origin != Origin.cache && !failed) return status;
  final age = (now ?? DateTime.now()).difference(reply.at).inSeconds;
  return status.withNote('Updated ${onlineFor(age)} ago.');
}

({double down, double up})? wanRate(Reply<Home>? prev, Reply<Home> next) {
  final before = prev?.data?.wanBytes;
  final after = next.data?.wanBytes;
  if (prev == null || next.same || next.origin == Origin.cache) return null;
  if (prev.same || before == null || after == null) return null;
  final wall = next.origin == Origin.rpcd;
  final from = wall ? 0.0 : prev.up;
  final to = wall ? next.at.difference(prev.at).inMilliseconds / 1000 : next.up;
  final down = rate(before.rx, after.rx, from, to);
  final up = rate(before.tx, after.tx, from, to);
  if (down == null || up == null) return null;
  return (down: down * 8 / 1e6, up: up * 8 / 1e6);
}

List<double> pushHistory(List<double> history, double value) {
  final out = [...history, value];
  return out.length > historyLength
      ? out.sublist(out.length - historyLength)
      : out;
}

WanUsage? wanUsageOf(Home home) {
  final rx = home.wanBytes?.rx;
  final tx = home.wanBytes?.tx;
  final seconds = home.internet?.uptime;
  if (rx == null || tx == null || seconds == null) return null;
  if (home.internet?.up != true) return null;
  return WanUsage(down: rx, up: tx, seconds: seconds);
}

double _deviceMbps(Device d) =>
    ((d.rates?.down ?? 0) + (d.rates?.up ?? 0)) * 8 / 1e6;

List<FlowDevice> flowDevicesOf(
  List<Device> devices,
  HomePrefs prefs, {
  void Function(String mac)? open,
}) {
  final online = [
    for (final d in devices)
      if (d.online == true && d.mac != null) d,
  ];
  final busiest = [...online]
    ..sort((a, b) {
      final byRate = _deviceMbps(b).compareTo(_deviceMbps(a));
      if (byRate != 0) return byRate;
      final nameA = nameOf(a);
      final nameB = nameOf(b);
      return nameA.toLowerCase().compareTo(nameB.toLowerCase());
    });
  final picked = <Device>[];
  if (prefs.pick == HomePick.pinned) {
    for (final mac in prefs.pinned) {
      for (final d in online) {
        if (d.mac!.toLowerCase() == mac.toLowerCase() && !picked.contains(d)) {
          picked.add(d);
        }
      }
    }
  }
  for (final d in busiest) {
    if (!picked.contains(d)) picked.add(d);
  }
  final perSecond = prefs.unit == SpeedUnit.mbs;
  return [
    for (final d in picked.take(prefs.deviceCount)) _flowOf(d, perSecond, open),
  ];
}

FlowDevice _flowOf(Device d, bool megabytes, void Function(String mac)? open) {
  final name = nameOf(d);
  final mbps = _deviceMbps(d);
  final String line;
  if (mbps >= 0.05) {
    final shown = (megabytes ? mbps / 8 : mbps).toStringAsFixed(1);
    line = '$shown ${megabytes ? 'MB/s' : 'Mbps'}';
  } else if (d.conn == ConnKind.wired) {
    line = 'Wired';
  } else {
    final word = signalWord(d.signal?.round());
    line = word == null ? 'Wi-Fi' : 'Wi-Fi · $word';
  }
  return FlowDevice(
    name: name,
    icon: clientIcon(d),
    line: line,
    mbps: mbps,
    onTap: open == null ? null : () => open(d.mac!),
  );
}

String? _plain(double? v) {
  if (v == null) return null;
  return v == v.roundToDouble() ? v.round().toString() : v.toString();
}

SignalOverview? signalOf(ModemSummary? m) {
  if (m == null || (m.signalPct == null && m.rsrp == null)) return null;
  return SignalOverview(
    operatorName: m.operatorName,
    mode: modemModeText(m.mode),
    percent: m.signalPct?.round(),
    rsrp: _plain(m.rsrp),
    sinr: _plain(m.sinr),
    rsrq: _plain(m.rsrq),
    carriers: [for (final b in m.bands) SignalCarrier.fromBand(b)],
  );
}
