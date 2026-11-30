// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';

import 'services_models.dart';

List<RouterService> parseServices(ModuleData? d) {
  final list = d?.status['services'];
  if (list is! List) return const [];
  return [
    for (final item in list)
      if (readMap(item) case final m?)
        if (readString(m['name']) case final name? when name.isNotEmpty)
          RouterService(
            name: name,
            enabled: readBool(m['enabled']) ?? false,
            running:
                readBool(m['running']) ?? (readBool(m['enabled']) ?? false),
          ),
  ];
}

List<CronLine> parseCron(ModuleData? d) {
  final text = readString(d?.status['cron']) ?? '';
  final lines = [
    for (final l in text.replaceAll('\r', '').split('\n'))
      if (l.trim().isNotEmpty) CronLine.parse(l),
  ];
  final notes = [
    for (final l in lines)
      if (!l.isTask) l,
  ];
  final tasks =
      [
        for (final l in lines)
          if (l.isTask) l,
      ]..sort((a, b) {
        if (a.off != b.off) return a.off ? 1 : -1;
        return a.command.compareTo(b.command);
      });
  return [...notes, ...tasks];
}

DdnsState parseDdns(ModuleData? d, List<RouterService> services) {
  final config = d?.configs['ddns'];
  if (config == null) return const DdnsState();
  final names = <DdnsName>[];
  String? global;
  var hasGlobal = false;
  for (final e in config.entries) {
    final s = e.value;
    if (s.type == 'ddns' || e.key == 'global') {
      hasGlobal = true;
      global = s.option('is_enabled') ?? global;
    } else if (s.type == 'service') {
      names.add(DdnsName.read(e.key, s.options));
    }
  }
  names.sort((a, b) {
    if (a.enabled != b.enabled) return a.enabled ? -1 : 1;
    return a.name.compareTo(b.name);
  });
  final svc = services.where((s) => s.name == 'ddns').firstOrNull;
  final on = global != null
      ? const {'1', 'true', 'yes', 'on'}.contains(global.toLowerCase())
      : svc != null
      ? (svc.running || svc.enabled)
      : names.any((n) => n.enabled);
  return DdnsState(installed: true, on: on, hasGlobal: hasGlobal, names: names);
}
