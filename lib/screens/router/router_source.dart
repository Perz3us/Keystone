import 'package:intl/intl.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/router/router_view.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:keystone/utils/release_utils.dart';

const _mainSensors = ['cpu', 'soc', 'core', 'package'];

String _sensorName(TempReading t) {
  final parts = [t.name, t.source.wire].where((s) => s != null && s.isNotEmpty);
  return parts.join(' ');
}

List<(String, double)> sensorsOf(RouterStatus s) => [
  for (final t in s.temps)
    if (t.celsius != null) (_sensorName(t), t.celsius!),
];

double? mainTemp(RouterStatus s) {
  final all = sensorsOf(s);
  if (all.isEmpty) return null;
  for (final (name, celsius) in all) {
    final lower = name.toLowerCase();
    if (_mainSensors.any(lower.contains)) return celsius;
  }
  return all.map((e) => e.$2).reduce((a, b) => a > b ? a : b);
}

String? upLineOf(RouterStatus s) {
  final up = s.uptime ?? 0;
  final temp = mainTemp(s);
  final parts = [
    if (up > 0) 'Up ${onlineFor(up)}',
    if (temp != null) '${temp.round()}°C',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String? firmwareOf(RouterStatus s, String? model) {
  final info = identifyFirmware(s.release?.raw, model: model);
  if (info.version.isEmpty || info.version == 'N/A') return null;
  return '${info.familyName} ${info.version}';
}

int? memUsed(RouterStatus s) {
  final m = s.mem;
  final total = m?.total;
  if (m == null || total == null || total <= 0) return null;
  final free = m.available;
  final used = m.used ?? (free == null ? null : total - free);
  if (used == null) return null;
  return used < 0 ? 0 : used;
}

double? memPercent(RouterStatus s) {
  final used = memUsed(s);
  final total = s.mem?.total;
  if (used == null || total == null) return null;
  return used / total * 100;
}

List<RouterGauge> healthOf(RouterStatus s) {
  final cpu = s.cpuPct ?? 0;
  final load = s.load;
  final used = memUsed(s);
  final total = s.mem?.total ?? 0;
  return [
    if (cpu > 0)
      RouterGauge(
        'Processor',
        '${cpu.round()}% busy',
        cpu / 100,
        detail: load.isNotEmpty && load.first > 0
            ? 'Load ${load.take(3).map((v) => v.toStringAsFixed(2)).join(' · ')}'
            : null,
      ),
    if (used != null)
      RouterGauge(
        'Memory',
        '${sizeWords(used)} of ${sizeWords(total)}',
        used / total,
      ),
  ];
}

List<(String, String)> tempRowsOf(RouterStatus s) {
  final all = sensorsOf(s);
  return all.length < 2 ? const [] : temperatureGroups(all);
}

RouterGauge? _disk(String label, DiskUsage? d, {String? detail}) {
  final total = d?.total ?? 0;
  if (total <= 0) return null;
  final used = d?.used ?? 0;
  return RouterGauge(
    label,
    '${sizeWords(used)} of ${sizeWords(total)}',
    used / total,
    detail: detail,
  );
}

List<RouterGauge> storageOf(RouterStatus s, {bool drives = true}) {
  final st = s.storage;
  if (st == null) return const [];
  return [
    ?_disk('On the router', st.overlay),
    if (drives)
      for (final d in st.external) ?_disk('Drive', d, detail: d.mount),
  ];
}

int? wifiOn(WifiData? wifi) {
  if (wifi == null) return null;
  return wifi.networks.where((n) => n.up ?? n.disabled != true).length;
}

enum LogLevel {
  emergency,
  alert,
  critical,
  error,
  warning,
  notice,
  info,
  debug,
  unknown,
}

const _levelNames = <String, LogLevel>{
  'emerg': LogLevel.emergency,
  'emergency': LogLevel.emergency,
  'alert': LogLevel.alert,
  'crit': LogLevel.critical,
  'critical': LogLevel.critical,
  'err': LogLevel.error,
  'error': LogLevel.error,
  'warn': LogLevel.warning,
  'warning': LogLevel.warning,
  'notice': LogLevel.notice,
  'info': LogLevel.info,
  'debug': LogLevel.debug,
};

final _kernelPrefix = RegExp(r'^<([0-7])>');

LogLevel logLevelOf(LogLine line, {bool kernel = false}) {
  final named = _levelNames[(line.level ?? '').toLowerCase()];
  if (named != null) return named;
  final prefix = kernel ? _kernelPrefix.firstMatch(line.text ?? '') : null;
  if (prefix == null) return LogLevel.unknown;
  return LogLevel.values[int.parse(prefix.group(1)!)];
}

bool isProblem(LogLevel level) => level.index <= LogLevel.warning.index;

String logBody(LogLine line, {bool kernel = false}) {
  final text = line.text ?? '';
  return kernel ? text.replaceFirst(_kernelPrefix, '') : text;
}

String? logTime(LogLine line, {bool kernel = false}) {
  final ts = line.ts;
  if (ts == null) return null;
  if (kernel) {
    final stamp = line.raw['stamp'];
    if (stamp is String && stamp.isNotEmpty) return stamp;
    final exact =
        readDouble(line.raw['uptime']) ??
        readDouble(line.raw['ts']) ??
        ts.toDouble();
    return exact == exact.truncate() ? '${exact.toInt()} s' : '$exact s';
  }
  final when = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
  return DateFormat('MMM d HH:mm:ss', 'en_US').format(when);
}

String logCaption(LogLine line, {bool kernel = false}) {
  final source = line.source;
  final time = logTime(line, kernel: kernel);
  return [if (source != null && source.isNotEmpty) source, ?time].join(' · ');
}

String logCopyText(LogLine line, {bool kernel = false}) {
  final raw = line.raw['line'];
  if (raw is String && raw.isNotEmpty) return raw;
  final source = line.source;
  final who = source == null || source.isEmpty ? '' : '$source: ';
  final time = logTime(line, kernel: kernel);
  return [?time, '$who${logBody(line, kernel: kernel)}'].join(' ');
}
