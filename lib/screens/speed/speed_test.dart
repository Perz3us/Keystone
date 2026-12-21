// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

enum SpeedPhase { starting, ping, download, upload, done, failed }

String? _str(Object? value) => value is String ? value : null;

double? _num(Object? value) => value is num ? value.toDouble() : null;

Map<String, Object?>? _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : null;

double? _mbps(Object? bandwidth) {
  final bytes = _num(bandwidth);
  return bytes == null ? null : bytes * 8 / 1e6;
}

class SpeedTestProgress {
  const SpeedTestProgress({
    this.phase = SpeedPhase.starting,
    this.liveMbps,
    this.progress,
    this.pingMs,
    this.jitterMs,
    this.downMbps,
    this.upMbps,
    this.packetLoss,
    this.isp,
    this.server,
    this.externalIp,
    this.resultUrl,
    this.downLoadedPingMs,
    this.upLoadedPingMs,
    this.downSamples = const <double>[],
    this.upSamples = const <double>[],
    this.error,
  });

  static const int maxSamples = 60;

  final SpeedPhase phase;
  final double? liveMbps;
  final double? progress;
  final double? pingMs;
  final double? jitterMs;
  final double? downMbps;
  final double? upMbps;
  final double? packetLoss;
  final String? isp;
  final String? server;
  final String? externalIp;
  final String? resultUrl;
  final double? downLoadedPingMs;
  final double? upLoadedPingMs;
  final List<double> downSamples;
  final List<double> upSamples;
  final String? error;

  bool get running =>
      phase == SpeedPhase.starting ||
      phase == SpeedPhase.ping ||
      phase == SpeedPhase.download ||
      phase == SpeedPhase.upload;

  SpeedTestProgress failedWith(String message) => SpeedTestProgress(
    phase: SpeedPhase.failed,
    liveMbps: liveMbps,
    progress: progress,
    pingMs: pingMs,
    jitterMs: jitterMs,
    downMbps: downMbps,
    upMbps: upMbps,
    isp: isp,
    server: server,
    externalIp: externalIp,
    downSamples: downSamples,
    upSamples: upSamples,
    error: message,
  );

  static List<double> _thin(List<double> values) {
    if (values.length <= maxSamples) return values;
    final last = values.length - 1;
    return <double>[
      for (var i = 0; i < maxSamples; i++)
        values[(i * last / (maxSamples - 1)).round()],
    ];
  }

  static SpeedTestProgress parse(String output, {String? errors}) {
    final lines = output.split('\n');
    var phase = SpeedPhase.starting;
    double? live, progress, ping, jitter, down, up, loss, downLoaded, upLoaded;
    String? isp, server, ip, url, failure;
    final downSamples = <double>[];
    final upSamples = <double>[];
    var finished = false;

    for (final line in lines) {
      final Map<String, Object?>? row;
      try {
        row = _map(jsonDecode(line));
      } catch (_) {
        continue;
      }
      if (row == null) continue;
      switch (row['type']) {
        case 'testStart':
          isp = _str(row['isp']) ?? isp;
          server = _serverName(_map(row['server'])) ?? server;
          ip = _str(_map(row['interface'])?['externalIp']) ?? ip;
        case 'ping':
          final reading = _map(row['ping']);
          phase = SpeedPhase.ping;
          ping = _num(reading?['latency']) ?? ping;
          jitter = _num(reading?['jitter']) ?? jitter;
          progress = _num(reading?['progress']);
        case 'download':
          final reading = _map(row['download']);
          phase = SpeedPhase.download;
          live = _mbps(reading?['bandwidth']);
          down = live ?? down;
          if (live != null) downSamples.add(live);
          downLoaded = _num(_map(reading?['latency'])?['iqm']) ?? downLoaded;
          progress = _num(reading?['progress']);
        case 'upload':
          final reading = _map(row['upload']);
          phase = SpeedPhase.upload;
          live = _mbps(reading?['bandwidth']);
          up = live ?? up;
          if (live != null) upSamples.add(live);
          upLoaded = _num(_map(reading?['latency'])?['iqm']) ?? upLoaded;
          progress = _num(reading?['progress']);
        case 'result':
          final pingRow = _map(row['ping']);
          final downRow = _map(row['download']);
          final upRow = _map(row['upload']);
          phase = SpeedPhase.done;
          ping = _num(pingRow?['latency']) ?? ping;
          jitter = _num(pingRow?['jitter']) ?? jitter;
          down = _mbps(downRow?['bandwidth']) ?? down;
          up = _mbps(upRow?['bandwidth']) ?? up;
          loss = _num(row['packetLoss']);
          isp = _str(row['isp']) ?? isp;
          server = _serverName(_map(row['server'])) ?? server;
          url = _str(_map(row['result'])?['url']);
          ip = _str(_map(row['interface'])?['externalIp']) ?? ip;
          downLoaded = _num(_map(downRow?['latency'])?['iqm']) ?? downLoaded;
          upLoaded = _num(_map(upRow?['latency'])?['iqm']) ?? upLoaded;
          progress = 1;
          live = null;
        case 'log':
          if (row['level'] == 'error') {
            failure = row['message']?.toString() ?? 'The test failed.';
            finished = true;
          }
      }
      if (finished) break;
    }

    if (failure == null && phase != SpeedPhase.done && errors != null) {
      failure = _errorFrom(errors, phase);
    }
    if (failure != null) phase = SpeedPhase.failed;

    return SpeedTestProgress(
      phase: phase,
      liveMbps: live,
      progress: progress,
      pingMs: ping,
      jitterMs: jitter,
      downMbps: down,
      upMbps: up,
      packetLoss: loss,
      isp: isp,
      server: server,
      externalIp: ip,
      resultUrl: url,
      downLoadedPingMs: downLoaded,
      upLoadedPingMs: upLoaded,
      downSamples: _thin(downSamples),
      upSamples: _thin(upSamples),
      error: failure,
    );
  }

  static String? _serverName(Map<String, Object?>? server) {
    final name = server?['name'];
    if (name is! String) return null;
    final place = server?['location'];
    return place is String && place.isNotEmpty ? '$name · $place' : name;
  }

  static String? _errorFrom(String errors, SpeedPhase phase) {
    for (final raw in errors.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      Map<String, Object?>? row;
      try {
        row = _map(jsonDecode(line));
      } catch (_) {
        if (line.startsWith('Speed test exited with status ')) return line;
        if (phase == SpeedPhase.starting && !line.startsWith('[warning]')) {
          return line;
        }
        continue;
      }
      if (row != null && row['type'] == 'log' && row['level'] == 'error') {
        return row['message']?.toString() ?? 'The test failed.';
      }
    }
    return null;
  }
}

class SpeedResult {
  const SpeedResult({
    required this.at,
    required this.downMbps,
    required this.upMbps,
    this.pingMs,
    this.server,
    this.routerId,
  });

  factory SpeedResult.fromJson(Map<String, Object?> json) {
    final stamp = json['at'];
    final when = stamp is int
        ? DateTime.fromMillisecondsSinceEpoch(stamp)
        : DateTime.parse(stamp as String);
    return SpeedResult(
      at: when,
      downMbps: _num(json['down']) ?? 0,
      upMbps: _num(json['up']) ?? 0,
      pingMs: _num(json['ping']),
      server: _str(json['server']),
      routerId: _str(json['router']),
    );
  }

  final DateTime at;
  final double downMbps;
  final double upMbps;
  final double? pingMs;
  final String? server;
  final String? routerId;

  Map<String, Object?> toJson() => <String, Object?>{
    'at': at.toIso8601String(),
    'down': downMbps,
    'up': upMbps,
    'ping': pingMs,
    'server': server,
    'router': routerId,
  };
}
