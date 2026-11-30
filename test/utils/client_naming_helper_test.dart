// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/utils/client_naming_helper.dart';

import '../support/device_of.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  test('MACs are written upper case with colons', () {
    expect(canonicalMac('e0-4f-43-9a-0b-71'), 'E0:4F:43:9A:0B:71');
    expect(canonicalMac('E0:4F:43:9A:0B:71'), 'E0:4F:43:9A:0B:71');
  });

  group('the name shown for a device', () {
    test('is the fixed address name first', () {
      final d = deviceOf(
        macAddress: 'E0:4F:43:9A:0B:71',
        ipAddress: '192.168.8.40',
        hostname: 'Pixel-8a',
        staticLeaseName: 'Kitchen-Tablet',
        isStaticLease: true,
      );
      expect(nameOf(d), 'Kitchen-Tablet');
    });

    test('then the hostname', () {
      final d = deviceOf(
        macAddress: '06:8C:12:E3:55:A0',
        ipAddress: '192.168.8.41',
        hostname: 'Studio-PC',
      );
      expect(nameOf(d), 'Studio-PC');
    });

    test('then the MAC when the hostname says Unknown', () {
      final d = deviceOf(
        macAddress: '06:8C:12:E3:55:A1',
        ipAddress: '192.168.8.42',
        hostname: 'Unknown',
      );
      expect(nameOf(d), '06:8C:12:E3:55:A1');
    });
  });

  group('the icon picked from the hostname', () {
    var n = 0;
    IconData icon(String host) => clientIcon(
      deviceOf(
        macAddress: '06:8C:12:00:00:${(n++).toRadixString(16).padLeft(2, '0')}',
        ipAddress: '172.16.4.${10 + n}',
        hostname: host,
      ),
    );

    for (final (host, want) in [
      ('BedroomTV', LucideIcons.tv),
      ('roku-living-tv', LucideIcons.tv),
      ('grandpas-mobile', LucideIcons.smartphone),
      ('android-7c1e04', LucideIcons.smartphone),
      ('GardenSmartSocket-2', LucideIcons.plug),
      ('office-laptop-wifi', LucideIcons.laptop),
      ('Mac', LucideIcons.laptop),
      ('Ruths-Mac', LucideIcons.laptop),
      ('Mac-mini', LucideIcons.monitor),
      ('DESKTOP-Q81LM3', LucideIcons.monitor),
      ('PS5-Lounge', LucideIcons.gamepad2),
      ('HP-LaserJet-Pro', LucideIcons.printer),
      ('Ravis-iPad', LucideIcons.tablet),
      ('OpenWrt-AP-Upstairs', LucideIcons.router),
      ('AppleWatch-Ultra', LucideIcons.watch),
      ('Meta-SmartGlasses', LucideIcons.box),
      ('ESP32-C3-Board', LucideIcons.circuitBoard),
      ('Synology-DS224', LucideIcons.server),
      ('Ring-Doorbell-Front', LucideIcons.bellRing),
      ('Nuki-SmartLock', LucideIcons.lock),
      ('Tapo-Cam-Garage', LucideIcons.video),
      ('Hue-MotionSensor', LucideIcons.radio),
    ]) {
      test(host, () => expect(icon(host), want));
    }
  });
}
