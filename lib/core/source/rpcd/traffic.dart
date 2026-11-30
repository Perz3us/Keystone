import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/devices.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/rpcd/wan.dart';

const Set<String> trafficPeriods = <String>{
  'live',
  'today',
  'month',
  'billing',
};

Future<Json?> _wanCounters(Rpc rpc) async {
  final dump = await rpc.opt(() => rpc.ifaceDump());
  final status = await rpc.opt(() => rpc.call('network.device', 'status'));
  if (dump == null || status == null) return null;
  return wanBytes(chooseWan(interfaces(dump)), status);
}

int _total(Json row) =>
    (row['down'] as num).toInt() + (row['up'] as num).toInt();

Future<Json> buildTraffic(Rpc rpc, String period) async {
  if (period == 'today') throw unsupported('No source keeps per-day totals.');
  final present = await Future.wait([
    rpc.has('luci.bandix'),
    rpc.has('keystone.devices'),
    rpc.exists('/usr/sbin/nlbw'),
    rpc.has('keystone.history'),
  ]);
  final hasBandix = present[0];
  final hasDevices = present[1];
  final hasNlbw = present[2];
  final hasHistory = present[3];
  final sources = <String>[
    if (hasBandix) 'bandix',
    if (hasDevices) 'keystone.devices',
    if (hasNlbw) 'nlbwmon',
  ];

  if (period == 'live') {
    if (!hasBandix) throw unsupported('Live traffic needs bandix.');
    final wanF = _wanCounters(rpc);
    final namesF = loadNames(rpc);
    final flowsF = rpc.src<List<Json>>(
      'devices',
      () async => (await loadBandix(rpc))!,
    );
    await Future.wait<Object?>([wanF, namesF, flowsF]);
    final flows = await flowsF;
    if (flows == null) throw rpc.firstError ?? CoreError.badReply();
    final names = await namesF;
    final rows = flows
        .where((f) => f['conn'] != 'router')
        .map(
          (f) => prune(<String, Object?>{
            'mac': normMac(f['mac']),
            'name': names[normMac(f['mac'])],
            'down': readDouble(f['t_rx_r']) ?? 0,
            'up': readDouble(f['t_tx_r']) ?? 0,
          }),
        )
        .toList();
    rows.sort((a, b) => _total(b).compareTo(_total(a)));
    return prune(<String, Object?>{
      'sources': sources,
      'wan': await wanF,
      'devices': rows.take(256).toList(),
    });
  }

  Future<String?> nlbw() =>
      rpc.opt(() => rpc.exec('/usr/sbin/nlbw', ['-c', 'json', '-g', 'mac']));
  final wanF = _wanCounters(rpc);
  final namesF = loadNames(rpc);
  final usageF = hasDevices
      ? rpc.opt(() => rpc.call('keystone.devices', 'usage'))
      : Future<Json?>.value();
  final historyF = hasHistory
      ? rpc.opt(() => rpc.call('keystone.history', 'info'))
      : Future<Json?>.value();
  final nlbwF = hasNlbw && !hasDevices ? nlbw() : Future<String?>.value();
  final names = await namesF;
  final usage = await usageF;
  String? start;
  String? end;
  var rows = <Json>[];
  var found = false;
  final list = usage?['devices'];
  start = readString(usage?['period_start']);
  if (list is List && (period == 'billing' || (start ?? '').endsWith('-01'))) {
    found = true;
    end = readString(usage?['period_end']);
    rows = <Json>[
      for (final e in list)
        if (readMap(e) case final m?)
          if (normMac(m['mac']) != null)
            prune(<String, Object?>{
              'mac': normMac(m['mac']),
              'name': names[normMac(m['mac'])],
              'down': readInt(m['down']) ?? 0,
              'up': readInt(m['up']) ?? 0,
            }),
    ];
  }
  if (!found && hasNlbw) {
    final text = await nlbwF ?? await nlbw();
    final parsed = text == null ? null : _nlbw(text, names);
    if (parsed != null) {
      found = true;
      rows = parsed;
      start = null;
    }
  }
  if (!found) throw unsupported('No per-device source for this period.');
  rows.sort((a, b) => _total(b).compareTo(_total(a)));
  final history = await historyF;
  final plans = history?['plans'];
  Json? plan;
  if (plans is List) {
    for (final p in plans) {
      final m = readMap(p);
      if (m != null && m['sim'] == history?['active_sim']) plan = m;
    }
  }
  final wanOut = prune(<String, Object?>{
    ...?await wanF,
    'period_down': readInt(plan?['down']),
    'period_up': readInt(plan?['up']),
  });
  return prune(<String, Object?>{
    'sources': sources,
    'wan': wanOut.isEmpty ? null : wanOut,
    'devices': rows.take(256).toList(),
    'period_start': start,
    'period_end': end,
  });
}

List<Json>? _nlbw(String text, Map<String, String> names) {
  try {
    final map = readMap(decodeJson(text));
    final columns = map?['columns'];
    final data = map?['data'];
    if (columns is! List || data is! List) return null;
    final mac = columns.indexOf('mac');
    final rx = columns.indexOf('rx_bytes');
    final tx = columns.indexOf('tx_bytes');
    if (mac < 0 || rx < 0 || tx < 0) return null;
    final need = [mac, rx, tx].reduce((a, b) => a > b ? a : b);
    final totals = <String, List<int>>{};
    for (final row in data) {
      if (row is! List || row.length <= need) continue;
      final address = normMac(row[mac]);
      if (address == null) continue;
      final t = totals.putIfAbsent(address, () => [0, 0]);
      t[0] += readInt(row[rx]) ?? 0;
      t[1] += readInt(row[tx]) ?? 0;
    }
    return <Json>[
      for (final e in totals.entries)
        prune(<String, Object?>{
          'mac': e.key,
          'name': names[e.key],
          'down': e.value[0],
          'up': e.value[1],
        }),
    ];
  } on CoreError {
    return null;
  }
}
