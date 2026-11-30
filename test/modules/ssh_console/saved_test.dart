// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/modules/ssh_console/host_keys.dart';
import 'package:keystone/modules/ssh_console/saved_commands.dart';
import 'package:keystone/modules/ssh_console/saved_provider.dart';

import 'support.dart';

class _SlowKv extends MemoryKeyValueStore {
  Completer<void>? readGate;
  Completer<void>? writeGate;

  @override
  Future<String?> read(String key) async {
    await readGate?.future;
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    await writeGate?.future;
    return super.write(key, value);
  }
}

int _n = 0;
String _id() => 'gen${++_n}';

Map<String, Object?> _cmd(String name, String command, [String? id]) => {
  'id': ?id,
  'name': name,
  'command': command,
};

void main() {
  group('import', () {
    test('reads a list, a data wrapper and a backup file', () {
      final one = [_cmd('Up', 'uptime')];
      expect(importItems(jsonEncode(one)), hasLength(1));
      expect(importItems(jsonEncode({'data': one})), hasLength(1));
      expect(
        importItems(
          jsonEncode({
            'categories': {
              'sshSavedCommands': {'data': one},
            },
          }),
        ),
        hasLength(1),
      );
      expect(importItems('not json'), isNull);
      expect(importItems('{"x":1}'), isNull);
    });

    test('skips bad entries, exact copies and stops at 50', () {
      final current = [
        SavedCommand(
          id: 'a',
          name: 'Up',
          command: 'uptime',
          createdAt: DateTime(2020),
        ),
      ];
      final r = mergeImport(current, [
        _cmd('Up', 'uptime'),
        _cmd('', 'x'),
        _cmd('n', 'x' * 501),
        'junk',
        _cmd('Up2', 'uptime -p', 'a'),
        for (var i = 0; i < 60; i++) _cmd('c$i', 'echo $i'),
      ], _id);
      expect(r.list, hasLength(50));
      expect(r.list.first.id, 'a');
      expect(r.list.first.command, 'uptime -p');
      expect(r.added, 50);
    });
  });

  test('risk rules', () {
    for (final c in [
      'rm -rf /overlay',
      'rm -R /tmp/x',
      'sysupgrade -n x.bin',
      'firstboot -y',
      'mtd erase rootfs',
      'dd if=/dev/zero of=/dev/mtd0',
      'mkfs.ext4 /dev/sda1',
    ]) {
      expect(commandRisk(c), CommandRisk.destructive, reason: c);
    }
    for (final c in [
      'reboot',
      'poweroff',
      'uci commit network',
      'opkg install htop',
      'passwd',
      'iptables -F',
      'nft flush ruleset',
      '/etc/init.d/network restart',
    ]) {
      expect(commandRisk(c), CommandRisk.elevated, reason: c);
    }
    expect(commandRisk('uptime'), CommandRisk.normal);
    expect(commandRisk('rm /tmp/a'), CommandRisk.normal);
  });

  group('provider', () {
    test('loads the existing list under the old key', () async {
      final kv = MemoryKeyValueStore({
        'ssh_saved_commands_r1': jsonEncode([
          {
            'id': 'x',
            'routerId': 'r1',
            'name': 'Up',
            'command': 'uptime',
            'createdAt': '2024-01-01T00:00:00.000',
          },
        ]),
      });
      final c = container(kv);
      c.listen(savedCommandsProvider('r1'), (_, _) {});
      await settle();
      final s = c.read(savedCommandsProvider('r1'));
      expect(s.ready, isTrue);
      expect(s.list.single.name, 'Up');
    });

    test('writes refuse until the list has loaded', () async {
      final kv = _SlowKv()..readGate = Completer<void>();
      final c = container(kv);
      c.listen(savedCommandsProvider('r1'), (_, _) {});
      final n = c.read(savedCommandsProvider('r1').notifier);
      expect(await n.save('Up', 'uptime'), SaveOutcome.failed);
      expect(await n.remove('x'), isFalse);
      expect(await n.import(jsonEncode([_cmd('a', 'b')])), 0);
      expect(kv.values, isEmpty);
      kv.readGate!.complete();
      await settle();
      expect(await n.save('Up', 'uptime'), SaveOutcome.ok);
      expect(kv.values.keys, ['ssh_saved_commands_r1']);
    });

    test('save, the limit, remove and import', () async {
      final kv = MemoryKeyValueStore();
      final c = container(kv);
      c.listen(savedCommandsProvider('r1'), (_, _) {});
      await settle();
      final n = c.read(savedCommandsProvider('r1').notifier);
      expect(await n.save(' ', 'x'), SaveOutcome.invalid);
      for (var i = 0; i < 50; i++) {
        expect(await n.save('c$i', 'echo $i'), SaveOutcome.ok);
      }
      expect(await n.save('one more', 'x'), SaveOutcome.full);
      final first = c.read(savedCommandsProvider('r1')).list.first;
      expect(await n.remove(first.id), isTrue);
      expect(c.read(savedCommandsProvider('r1')).list, hasLength(49));
      expect(await n.import(jsonEncode([_cmd('new', 'date')])), 1);
      expect(c.read(savedCommandsProvider('r1')).list, hasLength(50));
      final stored = jsonDecode(kv.values['ssh_saved_commands_r1']!) as List;
      expect(stored, hasLength(50));
    });

    test('a write finishes after the screen closes', () async {
      final kv = _SlowKv();
      final c = container(kv);
      final sub = c.listen(savedCommandsProvider('r1'), (_, _) {});
      await settle();
      final n = c.read(savedCommandsProvider('r1').notifier);
      kv.writeGate = Completer<void>();
      final saving = n.save('Up', 'uptime');
      sub.close();
      await settle();
      kv.writeGate!.complete();
      expect(await saving, SaveOutcome.ok);
      expect(kv.values['ssh_saved_commands_r1'], contains('uptime'));
      await settle();
    });
  });

  test('host keys: first use, match, mismatch, trust', () async {
    final keys = HostKeys(MemoryKeyValueStore());
    expect(await keys.check('Router', 22, 'aa'), isTrue);
    expect(await keys.check('router', 22, 'aa'), isTrue);
    expect(await keys.check('router', 22, 'bb'), isFalse);
    expect(await keys.check('router', 2222, 'bb'), isTrue);
    await keys.trust('router', 22, 'bb');
    expect(await keys.check('router', 22, 'bb'), isTrue);
  });
}
