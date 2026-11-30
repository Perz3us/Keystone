// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/utils/release_utils.dart';

void main() {
  group('releaseChannelOf', () {
    final cases = <String, (Object?, String)>{
      'a SNAPSHOT build': (
        {
          'distribution': 'OpenWrt',
          'version': 'SNAPSHOT',
          'revision': 'r29105-4b7f20c1de',
          'description': 'OpenWrt SNAPSHOT r29105-4b7f20c1de',
        },
        'snapshot',
      ),
      'a branch snapshot': (
        {
          'distribution': 'OpenWrt',
          'version': '23.05-SNAPSHOT',
          'revision': 'r24012-9f0e5d3a11',
        },
        'snapshot',
      ),
      'snapshot named only in the description': (
        {
          'distribution': 'OpenWrt',
          'version': '23.05.2',
          'description': 'OpenWrt 23.05.2-SNAPSHOT r23630',
        },
        'snapshot',
      ),
      'snapshot named in an extra field': (
        {
          'distribution': 'OpenWrt',
          'version': '23.05.2',
          'build_note': 'nightly snapshot',
        },
        'snapshot',
      ),
      'a normal release': (
        {
          'distribution': 'OpenWrt',
          'version': '22.03.6',
          'revision': 'r20265-f85a79bcb4',
          'description': 'OpenWrt 22.03.6 r20265-f85a79bcb4',
        },
        'stable',
      ),
      'a beta': ({'version': '25.12.0-beta3'}, 'beta'),
      'a lower case rc': ({'version': '25.12.0-rc2'}, 'rc'),
      'an upper case RC': ({'version': '22.03.0-RC4'}, 'rc'),
      'an rc with a dot': ({'version': '25.12-rc.1'}, 'rc'),
      'words that only contain rc': (
        {'version': '22.03.6', 'description': 'built from source by Marcus'},
        'stable',
      ),
      'a bare rc string': ('25.12.0-rc3', 'rc'),
      'a bare upper case RC string': ('21.02.0-RC1', 'rc'),
      'a bare snapshot string': ('23.05-SNAPSHOT', 'snapshot'),
      'a bare release string': ('22.03.6', 'stable'),
      'a bare beta string': ('25.12.0-beta1', 'beta'),
      'nothing': (null, 'stable'),
      'an empty map': (<String, Object>{}, 'stable'),
    };
    cases.forEach((name, c) {
      test(name, () => expect(releaseChannelOf(c.$1), c.$2));
    });
  });

  group('identifyFirmware', () {
    test('ImmortalWrt', () {
      final d = identifyFirmware({
        'distribution': 'ImmortalWrt',
        'version': '24.10.1',
        'description': 'ImmortalWrt 24.10.1 r28427-6df0e3d02a',
      });
      expect(d.family, FirmwareFamily.immortalWrt);
      expect(d.familyName, 'ImmortalWrt');
      expect(d.label, 'ImmortalWrt 24.10.1');
      expect(d.channel, 'stable');
    });

    test('GL.iNet, with the OpenWrt base it sits on', () {
      final d = identifyFirmware({
        'distribution': 'GL.iNet',
        'version': '4.7.0',
        'description': 'GL.iNet v4.7.0 (OpenWrt 21.02.2)',
      }, model: 'GL-AXT1800');
      expect(d.family, FirmwareFamily.glInet);
      expect(d.familyName, 'GL.iNet');
      expect(d.label, 'GL.iNet 4.7.0');
      expect(d.openWrtBase, 'OpenWrt 21.02.2');
    });

    test('iStoreOS', () {
      final d = identifyFirmware({
        'distribution': 'iStoreOS',
        'version': '24.10.2',
        'description': 'iStoreOS 24.10.2 2025071816',
      });
      expect(d.family, FirmwareFamily.iStoreOS);
      expect(d.familyName, 'iStoreOS');
      expect(d.label, 'iStoreOS 24.10.2');
    });

    test('X-WRT, DD-WRT and FreshTomato', () {
      FirmwareFamily of(String name, String v) =>
          identifyFirmware({'distribution': name, 'version': v}).family;
      expect(of('X-WRT', '25.04'), FirmwareFamily.xWrt);
      expect(of('DD-WRT', 'v3.0-r58819'), FirmwareFamily.ddWrt);
      expect(of('FreshTomato', '2025.3'), FirmwareFamily.tomato);
    });
  });
}
