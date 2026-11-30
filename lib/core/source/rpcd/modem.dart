import 'dart:convert';

import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/info.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

const int rawLimit = 8192;

String? modeOf(String? text) {
  if (text == null) return null;
  final word = text.split('|').first.trim().toUpperCase();
  if (word.contains('NSA') || word.contains('ENDC')) return '5g_nsa';
  if (word == 'SA' || word.contains('NR5G') || word.contains('5GNR')) {
    return '5g_sa';
  }
  if (word.contains('LTE')) return '4g';
  if (word.contains('WCDMA') ||
      word.contains('UMTS') ||
      word.contains('HSPA') ||
      word.contains('SCDMA')) {
    return '3g';
  }
  if (word.contains('GSM') || word.contains('EDGE') || word.contains('GPRS')) {
    return '2g';
  }
  return null;
}

String? bandName(Object? value) {
  final text = cleanText(value);
  if (text == null) return null;
  final nr = RegExp(
    r'\b(?:nr5g[-\s]*band|nr[-\s]*band|n)\s*(\d+)\b',
    caseSensitive: false,
  ).firstMatch(text);
  if (nr != null) return 'n${nr.group(1)}';
  final lte = RegExp(
    r'\b(?:lte[-\s]*band|band|b)\s*(\d+)\b',
    caseSensitive: false,
  ).firstMatch(text);
  if (lte != null) return 'B${lte.group(1)}';
  if (RegExp(r'^\d+$').hasMatch(text)) return 'B$text';
  return null;
}

String? simState(Object? value) {
  final text = cleanText(value)?.toLowerCase();
  if (text == null) return null;
  if (text == '1' || text == '5') return 'ready';
  if (text.contains('missing') || text.contains('not inserted')) {
    return 'missing';
  }
  if (text.contains('pin') || text.contains('puk') || text.contains('lock')) {
    return 'locked';
  }
  if (text.contains('error') || text.contains('fail')) return 'error';
  if (text.contains('ready') || text.contains('registered')) return 'ready';
  return null;
}

num? _bandwidth(Object? value) {
  final text = cleanText(value);
  if (text == null) return null;
  final match = RegExp(
    r'@\s*([\d.]+)\s*MHz',
    caseSensitive: false,
  ).firstMatch(text);
  if (match != null) return num.tryParse(match.group(1)!);
  return null;
}

final RegExp _identity = RegExp(
  r'(^|[.\s_])(imei|imsi|iccid|phone)$',
  caseSensitive: false,
);

Json cleanRaw(Map<String, Object?> source, {required bool full}) {
  final out = <String, Object?>{};
  for (final entry in source.entries) {
    final value = entry.value;
    if (value is! String && value is! num && value is! bool) continue;
    if (!full && _identity.hasMatch(entry.key)) continue;
    final text = value is bool
        ? value
        : (value is num ? value : cleanText(value));
    if (text != null) out[entry.key] = text;
  }
  while (out.isNotEmpty && utf8.encode(jsonEncode(out)).length > rawLimit) {
    out.remove(out.keys.last);
  }
  return out;
}

class ModemRead {
  ModemRead(this.summary, this.cells, this.raw);

  final Json summary;
  final List<Json> cells;
  final Json raw;
  String? name;
  String? firmware;
  String? imei;
  Json? sim;
  Json? locks;
}

ModemRead parseFiveG(Json m) {
  final mode = modeOf(cleanText(m['mode']));
  final registration = cleanText(m['registration']);
  final bands = <String>[];
  final primary = bandName(m['pband']);
  if (primary != null) bands.add(primary);
  final cells = <Json>[];
  final isNr = mode == '5g_sa';
  cells.add(
    prune(<String, Object?>{
      'role': 'pcell',
      'rat': isNr ? 'nr' : 'lte',
      'band': primary,
      'earfcn': parseNum(m['earfcn'])?.toInt(),
      'pci': parseNum(m['pci'])?.toInt(),
      'bandwidth_mhz': _bandwidth(m['pband']),
      'rsrp': parseNum(m['rsrp']),
      'rsrq': parseNum(m['rsrq']),
      'sinr': parseNum(m['sinr']),
      'rssi': parseNum(m['rssi']),
    }),
  );
  for (var i = 1; i <= 4; i++) {
    final band = bandName(m['s${i}band']);
    if (band == null) continue;
    final state = cleanText(m['s${i}state'])?.toLowerCase();
    if (state != null &&
        !(state.contains('activ') && !state.contains('deactiv'))) {
      continue;
    }
    if (!bands.contains(band)) bands.add(band);
    cells.add(
      prune(<String, Object?>{
        'role': 'scell',
        'rat': 'lte',
        'band': band,
        'earfcn': parseNum(m['s${i}earfcn'])?.toInt(),
        'pci': parseNum(m['s${i}pci'])?.toInt(),
        'bandwidth_mhz': _bandwidth(m['s${i}band']),
        'rsrp': parseNum(m['s${i}rsrp']),
        'rsrq': parseNum(m['s${i}rsrq']),
        'sinr': parseNum(m['s${i}sinr']),
        'rssi': parseNum(m['s${i}rssi']),
      }),
    );
  }
  final ip = cleanText(m['ipaddr']);
  final summary = prune(<String, Object?>{
    'operator': cleanText(m['operator_name']),
    'mcc': cleanText(m['operator_mcc']) ?? cleanText(m['home_mcc']),
    'mnc': cleanText(m['operator_mnc']) ?? cleanText(m['home_mnc']),
    'roaming': cleanText(m['roaming']) == null ? null : flag(m['roaming']),
    'mode': mode,
    'signal_pct': parseNum(m['signal']),
    'rsrp': parseNum(m['rsrp']),
    'rsrq': parseNum(m['rsrq']),
    'sinr': parseNum(m['sinr']),
    'rssi': parseNum(m['rssi']),
    'bands': bands.isEmpty ? null : bands,
    'connected': ip != null,
    'conn_time':
        parseNum(m['conn_time_sec'])?.toInt() ?? parseDuration(m['conn_time']),
    'ipv4': ip,
    'apn': cleanText(m['iface_apn']),
    'temp': parseNum(m['mtemp']),
  });
  final read = ModemRead(summary, cells, m);
  read.name = cleanText(m['modem']);
  read.firmware = cleanText(m['firmware']);
  read.imei = cleanText(m['imei']);
  final state = simState(registration);
  read.sim = prune(<String, Object?>{
    'slot': parseNum(m['simslot'])?.toInt(),
    'iccid': cleanText(m['iccid']),
    'state': state,
  });
  return read;
}

void _flatten(Object? node, List<(String, Object?)> out) {
  if (node is List) {
    for (final item in node) {
      _flatten(item, out);
    }
  } else if (node is Map) {
    final map = readMap(node)!;
    String? label;
    for (final key in const ['key', 'label', 'name', 'title']) {
      if (map[key] is String && map.containsKey('value')) {
        label = map[key] as String;
        break;
      }
    }
    if (label != null) {
      out.add((label, map['value']));
      return;
    }
    for (final entry in map.entries) {
      final value = entry.value;
      if (value is Map || value is List) {
        _flatten(value, out);
      } else if (!const {'class', 'type', 'extra_info'}.contains(entry.key)) {
        out.add((entry.key, value));
      }
    }
  }
}

List<(String, Object?)> flattenEntries(Object? node) {
  final out = <(String, Object?)>[];
  _flatten(node, out);
  return out;
}

ModemRead parseLabelled(Object? cell, {required bool full}) {
  final entries = flattenEntries(cell);
  final byLabel = <String, Object?>{};
  final raw = <String, Object?>{};
  for (final (label, value) in entries) {
    final key = label.trim().toLowerCase();
    byLabel.putIfAbsent(key, () => value);
    var rawKey = label.trim();
    var n = 2;
    while (raw.containsKey(rawKey)) {
      rawKey = '${label.trim()}#${n++}';
    }
    raw[rawKey] = value;
  }
  Object? at(List<String> names) {
    for (final name in names) {
      final value = byLabel[name];
      if (cleanText(value) != null) return value;
    }
    return null;
  }

  final mode = modeOf(cleanText(at(['network mode', 'mode', 'rat'])));
  final band = bandName(at(['band', 'active band', 'current band']));
  final cells = <Json>[
    prune(<String, Object?>{
      'role': 'pcell',
      'rat': mode == '5g_sa' ? 'nr' : 'lte',
      'band': band,
      'earfcn': parseNum(at(['earfcn', 'arfcn']))?.toInt(),
      'pci': parseNum(at(['pci']))?.toInt(),
      'bandwidth_mhz': parseNum(at(['bandwidth'])),
      'rsrp': parseNum(at(['rsrp'])),
      'rsrq': parseNum(at(['rsrq'])),
      'sinr': parseNum(at(['sinr', 'snr'])),
      'rssi': parseNum(at(['rssi'])),
    }),
  ];
  final summary = prune(<String, Object?>{
    'operator': cleanText(at(['isp', 'operator', 'operator name'])),
    'mcc': cleanText(at(['mcc'])),
    'mnc': cleanText(at(['mnc'])),
    'mode': mode,
    'rsrp': parseNum(at(['rsrp'])),
    'rsrq': parseNum(at(['rsrq'])),
    'sinr': parseNum(at(['sinr', 'snr'])),
    'rssi': parseNum(at(['rssi'])),
    'bands': band == null ? null : <String>[band],
    'conn_time': parseDuration(at(['connect time', 'connected time'])),
    'apn': cleanText(at(['apn'])),
    'temp': parseNum(at(['temperature', 'temp'])),
  });
  final read = ModemRead(summary, cells, cleanRaw(raw, full: full));
  read.name = cleanText(at(['model', 'name']));
  read.firmware = cleanText(at(['firmware', 'revision']));
  read.imei = cleanText(at(['imei']));
  read.sim = prune(<String, Object?>{
    'state': simState(at(['sim status', 'sim state'])),
  });
  if (band != null || cleanText(at(['sim status'])) != null) {
    summary['connected'] ??= true;
  }
  return read;
}

List<String> bandLocks(Object? reply) {
  final out = <String>[];
  for (final (label, value) in flattenEntries(reply)) {
    final lower = label.toLowerCase();
    if (!lower.contains('band') && !lower.contains('lock')) continue;
    final text = cleanText(value);
    if (text == null) continue;
    for (final token in text.split(RegExp(r'[,\s/;]+'))) {
      final name = bandName(token);
      if (name != null && !out.contains(name)) out.add(name);
    }
  }
  return out;
}

ModemRead parseMmcli(Json modem, Json? signal, {required bool full}) {
  final root = readMap(modem['modem']) ?? <String, Object?>{};
  final generic = readMap(root['generic']) ?? <String, Object?>{};
  final gpp = readMap(root['3gpp']) ?? <String, Object?>{};
  final sig = readMap(readMap(readMap(signal?['modem'])?['signal'])?['lte']);
  final nr = readMap(readMap(readMap(signal?['modem'])?['signal'])?['5g']);
  final tech = readStrings(
    generic['access-technologies'],
  ).map((t) => t.toLowerCase());
  String? mode;
  if (tech.contains('5gnr')) {
    mode = tech.contains('lte') ? '5g_nsa' : '5g_sa';
  } else if (tech.contains('lte')) {
    mode = '4g';
  } else {
    mode = modeOf(tech.isEmpty ? null : tech.first);
  }
  final code = cleanText(gpp['operator-code']);
  final quality = readMap(generic['signal-quality']);
  final cell = <String, Object?>{
    'role': mode == '5g_sa' ? 'nr' : 'pcell',
    'rat': mode == '5g_sa' ? 'nr' : 'lte',
    'rsrp': parseNum(sig?['rsrp']),
    'rsrq': parseNum(sig?['rsrq']),
    'sinr': parseNum(sig?['snr']),
    'rssi': parseNum(sig?['rssi']),
  };
  final summary = prune(<String, Object?>{
    'operator': cleanText(gpp['operator-name']),
    'mcc': code != null && code.length >= 5 ? code.substring(0, 3) : null,
    'mnc': code != null && code.length >= 5 ? code.substring(3) : null,
    'roaming': cleanText(gpp['registration-state']) == null
        ? null
        : gpp['registration-state'] == 'roaming',
    'mode': mode,
    'signal_pct': parseNum(quality?['value']),
    'rsrp': parseNum(sig?['rsrp']) ?? parseNum(nr?['rsrp']),
    'rsrq': parseNum(sig?['rsrq']) ?? parseNum(nr?['rsrq']),
    'sinr': parseNum(sig?['snr']) ?? parseNum(nr?['snr']),
    'rssi': parseNum(sig?['rssi']),
    'connected': generic['state'] == null
        ? null
        : generic['state'] == 'connected',
  });
  final raw = <String, Object?>{};
  void walk(String prefix, Object? node) {
    if (node is Map) {
      node.forEach((k, v) => walk(prefix.isEmpty ? '$k' : '$prefix.$k', v));
    } else if (node is List) {
      raw[prefix] = node.join(', ');
    } else {
      raw[prefix] = node;
    }
  }

  walk('', root);
  final read = ModemRead(
    summary,
    cell['rsrp'] != null ? [prune(cell)] : <Json>[],
    cleanRaw(raw, full: full),
  );
  read.name = cleanText(generic['model']);
  read.firmware = cleanText(generic['revision']);
  read.imei = cleanText(gpp['imei']);
  final state = cleanText(generic['state']);
  if (state == 'locked' || state == 'failed') {
    read.sim = <String, Object?>{
      'state': state == 'locked' ? 'locked' : 'error',
    };
  }
  return read;
}

Future<ModemRead> readModem(
  Rpc rpc,
  String source,
  String id, {
  required bool full,
}) async {
  switch (source) {
    case '5gmodem':
      final stampText = await rpc.read('/tmp/5gmodem/metrics_$id.stamp');
      final stamp = double.tryParse(stampText.trim());
      final uptime = readDouble((await rpc.sysInfo())['uptime']);
      if (stamp == null || uptime == null || uptime - stamp >= 300) {
        throw CoreError.badReply();
      }
      final text = await rpc.read('/tmp/5gmodem/metrics_$id.json');
      final map = readMap(decodeJson(text));
      if (map == null) throw CoreError.badReply();
      final read = parseFiveG(map);
      return ModemRead(read.summary, read.cells, cleanRaw(map, full: full))
        ..name = read.name
        ..firmware = read.firmware
        ..imei = read.imei
        ..sim = read.sim;
    case 'qmodem':
      final results = await Future.wait<Object?>([
        rpc.call('qmodem', 'cell_info', {'config_section': id}),
        if (full)
          rpc.opt(
            () =>
                rpc.call('qmodem', 'get_current_band', {'config_section': id}),
          ),
      ]);
      final read = parseLabelled(results[0], full: full);
      if (full && results.length > 1 && results[1] != null) {
        final bands = bandLocks(results[1]);
        if (bands.isNotEmpty) read.locks = <String, Object?>{'bands': bands};
      }
      return read;
    case 'qmodem_script':
      const script = '/usr/share/qmodem/modem_ctrl.sh';
      final cell = await rpc.exec('/bin/sh', [script, 'cell_info', id]);
      final read = parseLabelled(decodeJson(cell), full: full);
      if (full) {
        final band = await rpc.opt(
          () => rpc.exec('/bin/sh', [script, 'get_current_band', id]),
        );
        if (band != null) {
          final bands = bandLocks(decodeJson(band));
          if (bands.isNotEmpty) read.locks = <String, Object?>{'bands': bands};
        }
      }
      return read;
    case 'modemmanager':
      final results = await Future.wait<Object?>([
        rpc.exec('/usr/bin/mmcli', ['-m', id, '-J']),
        rpc.opt(
          () => rpc.exec('/usr/bin/mmcli', ['-m', id, '--signal-get', '-J']),
        ),
      ]);
      final modem = readMap(decodeJson(results[0] as String));
      if (modem == null) throw CoreError.badReply();
      Json? signal;
      final signalText = results[1] as String?;
      if (signalText != null && signalText.trim().isNotEmpty) {
        try {
          signal = readMap(decodeJson(signalText));
        } on CoreError {
          signal = null;
        }
      }
      return parseMmcli(modem, signal, full: full);
  }
  throw CoreError.notFound();
}

Future<Json?> modemSummary(Rpc rpc, ModemStack stack) async {
  if (stack.source == 'none' || stack.modems.isEmpty) return null;
  final id = stack.modems.first['id'] as String;
  final read = await readModem(rpc, stack.source, id, full: false);
  return read.summary;
}

Future<Json> buildModem(
  Rpc rpc,
  ModemStack stack, {
  String? id,
  required bool full,
}) async {
  if (stack.source == 'none') {
    throw unsupported('No modem');
  }
  final ids = stack.modems.map((m) => m['id'] as String).toList();
  final chosen = id ?? (ids.isEmpty ? null : ids.first);
  if (chosen == null || (id != null && !ids.contains(id))) {
    throw CoreError.notFound(agentCode: AgentErrorCode.notFound);
  }
  final out = <String, Object?>{'source': stack.source};
  final (read, error) = await rpc.attempt(
    () => readModem(rpc, stack.source, chosen, full: full),
  );
  if (error != null) {
    if (sectionOf(error) != SectionError.badData) throw error;
    rpc.errors['modem'] = SectionError.badData;
    return out;
  }
  if (read == null) return out;
  if (full) {
    out
      ..['id'] = chosen
      ..['name'] = read.name
      ..['firmware'] = read.firmware
      ..['imei'] = read.imei;
  }
  out['summary'] = read.summary;
  out['cells'] = read.cells;
  if (read.sim != null && read.sim!.isNotEmpty) out['sim'] = read.sim;
  if (full && read.locks != null) out['locks'] = read.locks;
  out['raw'] = read.raw;
  return prune(out);
}
