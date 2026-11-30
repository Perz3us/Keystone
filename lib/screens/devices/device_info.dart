import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/utils/client_naming_helper.dart';

const _weakWord = 'weak signal';

String? signalWord(int? dbm) {
  if (dbm == null) return null;
  if (dbm >= -60) return 'strong';
  return dbm >= -70 ? 'good' : _weakWord;
}

bool isWeak(Device d) =>
    d.conn == ConnKind.wifi && signalWord(d.signal?.round()) == _weakWord;

int? wifiBars(int? dbm) {
  if (dbm == null) return null;
  if (dbm >= -60) return 4;
  if (dbm >= -66) return 3;
  return dbm >= -70 ? 2 : 1;
}

double _mbps(double? down, double? up) => ((down ?? 0) + (up ?? 0)) * 8 / 1e6;

double deviceMbps(Device d) => _mbps(d.rates?.down, d.rates?.up);

String deviceLine(Device d) {
  if (d.conn == ConnKind.wired) return 'Wired';
  final word = signalWord(d.signal?.round());
  return word == null ? 'Wi-Fi' : 'Wi-Fi · $word';
}

String _fallbackName(Device d) => d.name ?? d.hostname ?? d.mac ?? '';

class DeviceGroups {
  const DeviceGroups(
    this.using,
    this.quiet,
    this.paused, [
    this.weak = const [],
  ]);

  final List<Device> weak;

  final List<Device> using;
  final List<Device> quiet;
  final List<Device> paused;

  factory DeviceGroups.from(
    List<Device> online,
    Set<String> pausedMacs, {
    String Function(Device d)? nameOf,
  }) {
    final held = {for (final m in pausedMacs) canonicalMac(m)};
    bool stopped(Device d) =>
        d.paused == true || held.contains(canonicalMac(d.mac ?? ''));
    final label = nameOf ?? _fallbackName;
    final live = [
      for (final d in online)
        if (!stopped(d)) d,
    ];
    final weak = [
      for (final d in live)
        if (isWeak(d)) d,
    ]..sort((a, b) => label(a).toLowerCase().compareTo(label(b).toLowerCase()));
    live.removeWhere(isWeak);
    final busy = [
      for (final d in live)
        if (deviceMbps(d) >= 0.1) d,
    ]..sort((a, b) => deviceMbps(b).compareTo(deviceMbps(a)));
    final idle = [
      for (final d in live)
        if (deviceMbps(d) < 0.1) d,
    ]..sort((a, b) => label(a).toLowerCase().compareTo(label(b).toLowerCase()));
    return DeviceGroups(busy, idle, [
      for (final d in online)
        if (stopped(d)) d,
    ], weak);
  }
}
