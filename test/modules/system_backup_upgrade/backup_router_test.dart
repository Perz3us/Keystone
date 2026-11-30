import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_facts.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_router.dart';
import 'package:keystone/modules/system_backup_upgrade/readiness.dart';

import 'support.dart';

final Uint8List _gz = Uint8List.fromList(
  GZipCodec().encode(utf8.encode('config system')),
);

BackupRouter _router(FakeUbus ubus) =>
    BackupRouter(ubus, clock: () => DateTime.utc(2026, 1, 2));

BackupWriter _writer(
  FakeUbus ubus, {
  bool reviewer = false,
  WriteQueue? queue,
}) => BackupWriter(
  null,
  DemoSource(load: _demo),
  queue ?? WriteQueue(),
  reviewer,
  ubus: ubus,
);

Future<String> _demo(String path) => File(path).readAsString();

void main() {
  group('decode', () {
    test('base64, hex and junk', () {
      expect(decodeOutput('AAEC\n/w==\r\n'), [0, 1, 2, 255]);
      expect(decodeOutput('00ff10'), [0, 255, 16]);
      expect(decodeOutput('00 ff\n10'), [0, 255, 16]);
      expect(decodeOutput('***'), isNull);
      expect(decodeOutput(''), isNull);
      expect(decodeOutput(null), isNull);
    });
  });

  group('backup', () {
    test('sysupgrade -b file wins and is removed', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.exec' && p['command'] == '/sbin/sysupgrade') {
          return execOk();
        }
        if (name == 'file.read') return {'data': base64Encode(_gz)};
        if (name == 'file.remove') return <String, Object?>{};
        return null;
      });
      expect(await _router(ubus).makeBackup('h'), _gz);
      expect(ubus.execs.first.args, ['-b', '/tmp/app_backup.tar.gz']);
      expect(ubus.log[1].params, {
        'path': '/tmp/app_backup.tar.gz',
        'base64': true,
      });
      await Future<void>.delayed(Duration.zero);
      expect(ubus.names.last, 'file.remove');
    });

    test('falls through shell, stream, rejects non archives', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.read') {
          return {
            'data': base64Encode([1, 2, 3]),
          };
        }
        if (name == 'file.exec') {
          final script = Call(name, p, null).script;
          if (script.startsWith('out=')) return execOk(base64Encode(_gz));
          return execFail();
        }
        return null;
      });
      expect(await _router(ubus).makeBackup('h'), _gz);
      expect(
        ubus.execs[1].script,
        startsWith('sysupgrade -b /tmp/app_backup.tar.gz'),
      );
      expect(
        ubus.execs[1].script,
        contains('tar -czf /tmp/app_backup.tar.gz -C / etc/config'),
      );
    });

    test('uci export then uci get json', () async {
      final export = FakeUbus((name, p) {
        if (name == 'file.exec' && p['command'] == '/sbin/uci') {
          return execOk('package system\n');
        }
        return null;
      });
      expect(
        utf8.decode((await _router(export).makeBackup('h'))!),
        'package system',
      );

      final json = FakeUbus((name, p) {
        if (name == 'uci.get' && p['config'] == 'network') {
          return {
            'values': {
              'lan': {'.type': 'interface'},
            },
          };
        }
        if (name == 'uci.get') return CoreError.notFound();
        return null;
      });
      final bytes = await _router(json).makeBackup(null);
      final decoded = jsonDecode(utf8.decode(bytes!)) as Map;
      expect(decoded['type'], 'openwrt_uci_backup');
      expect(decoded['router'], 'unknown');
      expect(decoded['timestamp'], '2026-01-02T00:00:00.000Z');
      expect((decoded['configs'] as Map).keys, ['network']);
      expect(json.log.where((c) => c.name == 'uci.get').length, 8);

      expect(await _router(FakeUbus()).makeBackup('h'), isNull);
    });

    test('demo bytes', () {
      final b = demoBackup();
      expect(b.length, 512);
      expect(b[3], 21);
      expect(b[40], (40 * 7) % 256);
    });
  });

  group('send', () {
    test('24 000 char pieces with append', () async {
      final ubus = FakeUbus((name, p) => <String, Object?>{});
      final bytes = Uint8List(40000);
      final seen = <double>[];
      await _router(ubus).send('/tmp/x', bytes, progress: seen.add);
      final writes = ubus.log.where((c) => c.name == 'file.write').toList();
      expect(writes.length, 3);
      expect((writes[0].params['data'] as String).length, 24000);
      expect(writes[0].params.containsKey('append'), isFalse);
      expect(writes[1].params['append'], isTrue);
      expect(writes.every((w) => w.params['base64'] == true), isTrue);
      expect(base64Decode(writes.map((w) => w.params['data']).join()), bytes);
      expect(seen.last, 1.0);
      expect(ubus.names.first, 'file.remove');
    });

    test('echo fallback on refusal', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.write') return CoreError.denied();
        if (name == 'file.exec') return execOk();
        return <String, Object?>{};
      });
      await _router(ubus).send('/tmp/x', Uint8List(9000));
      final scripts = [for (final c in ubus.execs) c.script];
      expect(scripts.first, 'rm -f /tmp/x.b64 /tmp/x');
      final echoes = scripts.where((s) => s.startsWith('echo -n')).toList();
      expect(echoes.length, 2);
      expect(echoes.first, endsWith('>> /tmp/x.b64'));
      expect(scripts.last, startsWith('base64 -d /tmp/x.b64 > /tmp/x'));
    });

    test('a transport error is not a refusal', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.write') return CoreError.timeout();
        return <String, Object?>{};
      });
      await expectLater(
        _router(ubus).send('/tmp/x', Uint8List(10)),
        throwsA(isA<CoreError>()),
      );
      expect(ubus.execs, isEmpty);
    });
  });

  group('restore', () {
    test('order and success rule', () async {
      final ubus = FakeUbus((name, p) {
        if (p['command'] == '/bin/tar') return execOk();
        return execFail();
      });
      expect(await _router(ubus).restore(), isTrue);
      expect(
        [
          for (final c in ubus.execs) [c.command, ...c.args],
        ],
        [
          ['/sbin/sysupgrade', '--restore-backup', backupPath],
          ['/sbin/sysupgrade', '-r', backupPath],
          ['/bin/tar', '-xzf', backupPath, '-C', '/'],
          ['/bin/sh', '-c', contains('reload_config')],
        ],
      );
      expect(await _router(FakeUbus()).restore(), isFalse);
    });
  });

  group('conf', () {
    test('file write then heredoc with quotes', () async {
      final ok = FakeUbus((name, p) => <String, Object?>{});
      expect(await _router(ok).writeConf('/etc/a'), isTrue);
      expect(ok.log.single.params, {'path': confPath, 'data': '/etc/a\n'});

      final old = FakeUbus((name, p) {
        if (name == 'file.write') return CoreError.methodMissing();
        return execOk();
      });
      expect(await _router(old).writeConf("/etc/it's"), isTrue);
      expect(
        old.execs.single.script,
        "cat << 'EOF' > /etc/sysupgrade.conf\n/etc/it's\nEOF",
      );
    });

    test('keep list and conf text', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.exec' && p['command'] == '/sbin/sysupgrade') {
          return execOk('');
        }
        if (name == 'file.exec' && p['command'] == '/bin/sh') {
          return execOk('/etc/config/a\n');
        }
        if (name == 'file.exec' && p['command'] == '/bin/cat') {
          return execOk('/etc/x');
        }
        return CoreError.denied();
      });
      final r = _router(ubus);
      expect(await r.keepList(), '/etc/config/a');
      expect(ubus.execs[1].script, 'sysupgrade -l');
      expect(await r.confText(), '/etc/x');
    });
  });

  group('image check', () {
    test('validate_firmware_image', () async {
      final good = FakeUbus((name, p) => {'valid': true});
      expect(
        (await _router(good).checkImage(force: false)).status,
        ImageStatus.passed,
      );
      final bad = FakeUbus((name, p) => {'valid': false, 'forceable': true});
      final r = await _router(bad).checkImage(force: true);
      expect(r.status, ImageStatus.failed);
      expect(r.forceApplied, isTrue);
      final hard = FakeUbus((name, p) => {'valid': false, 'forceable': false});
      expect(
        (await _router(hard).checkImage(force: true)).forceApplied,
        isFalse,
      );
    });

    test('sysupgrade --test then -T', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.exec' && (p['params'] as List).first == '-T') {
          return execOk('', 'Image check failed');
        }
        if (name == 'file.exec') return CoreError.denied();
        return CoreError.methodMissing();
      });
      final r = await _router(ubus).checkImage(force: false);
      expect(r.status, ImageStatus.passed);
      expect(r.output, 'Image check failed');
      expect([for (final c in ubus.execs) c.args.first], ['--test', '-T']);

      final fail = FakeUbus(
        (name, p) => name == 'file.exec' ? execFail(3) : null,
      );
      final f = await _router(fail).checkImage(force: true);
      expect(f.status, ImageStatus.failed);
      expect(f.output, 'sysupgrade test failed (code 3)');
      expect(f.forceApplied, isTrue);

      final none = FakeUbus((name, p) => CoreError.denied());
      final n = await _router(none).checkImage(force: false);
      expect(n.status, ImageStatus.inconclusive);
      expect(n.output, 'Image validation could not be executed on router');
    });

    test('no session is inconclusive', () async {
      final w = BackupWriter(
        null,
        DemoSource(load: _demo),
        WriteQueue(),
        false,
      );
      final r = await w.checkImage(force: false);
      expect(r.output, 'Router connection unavailable');
    });
  });

  group('flash', () {
    test('args', () async {
      final ubus = FakeUbus((name, p) => execOk());
      expect(await _router(ubus).flash(keep: true, force: true), isTrue);
      expect(ubus.execs.single.args, ['--force', '-k', firmwarePath]);
      final clean = FakeUbus((name, p) => execOk());
      await _router(clean).flash(keep: false, force: false);
      expect(clean.execs.single.args, ['-n', firmwarePath]);
    });

    test('rpc-sys fallback and dropped link', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.exec') return execFail();
        if (name == 'rpc-sys.upgrade_start') return <String, Object?>{};
        return null;
      });
      expect(await _router(ubus).flash(keep: true, force: false), isTrue);
      expect(ubus.log.last.params, {'keep': true});

      final dropped = FakeUbus((name, p) => CoreError.unreachable());
      expect(await _router(dropped).flash(keep: true, force: false), isTrue);
      expect(dropped.log.length, 1);

      final shell = FakeUbus((name, p) {
        if (name == 'file.exec' && p['command'] == '/bin/sh') return execOk();
        if (name == 'file.exec') return execFail();
        return CoreError.methodMissing();
      });
      expect(await _router(shell).flash(keep: false, force: true), isTrue);
      expect(
        shell.execs.last.script,
        '/sbin/sysupgrade --force -n $firmwarePath',
      );

      final no = FakeUbus(
        (name, p) => name == 'file.exec' ? execFail() : CoreError.denied(),
      );
      expect(await _router(no).flash(keep: true, force: false), isFalse);
    });
  });

  group('firstboot and reboot', () {
    test('args, shell retry and dropped link', () async {
      final ubus = FakeUbus((name, p) => execOk());
      final w = _writer(ubus);
      expect(await w.factoryReset(), isTrue);
      expect(ubus.execs.single.command, '/sbin/firstboot');
      expect(ubus.execs.single.args, ['-r', '-y']);
      expect(await w.reboot(), isTrue);
      expect(ubus.execs.last.command, '/sbin/reboot');
      expect(ubus.execs.last.args, isEmpty);

      final retry = FakeUbus(
        (name, p) => p['command'] == '/bin/sh' ? execOk() : execFail(),
      );
      expect(
        await _router(retry).command('/sbin/firstboot', ['-r', '-y']),
        isTrue,
      );
      expect(retry.execs.last.script, '/sbin/firstboot -r -y');

      final drop = FakeUbus((name, p) => CoreError.sessionLost());
      expect(await _router(drop).command('/sbin/reboot', []), isTrue);
      expect(await _router(FakeUbus()).command('/sbin/reboot', []), isFalse);
    });
  });

  group('partition', () {
    test('stops at the expected size and reports progress', () async {
      final piece = base64Encode(Uint8List(32768));
      final ubus = FakeUbus((name, p) => execOk(piece));
      final seen = <int>[];
      final bytes = await _router(
        ubus,
      ).readPartition(const Partition('mtd2', 'x', 65536), progress: seen.add);
      expect(bytes!.length, 65536);
      expect(seen, [32768, 65536]);
      expect(
        ubus.execs.first.script,
        startsWith('dd if="/dev/mtdblock2" bs=2048 skip=0 count=16'),
      );
      expect(ubus.execs[1].script, contains('skip=16 count=16'));
      expect(ubus.execs.first.script, contains("hexdump -v -e '1/1 \"%02x\"'"));
    });

    test('short piece ends, two empties end, then the next device', () async {
      final short = FakeUbus((name, p) => execOk(base64Encode(Uint8List(100))));
      expect(
        (await _router(
          short,
        ).readPartition(const Partition('mtd0', 'a', null)))!.length,
        100,
      );
      expect(short.execs.length, 1);

      final ubus = FakeUbus((name, p) {
        final script = Call(name, p, null).script;
        if (script.contains('/dev/mtd1"')) {
          return execOk(base64Encode(Uint8List(10)));
        }
        return execOk('');
      });
      final bytes = await _router(
        ubus,
      ).readPartition(const Partition('mtd1', 'a', null));
      expect(bytes!.length, 10);
      expect(ubus.execs.where((c) => c.script.contains('mtdblock1')).length, 2);
    });

    test('copy to tmp when nothing reads', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.read') {
          return {
            'data': base64Encode([7, 7]),
          };
        }
        if (name == 'file.exec') return execOk('');
        return <String, Object?>{};
      });
      final bytes = await _router(
        ubus,
      ).readPartition(const Partition('mtd3', 'a', 2));
      expect(bytes, [7, 7]);
      expect(
        ubus.log.firstWhere((c) => c.name == 'file.read').params['path'],
        '/tmp/mtd3.bin',
      );
    });

    test('read file fallbacks', () async {
      final ubus = FakeUbus((name, p) {
        if (name == 'file.read') return CoreError.denied();
        final c = Call(name, p, null);
        if (c.command == '/usr/bin/base64') return execFail();
        if (c.script.startsWith('wc -c')) return execFail();
        if (c.script.startsWith('hexdump')) return execOk('0a0b');
        return execFail();
      });
      expect(await _router(ubus).readBytes('/tmp/f'), [10, 11]);
    });
  });

  group('writer', () {
    test('writes go through the queue one at a time', () async {
      final order = <String>[];
      final ubus = FakeUbus((name, p) {
        order.add('${p['command'] ?? name}');
        return execOk();
      });
      final w = _writer(ubus);
      await Future.wait([
        w.flash(keep: true, force: false),
        w.reboot(),
        w.restore(),
      ]);
      expect(order.take(2), ['/sbin/sysupgrade', '/sbin/reboot']);
      expect(order[2], '/sbin/sysupgrade');
    });

    test('a closed queue refuses writes', () async {
      final q = WriteQueue()..close();
      final ubus = FakeUbus((name, p) => execOk());
      await expectLater(
        _writer(ubus, queue: q).reboot(),
        throwsA(isA<CoreError>()),
      );
      expect(ubus.log, isEmpty);
    });

    test('reviewer mode sends nothing', () async {
      final ubus = FakeUbus((name, p) => execOk());
      final w = _writer(ubus, reviewer: true);
      expect(await w.backup('h'), demoBackup());
      expect((await w.keepAndConf()).$1, contains('/etc/passwd'));
      expect(await w.saveConf('x'), isTrue);
      await w.send('/tmp/x', Uint8List(4));
      expect(await w.restore(), isTrue);
      expect((await w.checkImage(force: false)).status, ImageStatus.passed);
      expect(await w.flash(keep: true, force: false), isTrue);
      expect(await w.factoryReset(), isTrue);
      expect(await w.reboot(), isTrue);
      expect(await w.readPartition(const Partition('mtd0', 'a', 1)), isNotNull);
      final facts = await w.facts();
      expect(facts!.model, 'Demo Router');
      expect(facts.partitions.map((p) => p.name), ['Bootloader', 'firmware']);
      expect(facts.tmpFree, 128 * mib);
      expect(ubus.log, isEmpty);
    });

    test('demo module is named backup', () async {
      final reply = await DemoSource(load: _demo).module('backup');
      expect(reply.data?.id, ModuleId.backup);
    });
  });
}
