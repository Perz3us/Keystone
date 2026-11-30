// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/advanced_reboot/boot_facts.dart';
import 'package:keystone/modules/advanced_reboot/boot_options.dart';

List<MtdPart> _parts(List<String> names) => [
  for (var i = 0; i < names.length; i++) MtdPart('mtd$i', 1, 1, names[i]),
];

BootOptions _decide(
  Map<String, String> env, {
  List<String> names = const ['kernel', 'alt_kernel'],
  String board = 'some,router',
  String model = '',
  String target = '',
  bool printenv = true,
  String? setenv = '/usr/sbin/fw_setenv',
}) => BootOptions.decide(
  BootFacts(
    board: board,
    model: model,
    target: target,
    parts: _parts(names),
    env: env,
    printenv: printenv,
    setenv: setenv,
  ),
);

void main() {
  test('every dual-layout pair, and a single layout', () {
    const pairs = [
      ['kernel', 'alt_kernel'],
      ['kernel1', 'kernel2'],
      ['kernel', 'kernel2'],
      ['kernel_0', 'kernel_1'],
      ['pri_kernel', 'alt_kernel'],
      ['rootfs', 'alt_rootfs'],
      ['rootfs1', 'rootfs2'],
      ['rootfs', 'rootfs2'],
      ['rootfs_0', 'rootfs_1'],
      ['pri_rootfs', 'alt_rootfs'],
      ['image0', 'image1'],
      ['firmware', 'firmware2'],
      ['firmware1', 'firmware2'],
      ['Linux', 'linux2'],
    ];
    for (final pair in pairs) {
      expect(dualLayout(pair), isTrue, reason: '$pair');
    }
    expect(dualLayout(['kernel', 'rootfs', 'u-boot']), isFalse);
  });

  test('UBI layout', () {
    expect(ubiLayout(['ubi']), isTrue);
    expect(ubiLayout(['my_rootfs_0', 'x_kernel_1']), isTrue);
    expect(ubiLayout(['rootfs_0']), isFalse);
    expect(ubiLayout(['kernel', 'rootfs']), isFalse);
  });

  group('mechanisms', () {
    test('boot_part + ready, ready value 3 kept', () {
      final o = _decide({'boot_part': '1', 'boot_part_ready': '3'});
      expect(o.mechanism, Mechanism.bootPartReady);
      expect(o.target, '2');
      expect(o.commands, [
        ['boot_part', '2'],
        ['boot_part_ready', '3'],
      ]);
      expect(o.setenv, '/usr/sbin/fw_setenv');
    });

    test('boot_part + ready sets ready to the target otherwise', () {
      final o = _decide({'boot_part': '2', 'boot_part_ready': '0'});
      expect(o.commands.last, ['boot_part_ready', '1']);
    });

    test('plain boot_part when ready is missing', () {
      final o = _decide({'boot_part': '2'});
      expect(o.mechanism, Mechanism.bootPart);
      expect(o.commands, [
        ['boot_part', '1'],
      ]);
    });

    test('odd boot_part falls through to DualImageFlag', () {
      final o = _decide({'boot_part': '5', 'DualImageFlag': '1'});
      expect(o.mechanism, Mechanism.dualImageFlag);
      expect(o.target, '0');
    });

    test('UBI writes the variable it read', () {
      final both = _decide({'active': '0', 'boot_bank': '1'});
      expect(both.mechanism, Mechanism.ubi);
      expect(both.commands, [
        ['active', '1'],
      ]);
      expect(both.undo, [
        ['active', '0'],
      ]);
      final active = _decide({'active': '1'});
      expect(active.commands, [
        ['active', '0'],
      ]);
      final bank = _decide({'boot_bank': '0'});
      expect(bank.commands, [
        ['boot_bank', '1'],
      ]);
    });

    test('rejects unknown values', () {
      expect(_decide({'active': '2'}).canSwitch, isFalse);
      expect(_decide({}).canSwitch, isFalse);
    });
  });

  group('preconditions', () {
    test('no dual layout', () {
      final o = _decide({'boot_part': '1'}, names: ['kernel', 'rootfs']);
      expect(o.canSwitch, isFalse);
      expect(o.why, isNotEmpty);
    });

    test('printenv or setenv missing', () {
      expect(_decide({'boot_part': '1'}, printenv: false).canSwitch, isFalse);
      expect(_decide({'boot_part': '1'}, setenv: null).canSwitch, isFalse);
    });
  });

  group('profiles', () {
    test('a profile restricts the mechanism', () {
      final o = _decide({'boot_part': '1'}, board: 'linksys,ea8300');
      expect(o.canSwitch, isFalse);
      final ok = _decide({
        'boot_part': '1',
        'boot_part_ready': '1',
      }, board: 'Linksys,EA8300');
      expect(ok.mechanism, Mechanism.bootPartReady);
      final plain = _decide({
        'boot_part': '1',
        'boot_part_ready': '1',
      }, board: 'wrt3200acm');
      expect(plain.mechanism, Mechanism.bootPart);
    });

    test('model must match when both are known', () {
      expect(matchProfiles('ea8300', 'Linksys EA8300 v1'), hasLength(1));
      expect(matchProfiles('ea8300', ''), hasLength(1));
      expect(matchProfiles('ea8300', 'Other box'), isEmpty);
      final o = _decide(
        {'DualImageFlag': '0'},
        board: 'ea8300',
        model: 'Other',
      );
      expect(o.mechanism, Mechanism.dualImageFlag);
    });

    test('x86 profile powers off but never switches', () {
      final o = _decide({'boot_part': '1'}, board: 'x86_64', model: 'QEMU pc');
      expect(o.canSwitch, isFalse);
      expect(o.powerOff, isTrue);
    });

    test('linksys profile has no power off', () {
      expect(_decide({}, board: 'ea8300', target: 'x86').powerOff, isFalse);
    });

    test('power off by x86 in target, board or model without a profile', () {
      expect(_decide({}, target: 'x86/64').powerOff, isTrue);
      expect(_decide({}, board: 'pc-X86-box').powerOff, isTrue);
      expect(_decide({}, model: 'Some x86 thing').powerOff, isTrue);
      expect(_decide({}).powerOff, isFalse);
    });
  });

  test('failed detection supports nothing', () {
    final o = BootOptions.decide(const BootFacts(failed: true, target: 'x86'));
    expect(o.canSwitch, isFalse);
    expect(o.powerOff, isFalse);
  });
}
