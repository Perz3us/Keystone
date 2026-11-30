import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/devices.dart';
import 'package:keystone/core/source/rpcd/info.dart';
import 'package:keystone/core/source/rpcd/modem.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/rpcd/wan.dart';

Json? systemOf(Json? info) {
  if (info == null) return null;
  final memory = readMap(info['memory']);
  final total = readInt(memory?['total']);
  final available = memAvailable(memory);
  final load = info['load'];
  final first = load is List && load.isNotEmpty ? readDouble(load[0]) : null;
  return prune(<String, Object?>{
    'uptime': readInt(info['uptime']),
    'load': first == null ? null : round2(first / 65536),
    'mem_used_pct': total == null || total == 0
        ? null
        : round1((total - available) / total * 100),
  });
}

Json? _wifiOf(Json? status) {
  if (status == null) return null;
  var up = 0;
  String? ssid;
  for (final entry in status.values) {
    final radio = readMap(entry);
    if (radio == null || radio['up'] != true) continue;
    up++;
    final interfaces = radio['interfaces'];
    if (ssid != null || interfaces is! List) continue;
    for (final iface in interfaces) {
      final config = readMap(readMap(iface)?['config']);
      if (config == null ||
          config['mode'] != 'ap' ||
          flag(config['disabled'])) {
        continue;
      }
      final nets = stringList(config['network']);
      if (flag(config['isolate']) || nets.any((n) => n != 'lan')) continue;
      ssid = readString(config['ssid']);
      if (ssid != null) break;
    }
  }
  return prune(<String, Object?>{
    'radios': status.length,
    'radios_up': up,
    'home_ssid': ssid,
  });
}

Json? _planOf(Json? info) {
  if (info == null) return null;
  final active = readString(info['active_sim']);
  final plans = info['plans'];
  if (active == null || active.isEmpty || plans is! List) return null;
  for (final entry in plans) {
    final plan = readMap(entry);
    if (plan == null || plan['sim'] != active) continue;
    final kind = cleanText(plan['plan'])?.toLowerCase();
    if (kind != 'unlimited' && kind != 'capped' && kind != 'fairuse') {
      return null;
    }
    return prune(<String, Object?>{
      'sim': active,
      'plan': kind,
      'allowance_gb': readInt(plan['allowance_gb']),
      'billing_day': readInt(plan['billing_day']),
      'period_start': readString(plan['period_start']),
      'period_end': readString(plan['period_end']),
      'since': readString(plan['since']),
      'down': readInt(plan['down']),
      'up': readInt(plan['up']),
    });
  }
  return null;
}

Future<Json> buildHome(Rpc rpc, ModemStack? caps) async {
  final dump = rpc.src('internet', () => rpc.ifaceDump());
  final devices = rpc.src(null, () => rpc.call('network.device', 'status'));
  final system = rpc.src('system', () => rpc.sysInfo());
  final wireless = rpc.src('wifi', () => wirelessStatus(rpc));
  final bandix = rpc.src('rates', () => loadBandix(rpc), count: false);
  final history = rpc.src('plan', () async {
    if (!await rpc.has('keystone.history')) return null;
    return rpc.call('keystone.history', 'info');
  }, count: false);
  final modem = rpc.src('modem', () async {
    final stack = caps ?? await detectModem(rpc);
    final summary = await modemSummary(rpc, stack);
    if (summary == null) throw CoreError.notFound();
    return summary;
  });
  final merged = mergeDevices(rpc, record: false);

  await Future.wait<Object?>([
    dump,
    devices,
    system,
    wireless,
    bandix,
    history,
    modem,
    merged,
  ]);
  final dumpReply = await dump;
  final deviceReply = await devices;
  final wan = dumpReply == null ? null : chooseWan(interfaces(dumpReply));
  final out = <String, Object?>{};
  if (dumpReply != null) {
    out['internet'] = internetOf(wan);
    final bytes = wanBytes(wan, deviceReply ?? <String, Object?>{});
    if (bytes != null) out['wan_bytes'] = bytes;
  }
  final summary = await modem;
  if (summary != null) out['modem'] = summary;

  final mergeResult = await merged;
  if (mergeResult.usable) {
    out['devices'] = <String, Object?>{
      'online': mergeResult.online,
      'known': mergeResult.devices.length,
    };
  } else {
    rpc.errors['devices'] = rpc.firstError == null
        ? sectionOf(CoreError.notFound())!
        : sectionOf(rpc.firstError!)!;
  }

  final flows = await bandix;
  if (flows != null) {
    var down = 0.0;
    var up = 0.0;
    for (final flow in flows) {
      down += readDouble(flow['t_rx_r']) ?? 0;
      up += readDouble(flow['t_tx_r']) ?? 0;
    }
    out['rates'] = <String, Object?>{'down': down, 'up': up};
    final names = <String, String?>{
      for (final d in mergeResult.devices)
        d['mac'] as String: d['name'] as String?,
    };
    final ranked =
        flows
            .where((f) => f['conn'] != 'router')
            .map(
              (f) => (
                f,
                (readDouble(f['t_rx_r']) ?? 0) + (readDouble(f['t_tx_r']) ?? 0),
              ),
            )
            .where((r) => r.$2 > 0)
            .toList()
          ..sort((a, b) => b.$2.compareTo(a.$2));
    out['top'] = <Json>[
      for (final (flow, _) in ranked.take(5))
        prune(<String, Object?>{
          'mac': normMac(flow['mac']),
          'name': names[normMac(flow['mac'])],
          'down': readDouble(flow['t_rx_r']) ?? 0,
          'up': readDouble(flow['t_tx_r']) ?? 0,
        }),
    ];
  }
  final plan = _planOf(await history);
  if (plan != null) out['plan'] = plan;
  final systemValue = systemOf(await system);
  if (systemValue != null) out['system'] = systemValue;
  final wifi = _wifiOf(await wireless);
  if (wifi != null) out['wifi'] = wifi;
  return out;
}
