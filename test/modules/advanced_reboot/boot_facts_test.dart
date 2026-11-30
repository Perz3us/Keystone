// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/advanced_reboot/boot_facts.dart';
import 'package:keystone/modules/advanced_reboot/boot_runner.dart';

import 'fake_ubus.dart';

const _mtd =
    'dev:    size   erasesize  name\n'
    'mtd0: 00030000 00010000 "u-boot"\n'
    'mtd5: 02800000 00020000 "rootfs"\n'
    'mtd6: 02800000 00020000 "alt_rootfs"\n'
    'garbage line\n'
    'mtd7: zz 00020000 "bad"\n';

Future<BootFacts> _read(Map<String, Object?> replies) =>
    BootReader(FakeUbus(table(replies))).read();

void main() {
  group('board', () {
    test('reads board_name, model, release and target', () async {
      final f = await _read({
        'system board': {
          'board_name': 'linksys,ea8300',
          'model': 'Linksys EA8300',
          'release': {'description': 'OpenWrt 23.05', 'target': 'ipq40xx'},
        },
      });
      expect(f.board, 'linksys,ea8300');
      expect(f.model, 'Linksys EA8300');
      expect(f.release, 'OpenWrt 23.05');
      expect(f.target, 'ipq40xx');
    });

    test('boardname and release.version as fallbacks', () async {
      final f = await _read({
        'system board': {
          'boardname': 'a,b',
          'model': 'M',
          'release': {'version': '19.07'},
        },
      });
      expect(f.board, 'a,b');
      expect(f.release, '19.07');
    });

    test('generic or empty board and empty model come from sysinfo', () async {
      final f = await _read({
        'system board': {'board_name': 'Generic-x86'},
        'read /tmp/sysinfo/board_name': data(' pc,engines \n'),
        'read /tmp/sysinfo/model': data('APU2\n'),
      });
      expect(f.board, 'pc,engines');
      expect(f.model, 'APU2');
    });

    test('board error with no name fails the read', () async {
      expect(
        () => _read({'system board': CoreError.denied()}),
        throwsA(isA<CoreError>()),
      );
    });

    test('board error with a sysinfo name still reads', () async {
      final f = await _read({
        'system board': CoreError.denied(),
        'read /tmp/sysinfo/board_name': data('x,y'),
      });
      expect(f.board, 'x,y');
    });
  });

  group('/proc/mtd', () {
    test('parses hex sizes and skips odd lines', () {
      final parts = parseMtd(_mtd);
      expect(parts.map((p) => p.name), ['u-boot', 'rootfs', 'alt_rootfs']);
      expect(parts[1].device, 'mtd5');
      expect(parts[1].size, 0x2800000);
      expect(parts[1].erase, 0x20000);
    });

    test('falls back to cat when file read is refused or empty', () async {
      final ubus = FakeUbus(
        table({
          'system board': {'board_name': 'a'},
          'read /proc/mtd': data('  '),
          'exec /bin/cat /proc/mtd': out(_mtd),
        }),
      );
      final f = await BootReader(ubus).read();
      expect(f.parts, hasLength(3));
      expect(ubus.calls, contains('exec /bin/cat /proc/mtd'));
    });
  });

  group('environment', () {
    test('one whole fw_printenv call', () async {
      final ubus = FakeUbus(
        table({
          'system board': {'board_name': 'a'},
          'stat /usr/sbin/fw_printenv': {},
          'exec /usr/sbin/fw_printenv': out(
            'bootdelay=3\nboot_part=1\nboot_part_ready=3\nactive= \n',
          ),
        }),
      );
      final f = await BootReader(ubus).read();
      expect(f.printenv, isTrue);
      expect(f.env, {'boot_part': '1', 'boot_part_ready': '3'});
      expect(ubus.calls.where((c) => c.contains('fw_printenv -n')), isEmpty);
    });

    test('any reply counts as present, even a failing code', () async {
      final f = await _read({
        'system board': {'board_name': 'a'},
        'stat /usr/sbin/fw_printenv': {},
        'exec /usr/sbin/fw_printenv': {'code': 1, 'stderr': 'no env'},
      });
      expect(f.printenv, isTrue);
      expect(f.env, isEmpty);
    });

    test('per-variable fallback when the whole call has no answer', () async {
      final f = await _read({
        'system board': {'board_name': 'a'},
        'stat /sbin/fw_printenv': {},
        'exec /sbin/fw_printenv -n boot_part': out('2\n'),
        'exec /sbin/fw_printenv -n boot_part_ready': out(
          '## Error: "boot_part_ready" not found\n',
          1,
        ),
        'exec /sbin/fw_printenv -n DualImageFlag': out(''),
      });
      expect(f.printenv, isTrue);
      expect(f.env, {'boot_part': '2'});
    });

    test('no fw_printenv anywhere', () async {
      final f = await _read({
        'system board': {'board_name': 'a'},
      });
      expect(f.printenv, isFalse);
      expect(f.setenv, isNull);
    });

    test('printenv path order prefers /usr/sbin', () async {
      final ubus = FakeUbus(
        table({
          'system board': {'board_name': 'a'},
          'stat /usr/sbin/fw_printenv': {},
          'stat /sbin/fw_printenv': {},
          'exec /usr/sbin/fw_printenv': out(''),
        }),
      );
      await BootReader(ubus).read();
      expect(ubus.calls, isNot(contains('stat /sbin/fw_printenv')));
    });

    test('setenv path order and command -v fallback', () async {
      expect(
        (await _read({
          'system board': {'board_name': 'a'},
          'stat /sbin/fw_setenv': {},
        })).setenv,
        '/sbin/fw_setenv',
      );
      expect(
        (await _read({
          'system board': {'board_name': 'a'},
          'exec /bin/sh -c command -v fw_setenv': out('/opt/bin/fw_setenv\n'),
        })).setenv,
        '/opt/bin/fw_setenv',
      );
      expect(
        (await _read({
          'system board': {'board_name': 'a'},
          'exec /bin/sh -c command -v fw_setenv': out(''),
        })).setenv,
        isNull,
      );
    });
  });

  group('slots', () {
    test('first present key decides', () {
      expect(slotsFromEnv({'boot_part': '2', 'active': '0'}), ('2', '1'));
      expect(slotsFromEnv({'DualImageFlag': '0'}), ('0', '1'));
      expect(slotsFromEnv({'active': '1'}), ('1', '0'));
      expect(slotsFromEnv({'boot_bank': '0'}), ('0', '1'));
      expect(slotsFromEnv({}), (null, null));
    });

    test('a present key with an odd value stops the chain', () {
      expect(slotsFromEnv({'boot_part': '7', 'active': '0'}), (null, null));
    });

    test('obtain_device_info fills empty slots and the other OS', () async {
      final f = await _read({
        'system board': {'board_name': 'a'},
        'luci.advanced-reboot obtain_device_info': {
          'device': {'partition_active': 1},
          'partitions': [
            {'number': 1, 'label': 'OpenWrt 22.03'},
            {'number': 2, 'label': 'PRETTY_NAME="OpenWrt 21.02.7"'},
          ],
        },
      });
      expect(f.active, '1');
      expect(f.other, '2');
      expect(f.otherOs, 'OpenWrt 21.02.7');
    });

    test('env slots win over obtain_device_info', () async {
      final f = await _read({
        'system board': {'board_name': 'a'},
        'stat /usr/sbin/fw_printenv': {},
        'exec /usr/sbin/fw_printenv': out('boot_part=2\n'),
        'luci.advanced-reboot obtain_device_info': {
          'device': {'partition_active': 2},
          'partitions': [
            {'number': 1, 'os': 'Stock 1.2'},
          ],
        },
      });
      expect(f.active, '2');
      expect(f.other, '1');
      expect(f.otherOs, 'Stock 1.2');
    });
  });

  group('OS name', () {
    test('each rule', () {
      expect(
        osName('NAME=x\nPRETTY_NAME="OpenWrt 23.05.3"'),
        'OpenWrt 23.05.3',
      );
      expect(osName("DISTRIB_DESCRIPTION='OpenWrt 19.07'"), 'OpenWrt 19.07');
      expect(osName('NAME="OpenWrt"\nVERSION="22.03.5"'), 'OpenWrt 22.03.5');
      expect(osName('NAME=Foo'), 'Foo');
      expect(osName('1.0.2.101\n'), 'Stock Firmware v1.0.2.101');
      expect(
        osName('# c\nbuilt on openwrt 18.06-rc1 today'),
        'openwrt 18.06-rc1',
      );
      expect(osName('x=1\nLinksys STOCK image: v2'), 'Linksys STOCK image: v2');
      expect(osName('a=b\nMy Build'), 'My Build');
      expect(osName('a=b\nc: d\n# x'), isNull);
      expect(osName(''), isNull);
    });
  });

  group('other firmware from the partition', () {
    final parts = parseMtd(_mtd);

    test('inactive rootfs per active slot', () {
      expect(inactiveRootfs(parts, '1')?.name, 'alt_rootfs');
      expect(inactiveRootfs(parts, '2')?.name, 'rootfs');
      expect(inactiveRootfs(parts, '0')?.name, 'alt_rootfs');
      expect(inactiveRootfs(parts, null), isNull);
      final plain = parseMtd(
        'mtd1: 1 1 "firmware_a"\nmtd2: 1 1 "firmware_b"\n',
      );
      expect(inactiveRootfs(plain, '1')?.name, 'firmware_b');
      expect(inactiveRootfs(plain, '2')?.name, 'firmware_a');
      expect(inactiveRootfs(plain.take(1).toList(), '1'), isNull);
    });

    test('mount script with a numeric mtd', () {
      final s = mountScript(parts[2]);
      expect(
        s,
        startsWith(
          'umount /tmp/.yala_alt_os 2>/dev/null ; '
          'rmdir /tmp/.yala_alt_os 2>/dev/null ; '
          'mkdir -p /tmp/.keystone_alt_os ; (mount -o ro /dev/mtdblock6 ',
        ),
      );
      expect(
        RegExp('yala').allMatches(s).length,
        2,
        reason: 'the old dir is only cleaned up, never mounted',
      );
      expect(s, contains('ubiattach -m 6 -d 1'));
      expect(s, endsWith('rmdir /tmp/.keystone_alt_os 2>/dev/null'));
    });

    test('mount script without a numeric mtd skips UBI', () {
      final s = mountScript(const MtdPart('mtdx', 1, 1, 'rootfs'));
      expect(
        s,
        contains(
          '(mount -o ro /dev/mtdx /tmp/.keystone_alt_os 2>/dev/null || false)',
        ),
      );
      expect(s, isNot(contains('ubiattach')));
    });

    test('release files first, then the mount script', () async {
      final facts = BootFacts(parts: parts, active: '1');
      final first = FakeUbus(
        table({'read /alt/etc/os-release': data('PRETTY_NAME="OpenWrt 21"')}),
      );
      expect(await BootReader(first).otherOsFromPartition(facts), 'OpenWrt 21');
      expect(first.calls.where((c) => c.startsWith('exec')), isEmpty);

      final ubus = FakeUbus((o, m, p) {
        if (m == 'exec') return out('PRETTY_NAME="OpenWrt 22"');
        return null;
      });
      expect(await BootReader(ubus).otherOsFromPartition(facts), 'OpenWrt 22');
      expect(ubus.calls.last, 'exec /bin/sh -c ${mountScript(parts[2])}');
    });

    Map<String, Object?> router({String? os}) => {
      'system board': {'board_name': 'a'},
      'read /proc/mtd': data(_mtd),
      'stat /usr/sbin/fw_printenv': {},
      'exec /usr/sbin/fw_printenv': out('boot_part=1\nboot_part_ready=1\n'),
      'stat /usr/sbin/fw_setenv': {},
      if (os != null)
        'luci.advanced-reboot obtain_device_info': {
          'partitions': [
            {'number': 2, 'label': os},
          ],
        },
    };

    Future<FakeUbus> detect(Map<String, Object?> replies) async {
      final ubus = FakeUbus(table(replies));
      await BootWriter(queue: WriteQueue(), ubus: ubus).detect();
      return ubus;
    }

    test(
      'mount runs when switching is offered and the OS is unknown',
      () async {
        final ubus = await detect(router());
        expect(
          ubus.calls.where((c) => c.startsWith('exec /bin/sh -c umount')),
          hasLength(1),
        );
      },
    );

    test('mount is not sent when the OS is known', () async {
      final ubus = await detect(router(os: 'OpenWrt 21.02'));
      expect(ubus.calls.where((c) => c.contains('mkdir')), isEmpty);
    });

    test('mount is not sent when switching is unsupported', () async {
      final replies = router()..remove('stat /usr/sbin/fw_setenv');
      final ubus = await detect(replies);
      expect(ubus.calls.where((c) => c.contains('mkdir')), isEmpty);
    });
  });
}
