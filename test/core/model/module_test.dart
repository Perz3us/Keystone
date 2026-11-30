import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/module.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('firewall good', () {
    final m = ModuleData.fromJson(data('module'));
    expect(m.id, ModuleId.firewall);
    expect(m.configs.keys, ['firewall']);
    final fw = m.configs['firewall']!;
    expect(fw.length, 2);
    final rule = fw['allow-dns']!;
    expect(rule.type, 'rule');
    expect(rule.name, 'allow-dns');
    expect(rule.anonymous, false);
    expect(rule.index, 0);
    expect(rule.option('src'), 'lan');
    expect(rule.option('dest_port'), '53');
    expect(rule.option('proto'), isNull);
    expect(rule.list('proto'), ['tcp', 'udp']);
    expect(rule.list('src'), ['lan']);
    expect(rule.list('missing'), isEmpty);
    expect(rule.option('missing'), isNull);
    expect(rule.options.keys, ['src', 'dest_port', 'proto']);
    final zone = fw['cfg012345']!;
    expect(zone.type, 'zone');
    expect(zone.name, 'cfg012345');
    expect(zone.anonymous, true);
    expect(zone.index, 1);
    expect(zone.list('network'), ['lan', 'wan']);
    expect(zone.option('network'), isNull);
    expect(zone.option('input'), 'ACCEPT');
    expect(m.status, {'rules': 2, 'zones': 1});
    expect(m.logLines, isEmpty);
    expect(m.packages, isNull);
  });

  test('firewall junk', () {
    final m = ModuleData.fromJson(data('module_junk'));
    expect(m.id, ModuleId.unknown);
    expect(m.configs.keys, ['firewall', 'empty']);
    expect(m.configs['empty'], isEmpty);
    final fw = m.configs['firewall']!;
    expect(fw.keys, ['allow-dns', 'cfg012345']);
    final rule = fw['allow-dns']!;
    expect(rule.type, 'rule');
    expect(rule.anonymous, false);
    expect(rule.index, 0);
    expect(rule.option('src'), 'lan');
    expect(rule.list('proto'), ['tcp', '5']);
    expect(rule.option('dest_port'), isNull);
    expect(rule.options.containsKey('dropped'), false);
    final zone = fw['cfg012345']!;
    expect(zone.name, '5');
    expect(zone.anonymous, true);
    expect(zone.index, isNull);
    expect(zone.list('network'), ['lan']);
    expect(zone.option('network'), 'lan');
    expect(m.status['rules'], '2');
    expect(m.logLines, isEmpty);
    expect(m.packages, isNull);
  });

  test('logs good', () {
    final m = ModuleData.fromJson(data('module_logs'));
    expect(m.id, ModuleId.logs);
    expect(m.configs, isEmpty);
    expect(m.packages, isNull);
    expect(m.logLines.length, 2);
    expect(m.logLines[0].ts, 1800000000);
    expect(m.logLines[0].level, 'info');
    expect(m.logLines[0].source, 'kernel');
    expect(m.logLines[0].text, 'Test log line one');
    expect(m.logLines[1].ts, 1800000060);
    expect(m.logLines[1].level, 'warn');
    expect(m.logLines[1].source, 'cron');
    expect(m.logLines[1].text, 'Test log line two');
    expect(m.status['count'], 2);
  });

  test('logs junk', () {
    final m = ModuleData.fromJson(data('module_logs_junk'));
    expect(m.id, ModuleId.logs);
    expect(m.configs['system']!['main']!.options, isEmpty);
    expect(m.logLines.length, 2);
    expect(m.logLines[0].ts, 1800000000);
    expect(m.logLines[0].level, '5');
    expect(m.logLines[0].source, isNull);
    expect(m.logLines[0].text, 'Test log line one');
    expect(m.logLines[1].ts, isNull);
    expect(m.logLines[1].level, isNull);
    expect(m.logLines[1].source, 'kernel');
    expect(m.logLines[1].text, '7');
  });

  test('packages good', () {
    final m = ModuleData.fromJson(data('module_packages'));
    expect(m.id, ModuleId.packages);
    expect(m.logLines, isEmpty);
    final p = m.packages!;
    expect(p.engine, PkgEngine.opkg);
    expect(p.freeBytes, 104857600);
    expect(p.installed.length, 2);
    expect(p.installed[0].name, 'busybox');
    expect(p.installed[0].version, '1.36.1');
    expect(p.installed[1].name, 'curl');
    expect(p.installed[1].version, '8.9.1');
  });

  test('packages junk', () {
    final m = ModuleData.fromJson(data('module_packages_junk'));
    final p = m.packages!;
    expect(p.engine, PkgEngine.unknown);
    expect(p.freeBytes, 104857600);
    expect(p.installed.length, 2);
    expect(p.installed[0].name, 'busybox');
    expect(p.installed[0].version, '1');
    expect(p.installed[1].name, isNull);
    expect(p.installed[1].version, isNull);
  });

  test('empty', () {
    final m = ModuleData.fromJson({});
    expect(m.id, ModuleId.unknown);
    expect(m.configs, isEmpty);
    expect(m.status, isEmpty);
    expect(m.logLines, isEmpty);
    expect(m.packages, isNull);
    expect(ModuleData.fromJson({'configs': []}).configs, isEmpty);
    expect(ModuleData.fromJson({'status': 'x'}).status, isEmpty);
    final logs = ModuleData.fromJson({'id': 'logs'});
    expect(logs.logLines, isEmpty);
    final pk = ModuleData.fromJson({'id': 'packages'});
    expect(pk.packages!.engine, PkgEngine.unknown);
    expect(pk.packages!.installed, isEmpty);
    final s = UciSection.fromJson({});
    expect(s.options, isEmpty);
    expect(s.list('x'), isEmpty);
  });
}
