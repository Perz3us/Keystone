// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/poll/poll_notifier.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/source.dart';

import 'cellular/cellular_data.dart';
import 'cellular/cellular_module.dart';
import 'modem/modem_metrics.dart';
import 'noob_rpc.dart';

class FinalGuard {
  NoobRpcError? _hit;

  bool get hit => _hit != null;

  static bool isFinal(Object e) =>
      e is NoobRpcError &&
      (identical(e, NoobRpcError.refused) ||
          e.message == 'Not found' ||
          e.message == 'Method not found');

  Future<T> run<T>(Future<T> Function() fetch) async {
    final seen = _hit;
    if (seen != null) throw seen;
    try {
      return await fetch();
    } catch (e) {
      if (e is NoobRpcError && isFinal(e)) _hit = e;
      rethrow;
    }
  }

  void clear() => _hit = null;
}

Reply<T> _fresh<T>(T data) => Reply<T>(
  data: data,
  same: false,
  rev: null,
  up: null,
  errors: const <String, SectionError>{},
  origin: Origin.rpcd,
  at: DateTime.now(),
);

class QmodemReading {
  QmodemReading(this.raw)
    : info = CellEntry.parse(_part(raw, 'cell')),
      _band = Carrier.parse(_part(raw, 'band'));

  final Map<String, dynamic> raw;
  final List<CellEntry> info;
  final (String?, List<Carrier>) _band;

  String? get mode => _band.$1;
  List<Carrier> get carriers => _band.$2;

  static Map<String, dynamic> _part(Map<String, dynamic> raw, String key) {
    final part = raw[key];
    return part is Map ? Map<String, dynamic>.from(part) : const {};
  }
}

ModemMetrics _metricsFrom(Map<String, Object?> json) {
  final raw = json['raw'];
  final age = json['age'];
  return ModemMetrics(
    raw is Map ? Map<String, dynamic>.from(raw) : const {},
    age: age is int ? age : null,
  );
}

Map<String, Object?> _metricsRaw(ModemMetrics m) => {
  'raw': m.raw,
  'age': m.age,
};

class FiveGMetricsNotifier extends PollFamilyNotifier<ModemMetrics, String> {
  final FinalGuard guard = FinalGuard();

  @override
  PollSpec<ModemMetrics> specFor(String file) {
    final bus = noobBusFrom(ref.watch(activeSessionProvider));
    return PollSpec<ModemMetrics>(
      method: 'noob.5gmodem',
      params: <String, Object?>{'file': file},
      screen: 'module:noobwrt_modem',
      every: const Duration(seconds: 5),
      fetch: (_, _) =>
          guard.run(() async => _fresh(await readModemMetrics(bus, file))),
      parse: _metricsFrom,
      raw: _metricsRaw,
    );
  }

  Future<void> retry() {
    guard.clear();
    return refresh();
  }
}

final fiveGMetricsProvider = AsyncNotifierProvider.autoDispose
    .family<FiveGMetricsNotifier, Reply<ModemMetrics>, PollArg<String>>(
      FiveGMetricsNotifier.new,
    );

class QmodemNotifier extends PollFamilyNotifier<QmodemReading, Object?> {
  final FinalGuard guard = FinalGuard();
  QmodemSession? session;

  @override
  PollSpec<QmodemReading> specFor(Object? arg) {
    final live = QmodemSession(noobBusFrom(ref.watch(activeSessionProvider)));
    session = live;
    return PollSpec<QmodemReading>(
      method: 'noob.qmodem',
      screen: 'module:noobwrt_cellular',
      every: const Duration(seconds: 10),
      fetch: (_, _) => guard.run(() async => _fresh(await live.read())),
      parse: (json) => QmodemReading(Map<String, dynamic>.from(json)),
      raw: (reading) => reading.raw,
    );
  }

  Future<void> retry() {
    guard.clear();
    session?.modem = null;
    return refresh();
  }
}

final qmodemProvider = AsyncNotifierProvider.autoDispose
    .family<QmodemNotifier, Reply<QmodemReading>, PollArg<Object?>>(
      QmodemNotifier.new,
    );

class PhoneStatusNotifier
    extends PollFamilyNotifier<Map<String, dynamic>, Object?> {
  final FinalGuard guard = FinalGuard();

  @override
  PollSpec<Map<String, dynamic>> specFor(Object? arg) {
    final bus = noobBusFrom(ref.watch(activeSessionProvider));
    return PollSpec<Map<String, dynamic>>(
      method: 'noob.phone',
      screen: 'module:noobwrt_phone',
      every: const Duration(seconds: 3),
      cacheable: false,
      fetch: (_, _) =>
          guard.run(() async => _fresh(await noobCall(bus, 'fxs', 'status'))),
      parse: Map<String, dynamic>.from,
      raw: (data) => data,
    );
  }

  Future<void> retry() {
    guard.clear();
    return refresh();
  }
}

final phoneStatusProvider = AsyncNotifierProvider.autoDispose
    .family<PhoneStatusNotifier, Reply<Map<String, dynamic>>, PollArg<Object?>>(
      PhoneStatusNotifier.new,
    );

class AlignNotifier extends PollFamilyNotifier<ModemMetrics, String> {
  final FinalGuard guard = FinalGuard();

  @override
  PollSpec<ModemMetrics> specFor(String file) {
    final bus = noobBusFrom(ref.watch(activeSessionProvider));
    return PollSpec<ModemMetrics>(
      method: 'noob.align',
      params: <String, Object?>{'file': file},
      screen: 'module:noobwrt_align',
      every: const Duration(seconds: 2),
      cacheable: false,
      fetch: (_, _) => guard.run(
        () async => _fresh(
          await readModemMetrics(bus, file).timeout(const Duration(seconds: 5)),
        ),
      ),
      parse: _metricsFrom,
      raw: _metricsRaw,
    );
  }
}

final alignProvider = AsyncNotifierProvider.autoDispose
    .family<AlignNotifier, Reply<ModemMetrics>, PollArg<String>>(
      AlignNotifier.new,
    );
