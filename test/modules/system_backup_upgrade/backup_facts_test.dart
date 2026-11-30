import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/modules/system_backup_upgrade/backup_facts.dart';

import 'support.dart';

final _at = DateTime(2026, 1, 1);

const _board = {
  'model': 'Demo Router',
  'board_name': 'demo,router',
  'release': {
    'distribution': 'OpenWrt',
    'version': '23.05.3',
    'target': 'ramips/mt7621',
    'description': 'OpenWrt 23.05.3 r1',
  },
};

void main() {
  test('board and info parse', () {
    final f = factsFrom(
      readAt: _at,
      board: _board,
      info: {
        'tmp': {'total': 2048, 'free': 1024, 'avail': 512},
      },
    );
    expect(f.model, 'Demo Router');
    expect(f.board, 'demo,router');
    expect(f.boardVerified, isTrue);
    expect(f.version, '23.05.3');
    expect(f.target, 'ramips/mt7621');
    expect(f.firmware, 'OpenWrt 23.05.3 r1');
    expect(f.family, Family.openwrt);
    expect(f.flavor, 'OpenWrt');
    expect(f.tmpFree, 512 * 1024);
    expect(f.tmpTotal, 2048 * 1024);
    expect(
      factsFrom(
        readAt: _at,
        info: {
          'tmp': {'free': 4},
        },
      ).tmpFree,
      4096,
    );
  });

  test('firmware line fallbacks', () {
    expect(BackupFacts(readAt: _at).firmware, 'OpenWrt Linux');
    expect(
      BackupFacts(
        readAt: _at,
        release: const {'DISTRIB_RELEASE': '1'},
      ).firmware,
      'OpenWrt 1',
    );
    expect(
      BackupFacts(
        readAt: _at,
        release: const {'DISTRIB_RELEASE': '1', 'DISTRIB_ID': 'X'},
      ).firmware,
      'X 1',
    );
  });

  test('openwrt_release quotes', () {
    expect(
      parseRelease(
        "DISTRIB_ID='OpenWrt'\nDISTRIB_RELEASE=\"21.02.0\"\n"
        'DISTRIB_TARGET=ath79/generic\nbad\n',
      ),
      {
        'DISTRIB_ID': 'OpenWrt',
        'DISTRIB_RELEASE': '21.02.0',
        'DISTRIB_TARGET': 'ath79/generic',
      },
    );
  });

  test('df and mtd', () {
    expect(
      parseDf(
        'Filesystem 1K-blocks Used Available Use% Mounted\n'
        'tmpfs 61000 100 60900 0% /tmp\n',
      ),
      (61000, 60900),
    );
    expect(parseDf(''), (null, null));
    final parts = parseMtd(
      'dev:    size   erasesize  name\n'
      'mtd0: 00030000 00010000 "u-boot"\n'
      'mtd1: 00f80000 00010000 "firmware"\n'
      'mtd2: zz\n',
    );
    expect(parts.map((p) => p.device), ['mtd0', 'mtd1', 'mtd2']);
    expect(parts[0].label, 'u-boot (mtd0, 192 KB)');
    expect(parts[1].size, 0xf80000);
    expect(parts[1].label, 'firmware (mtd1, 15.5 MB)');
    expect(parts[2].name, 'mtd2');
    expect(parts[2].label, 'mtd2 (mtd2)');
    expect(parts[0].path, '/dev/mtd0');
  });

  test('family from board', () {
    Family of(String dist, [String desc = '']) =>
        familyFromRelease({'DISTRIB_ID': dist, 'DISTRIB_DESCRIPTION': desc}).$1;
    expect(of('ImmortalWrt'), Family.immortalwrt);
    expect(of('glinet'), Family.glinet);
    expect(of('x', 'GL.iNet 4.x'), Family.glinet);
    expect(of('Gargoyle'), Family.gargoyle);
    expect(of('LEDE'), Family.lede);
    expect(of('OpenWrt'), Family.openwrt);
    expect(of('Something'), Family.unknown);
    expect(
      familyFromRelease({'DISTRIB_ID': 'gl', 'DISTRIB_RELEASE': '4.1'}).$2,
      'GL.iNet Firmware (4.1)',
    );
  });

  test('reader uses four calls when everything answers', () async {
    final ubus = FakeUbus(
      (name, p) => switch (name) {
        'system.board' => _board,
        'system.info' => {
          'tmp': {'avail': 100},
        },
        'file.read' when p['path'] == '/proc/mtd' => {
          'data': 'mtd0: 00010000 00010000 "a"',
        },
        'file.stat' => <String, Object?>{},
        _ => null,
      },
    );
    final f = await FactsReader(ubus, clock: () => _at).read();
    expect(ubus.log.length, 4);
    expect(f.partitions.single.name, 'a');
    expect(f.sysupgrade, isTrue);
    expect(f.partial, isNull);
    expect(f.readAt, _at);
  });

  test('reader fallbacks, files family and partial flag', () async {
    final ubus = FakeUbus((name, p) {
      final path = p['path'];
      if (name == 'system.board' || name == 'system.info') {
        return CoreError.denied();
      }
      if (name == 'file.read') {
        return switch (path) {
          '/tmp/sysinfo/model' => {'data': 'Old Box\n'},
          '/tmp/sysinfo/board_name' => {'data': 'old,box'},
          '/etc/openwrt_release' => {
            'data': "DISTRIB_ID='Weird'\nDISTRIB_RELEASE='19.07.10'\n",
          },
          '/etc/glversion' => {'data': ' 3.2 \n'},
          _ => CoreError.notFound(),
        };
      }
      if (name == 'file.exec') {
        final args = p['params'] as List;
        if (p['command'] == '/bin/cat') {
          return execOk('mtd0: 00001000 00001000 "x"');
        }
        if (args.length > 1 && '${args[1]}'.startsWith('df')) {
          return execOk('tmpfs 2000 0 1000 0% /tmp');
        }
        return CoreError.denied();
      }
      return CoreError.notFound();
    });
    final f = await FactsReader(ubus, clock: () => _at).read();
    expect(f.model, 'Old Box');
    expect(f.board, 'old,box');
    expect(f.boardVerified, isFalse);
    expect(f.version, '19.07.10');
    expect(f.family, Family.glinet);
    expect(f.familyLabel, 'GL.iNet Firmware (3.2)');
    expect(f.tmpFree, 1000 * 1024);
    expect(f.tmpTotal, 2000 * 1024);
    expect(f.partitions.single.device, 'mtd0');
    expect(f.sysupgrade, isNull);
    expect(f.partial, isNotNull);
  });

  test('sysupgrade likely on known distributions', () async {
    final ubus = FakeUbus(
      (name, p) => switch (name) {
        'system.board' => _board,
        'file.exec' => CoreError.denied(),
        _ => CoreError.notFound(),
      },
    );
    expect((await FactsReader(ubus).read()).sysupgrade, isTrue);
  });

  test('demo facts parse', () {
    final f = demoFacts({
      'board': _board,
      'info': {
        'tmp': {'avail': 10},
      },
      'mtd': 'mtd0: 00010000 00010000 "u-boot"',
    }, _at);
    expect(f.model, 'Demo Router');
    expect(f.partitions.single.name, 'u-boot');
  });
}
