// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/modules/sqm/sqm_models.dart';

final RegExp _deviceName = RegExp(r'^[A-Za-z0-9_.-]{1,15}$');
final RegExp _sent = RegExp(r'Sent \S+ bytes \S+ pkt \(dropped (\d+)');
final RegExp _backlog = RegExp(r'backlog \S+ (\d+)p');

const _paths = ['/usr/sbin/tc', '/sbin/tc'];

bool sqmDeviceOk(String device) => _deviceName.hasMatch(device);

SqmReading? parseTc(String text) {
  final blocks = <List<String>>[];
  for (final line in text.split('\n')) {
    if (line.startsWith('qdisc ')) {
      blocks.add([line]);
    } else if (blocks.isNotEmpty) {
      blocks.last.add(line);
    }
  }
  final root =
      blocks
          .where((b) => b.first.split(RegExp(r'\s+')).contains('root'))
          .firstOrNull ??
      blocks.where((b) => !b.first.startsWith('qdisc ingress')).firstOrNull;
  if (root == null) return const SqmReading('none', 0, 0);
  final kind = root.first.split(RegExp(r'\s+'))[1];
  if (!SqmReading.isShaping(kind)) return SqmReading(kind, 0, 0);
  final body = root.join('\n');
  final sent = _sent.firstMatch(body);
  if (sent == null) return null;
  return SqmReading(
    kind,
    int.tryParse(_backlog.firstMatch(body)?.group(1) ?? '') ?? 0,
    int.parse(sent.group(1)!),
  );
}

Future<SqmReading?> readTc(Ubus ubus, String device) async {
  if (!sqmDeviceOk(device)) return null;
  for (final path in _paths) {
    try {
      final reply = await ubus.call('file', 'exec', {
        'command': path,
        'params': ['-s', 'qdisc', 'show', 'dev', device],
      });
      final out = reply['stdout'];
      final text = out is String ? out : '';
      if (readInt(reply['code']) != 0 && text.isEmpty) return null;
      return parseTc(text);
    } catch (e) {
      if (e is! CoreError || e.kind != CoreErrorKind.notFound) return null;
    }
  }
  return null;
}
