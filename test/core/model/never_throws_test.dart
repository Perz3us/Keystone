import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/common.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/diag.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/home.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/model/modem.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/core/model/wifi.dart';

typedef Parser = Object Function(Map<String, Object?> json);

final parsers = <String, Parser>{
  'info': Info.fromJson,
  'home': Home.fromJson,
  'devices': DevicesData.fromJson,
  'device': DeviceDetail.fromJson,
  'wifi': WifiData.fromJson,
  'wifi_key': WifiKey.fromJson,
  'modem': Modem.fromJson,
  'router': RouterStatus.fromJson,
  'network': NetworkData.fromJson,
  'traffic': TrafficData.fromJson,
  'module': ModuleData.fromJson,
  'module_logs': ModuleData.fromJson,
  'module_packages': ModuleData.fromJson,
  'diag': DiagResult.fromJson,
};

final nested = <Parser>[
  Rates.fromJson,
  ByteCounts.fromJson,
  Release.fromJson,
  Board.fromJson,
  AgentError.fromJson,
  Envelope.fromJson,
  ModemRef.fromJson,
  Internet.fromJson,
  DeviceCounts.fromJson,
  TopTalker.fromJson,
  DataPlan.fromJson,
  SystemSummary.fromJson,
  WifiSummary.fromJson,
  Lease.fromJson,
  Device.fromJson,
  UsageDay.fromJson,
  DeviceUsage.fromJson,
  WifiRadio.fromJson,
  WifiNetwork.fromJson,
  ModemSummary.fromJson,
  Cell.fromJson,
  SimInfo.fromJson,
  CellLock.fromJson,
  ModemLocks.fromJson,
  MemoryInfo.fromJson,
  DiskUsage.fromJson,
  StorageInfo.fromJson,
  TempReading.fromJson,
  NetPort.fromJson,
  NetInterface.fromJson,
  WanTraffic.fromJson,
  DeviceTraffic.fromJson,
  UciSection.fromJson,
  LogLine.fromJson,
  PackageEntry.fromJson,
  PackagesStatus.fromJson,
];

final replacements = <Object? Function()>[
  () => null,
  () => 0,
  () => -1.5,
  () => 'x',
  () => '',
  () => true,
  () => <Object?>[],
  () => <Object?>[1, 'x', null],
  () => <String, Object?>{},
  () => <String, Object?>{'a': 1},
];

Object? copy(Object? v) {
  if (v is Map) {
    return <String, Object?>{
      for (final e in v.entries) e.key.toString(): copy(e.value),
    };
  }
  if (v is List) return [for (final e in v) copy(e)];
  return v;
}

void collect(Object? node, List<Object> path, List<List<Object>> out) {
  if (node is Map) {
    for (final key in node.keys) {
      final next = [...path, key as Object];
      out.add(next);
      collect(node[key], next, out);
    }
  } else if (node is List) {
    for (var i = 0; i < node.length; i++) {
      final next = [...path, i];
      out.add(next);
      collect(node[i], next, out);
    }
  }
}

Map<String, Object?> replaceAt(
  Map<String, Object?> data,
  List<Object> path,
  Object? value,
) {
  final root = copy(data)! as Map<String, Object?>;
  Object? parent = root;
  for (var i = 0; i < path.length - 1; i++) {
    final step = path[i];
    parent = parent is Map ? parent[step] : (parent! as List)[step as int];
  }
  final last = path.last;
  if (parent is Map) {
    parent[last] = value;
  } else {
    (parent! as List)[last as int] = value;
  }
  return root;
}

Map<String, Object?> loadData(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  for (final entry in parsers.entries) {
    test('${entry.key} survives any single replaced value', () {
      final data = loadData(entry.key);
      final paths = <List<Object>>[];
      collect(data, <Object>[], paths);
      expect(paths, isNotEmpty);
      for (final path in paths) {
        for (final make in replacements) {
          final mutated = replaceAt(data, path, make());
          expect(
            () => entry.value(mutated),
            returnsNormally,
            reason: '${entry.key} at $path',
          );
        }
      }
    });
  }

  test('empty map parses everywhere', () {
    for (final parse in [...parsers.values, ...nested]) {
      expect(() => parse(<String, Object?>{}), returnsNormally);
    }
  });

  test('empty data models have empty lists and unknown enums', () {
    expect(Info.fromJson({}).api, isEmpty);
    expect(Info.fromJson({}).modems, isEmpty);
    expect(Home.fromJson({}).top, isEmpty);
    expect(DevicesData.fromJson({}).devices, isEmpty);
    expect(Device.fromJson({}).ipv6, isEmpty);
    expect(DeviceUsage.fromJson({}).days, isEmpty);
    expect(WifiData.fromJson({}).radios, isEmpty);
    expect(WifiData.fromJson({}).networks, isEmpty);
    expect(Modem.fromJson({}).cells, isEmpty);
    expect(RouterStatus.fromJson({}).temps, isEmpty);
    expect(NetworkData.fromJson({}).interfaces, isEmpty);
    expect(TrafficData.fromJson({}).sources, isEmpty);
    expect(ModuleData.fromJson({}).configs, isEmpty);
    expect(Modem.fromJson({}).source.wire, '');
    expect(ModuleData.fromJson({}).id.wire, '');
    expect(Info.fromJson({}).pkg.wire, '');
    expect(NetInterface.fromJson({}).kind.wire, '');
  });
}
