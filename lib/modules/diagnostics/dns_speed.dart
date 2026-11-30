// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_provider.dart';

const dnsProviders = [
  ('AdGuard DNS', '94.140.14.14'),
  ('CleanBrowsing', '185.228.168.9'),
  ('Cloudflare', '1.1.1.1'),
  ('Control D', '76.76.2.0'),
  ('Google Public DNS', '8.8.8.8'),
  ('NextDNS', '45.90.28.0'),
  ('OpenDNS', '208.67.222.222'),
  ('Quad9', '9.9.9.9'),
];

const routerDnsName = 'Current Router DNS';
const _domains = ['cloudflare.com', 'google.com', 'wikipedia.org'];
const sampleLimit = Duration(milliseconds: 2500);

enum DnsVantage { phone, router }

enum DnsStatus { done, testing, untested, failed }

class DnsRow {
  const DnsRow(
    this.name,
    this.server, {
    this.router = false,
    this.status = DnsStatus.untested,
    this.median,
  });

  final String name;
  final String server;
  final bool router;
  final DnsStatus status;
  final double? median;

  DnsRow finish(double? median) => DnsRow(
    name,
    server,
    router: router,
    status: median == null ? DnsStatus.failed : DnsStatus.done,
    median: median,
  );

  DnsRow get testing =>
      DnsRow(name, server, router: router, status: DnsStatus.testing);
}

Uint8List dnsQuery(int id, String domain) {
  final bytes = BytesBuilder()
    ..add([id >> 8 & 0xff, id & 0xff, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final label in domain.split('.')) {
    if (label.isEmpty) continue;
    bytes
      ..addByte(label.length)
      ..add(label.codeUnits);
  }
  bytes.add([0, 0, 1, 0, 1]);
  return bytes.toBytes();
}

({int id, bool response, int rcode})? dnsHeader(List<int> bytes) {
  if (bytes.length < 12) return null;
  return (
    id: bytes[0] << 8 | bytes[1],
    response: bytes[2] & 0x80 != 0,
    rcode: bytes[3] & 0x0f,
  );
}

bool goodReply(List<int> bytes, int id) {
  final header = dnsHeader(bytes);
  return header != null &&
      header.id == id &&
      header.response &&
      header.rcode != 2;
}

double? median(List<double> samples) {
  if (samples.isEmpty) return null;
  final sorted = List.of(samples)..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

List<DnsRow> sortRows(List<DnsRow> rows) => List.of(rows)
  ..sort((a, b) {
    final am = a.median;
    final bm = b.median;
    if (am != null && bm != null) {
      final by = am.compareTo(bm);
      return by != 0 ? by : a.name.compareTo(b.name);
    }
    if (am != null) return -1;
    if (bm != null) return 1;
    final by = a.status.index.compareTo(b.status.index);
    return by != 0 ? by : a.name.compareTo(b.name);
  });

typedef UdpProbe =
    Future<double?> Function(
      InternetAddress server,
      String domain,
      Duration limit,
      Future<void> stop,
    );

Future<double?> udpProbe(
  InternetAddress server,
  String domain,
  Duration limit,
  Future<void> stop,
) async {
  final socket = await RawDatagramSocket.bind(
    server.type == InternetAddressType.IPv6
        ? InternetAddress.anyIPv6
        : InternetAddress.anyIPv4,
    0,
  );
  final id = Random().nextInt(0x10000);
  final done = Completer<double?>();
  final watch = Stopwatch()..start();
  final timer = Timer(limit, () {
    if (!done.isCompleted) done.complete(null);
  });
  unawaited(
    stop.then((_) {
      if (!done.isCompleted) done.complete(null);
    }),
  );
  socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final packet = socket.receive();
    if (packet == null || done.isCompleted) return;
    final header = dnsHeader(packet.data);
    if (header == null || header.id != id || !header.response) return;
    done.complete(header.rcode == 2 ? null : watch.elapsedMicroseconds / 1000);
  });
  try {
    socket.send(dnsQuery(id, domain), server, 53);
    return await done.future;
  } catch (_) {
    return null;
  } finally {
    timer.cancel();
    socket.close();
  }
}

class DnsSpeedState {
  const DnsSpeedState({
    this.vantage = DnsVantage.phone,
    this.running = false,
    this.rows = const [],
  });

  final DnsVantage vantage;
  final bool running;
  final List<DnsRow> rows;

  List<DnsRow> get shown => rows.isNotEmpty
      ? rows
      : [for (final (name, server) in dnsProviders) DnsRow(name, server)];

  bool get tested => rows.isNotEmpty;

  DnsRow? get fastest {
    DnsRow? best;
    for (final r in rows) {
      final m = r.median;
      if (m == null) continue;
      final bm = best?.median;
      if (bm == null ||
          m < bm ||
          (m == bm && r.name.compareTo(best!.name) < 0)) {
        best = r;
      }
    }
    return best;
  }

  DnsSpeedState copyWith({
    DnsVantage? vantage,
    bool? running,
    List<DnsRow>? rows,
  }) => DnsSpeedState(
    vantage: vantage ?? this.vantage,
    running: running ?? this.running,
    rows: rows ?? this.rows,
  );
}

class DnsSpeed {
  DnsSpeed({
    this.tools,
    required this.routerHost,
    this.probe = udpProbe,
    this.limit = sampleLimit,
    Stopwatch Function()? clock,
  }) : _clock = clock ?? Stopwatch.new;

  final Tools? tools;
  final String routerHost;
  final UdpProbe probe;
  final Duration limit;
  final Stopwatch Function() _clock;

  Future<double?> sample(
    DnsVantage vantage,
    DnsRow row,
    String domain,
    Future<void> stop,
  ) async {
    if (vantage == DnsVantage.phone) {
      final address = InternetAddress.tryParse(row.server);
      if (address == null) return null;
      try {
        return await probe(address, domain, limit, stop);
      } catch (_) {
        return null;
      }
    }
    final t = tools;
    if (t == null) return null;
    final watch = _clock()..start();
    try {
      final result =
          await (row.router ? t.lookup(domain) : t.lookupAt(domain, row.server))
              .timeout(limit);
      if (!result.success) return null;
      return watch.elapsedMicroseconds / 1000;
    } catch (_) {
      return null;
    }
  }

  Future<void> run(
    DnsVantage vantage, {
    required void Function(List<DnsRow> rows) emit,
    required bool Function() stopped,
    required Future<void> stop,
  }) async {
    final rows = [
      DnsRow(routerDnsName, routerHost, router: true),
      for (final (name, server) in dnsProviders) DnsRow(name, server),
    ];
    emit(List.of(rows));
    for (var i = 0; i < rows.length; i++) {
      if (stopped()) return;
      rows[i] = rows[i].testing;
      emit(List.of(rows));
      final samples = <double>[];
      for (final domain in _domains) {
        if (stopped()) break;
        final ms = await sample(vantage, rows[i], domain, stop);
        if (ms != null) samples.add(ms);
      }
      if (stopped()) return;
      rows[i] = rows[i].finish(median(samples));
      emit(List.of(rows));
    }
    emit(sortRows(rows));
  }
}

class DnsSpeedNotifier extends FamilyNotifier<DnsSpeedState, String?> {
  bool _disposed = false;
  int _run = 0;
  Completer<void>? _stop;

  @override
  DnsSpeedState build(String? routerId) {
    ref.onDispose(() {
      _disposed = true;
      _halt();
    });
    return const DnsSpeedState();
  }

  void _halt() {
    _run++;
    final stop = _stop;
    if (stop != null && !stop.isCompleted) stop.complete();
  }

  void setVantage(DnsVantage vantage) {
    if (state.running) return;
    state = state.copyWith(vantage: vantage);
  }

  void cancel() {
    _halt();
    state = state.copyWith(
      running: false,
      rows: [
        for (final r in state.rows)
          r.status == DnsStatus.testing
              ? DnsRow(r.name, r.server, router: r.router)
              : r,
      ],
    );
  }

  Future<void> start() async {
    if (state.running) return;
    final runner = TroubleshootRunner.of(ref);
    final speed = DnsSpeed(
      tools: runner.tools,
      routerHost: runner.reviewer
          ? '192.168.1.1'
          : runner.host ?? '192.168.1.1',
      probe: ref.read(udpProbeProvider),
    );
    final run = ++_run;
    final stop = _stop = Completer<void>();
    bool current() => !_disposed && run == _run;
    state = state.copyWith(running: true);
    await speed.run(
      state.vantage,
      emit: (rows) {
        if (current()) state = state.copyWith(rows: rows);
      },
      stopped: () => !current(),
      stop: stop.future,
    );
    if (!stop.isCompleted) stop.complete();
    if (current()) state = state.copyWith(running: false);
  }
}

final udpProbeProvider = Provider<UdpProbe>((ref) => udpProbe);

final dnsSpeedProvider =
    NotifierProvider.family<DnsSpeedNotifier, DnsSpeedState, String?>(
      DnsSpeedNotifier.new,
    );
