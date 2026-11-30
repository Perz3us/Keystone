// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/screens/devices/device_discovery.dart';
import 'package:keystone/utils/fingerprints.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const List<(IconData, List<String>)> _before = [
  (
    LucideIcons.router,
    ['openwrt', 'router', 'repeater', 'gateway', 'mikrotik', 'unifi'],
  ),
  (LucideIcons.bellRing, ['doorbell', 'videodoorbell', 'chime']),
  (
    LucideIcons.lock,
    ['lock', 'doorlock', 'smartlock', 'yale', 'august', 'schlage', 'nuki'],
  ),
  (
    LucideIcons.radio,
    [
      'sensor',
      'motion',
      'contact',
      'leak',
      'smoke',
      'humidity',
      'pir',
      'presence',
    ],
  ),
  (
    LucideIcons.video,
    [
      'camera',
      'cam',
      'cctv',
      'ring',
      'nest',
      'reolink',
      'wyze',
      'imou',
      'ezviz',
      'hikvision',
      'dahua',
      'tapo',
      'arlo',
    ],
  ),
  (
    LucideIcons.tv,
    [
      'tv',
      'settopbox',
      'firetv',
      'apple tv',
      'appletv',
      'roku',
      'chromecast',
      'bravia',
      'webos',
      'shield',
      'tcl',
      'hisense',
      'vizio',
      'actv',
    ],
  ),
  (
    LucideIcons.watch,
    [
      'watch',
      'applewatch',
      'galaxywatch',
      'fitbit',
      'garmin',
      'amazfit',
      'miband',
      'wearos',
      'wearable',
      'band',
    ],
  ),
  (
    LucideIcons.box,
    [
      'glasses',
      'smartglasses',
      'rayban',
      'oculus',
      'metaquest',
      'quest',
      'visionpro',
      'pico',
      'htcvive',
      'headset',
      'hololens',
      ' vr',
      '-vr',
      'vr-',
      'vr_',
    ],
  ),
  (
    LucideIcons.circuitBoard,
    [
      'esp32',
      'esp8266',
      'espressif',
      'arduino',
      'raspberry',
      'raspbian',
      'pihole',
      'orangepi',
      'bananapi',
      'jetson',
      'stm32',
      'pico_w',
      'devboard',
      'nodemcu',
      'microcontroller',
      'riscv',
    ],
  ),
  (
    LucideIcons.server,
    [
      'nas',
      'synology',
      'qnap',
      'truenas',
      'unraid',
      'freenas',
      'proxmox',
      'server',
    ],
  ),
  (LucideIcons.brushCleaning, ['vacuum', 'roborock']),
  (LucideIcons.thermometer, ['thermostat', 'ecobee']),
  (LucideIcons.refrigerator, ['fridge', 'refrigerator']),
  (LucideIcons.wind, ['aircon', 'purifier']),
  (
    LucideIcons.laptop,
    ['laptop', 'macbook', 'thinkpad', 'notebook', 'surface'],
  ),
  (
    LucideIcons.monitor,
    ['desktop', 'pc', 'imac', 'macmini', 'macstudio', 'workstation', 'tower'],
  ),
];

const List<(IconData, List<String>)> _after = [
  (LucideIcons.tablet, ['ipad', 'tablet', 'kindle', 'tab']),
  (
    LucideIcons.gamepad2,
    ['playstation', 'ps4', 'ps5', 'xbox', 'nintendo', 'switch', 'steamdeck'],
  ),
  (
    LucideIcons.plug,
    ['socket', 'plug', 'outlet', 'tuya', 'qubo', 'shelly', 'sonoff'],
  ),
  (LucideIcons.lightbulb, ['bulb', 'light', 'lamp']),
  (LucideIcons.speaker, ['speaker', 'echo', 'alexa', 'sonos', 'homepod']),
  (
    LucideIcons.printer,
    [
      'printer',
      'epson',
      'canon',
      'brother',
      'laserjet',
      'officejet',
      'deskjet',
      'pixma',
      'ecotank',
    ],
  ),
  (
    LucideIcons.smartphone,
    [
      'mobile',
      'phone',
      'iphone',
      'galaxy',
      'pixel',
      'redmi',
      'realme',
      'oneplus',
      'oppo',
      'vivo',
      'android',
      'xiaomi',
      'huawei',
      'honor',
      'poco',
      'nokia',
      'motorola',
      'infinix',
      'tecno',
    ],
  ),
];

const Map<String, IconData> _hintIcons = {
  'speaker': LucideIcons.speaker,
  'storage': LucideIcons.hardDrive,
  'lightbulb': LucideIcons.lightbulb,
  'developer_board': LucideIcons.circuitBoard,
  'doorbell': LucideIcons.bellRing,
  'videocam': LucideIcons.video,
  'lock': LucideIcons.lock,
  'power': LucideIcons.plug,
  'thermostat': LucideIcons.thermometer,
  'tv': LucideIcons.tv,
  'bluetooth': LucideIcons.bluetooth,
  'print': LucideIcons.printer,
  'hub': LucideIcons.waypoints,
  'sensors': LucideIcons.radio,
  'cast': LucideIcons.cast,
  'kitchen': LucideIcons.refrigerator,
  'monitor_weight': LucideIcons.scale,
  'bolt': LucideIcons.zap,
  'memory': LucideIcons.cpu,
  'router': LucideIcons.router,
  'computer': LucideIcons.monitor,
};

IconData? _firstRule(List<(IconData, List<String>)> rules, String text) {
  for (final (icon, words) in rules) {
    if (words.any(text.contains)) return icon;
  }
  return null;
}

IconData? _macWord(String text) {
  final words = text.split(RegExp('[^a-z0-9]+'));
  if (!words.contains('mac')) return null;
  return words.contains('mini') || words.contains('studio')
      ? LucideIcons.monitor
      : LucideIcons.laptop;
}

String canonicalMac(String mac) {
  if (mac.isEmpty) return mac;
  return mac
      .toUpperCase()
      .split(RegExp('[:-]'))
      .map((part) => part.length == 1 ? '0$part' : part)
      .join(':');
}

bool _usableName(String? name, String mac) {
  if (name == null) return false;
  return name.trim().isNotEmpty &&
      name != 'Unknown' &&
      name != '*' &&
      canonicalMac(name) != mac;
}

String clientLabel(String mac, {String? hostname}) {
  final canon = canonicalMac(mac);
  if (_usableName(hostname, canon)) return hostname!.trim();
  return canon.isNotEmpty ? canon : mac;
}

IconData clientIcon(Device device) {
  final mac = canonicalMac(device.mac ?? '');
  final kind =
      DeviceKindStore.instance.kindOf(mac) ??
      DeviceDiscovery.instance.kindFor(device.ipv4 ?? 'N/A');
  if (kind != null) return kind.icon;

  final host = device.hostname ?? device.name ?? '';
  final hint = Fingerprints.instance.iconHint(mac, host);
  final hinted = hint == null ? null : _hintIcons[hint.toLowerCase()];
  if (hinted != null) return hinted;

  final names = [
    device.lease?.staticName,
    device.hostname ?? device.name,
    device.name,
  ];
  final shown = names.firstWhere((v) => _usableName(v, mac), orElse: () => mac);
  final text = (shown ?? mac).trim().toLowerCase();
  return _firstRule(_before, text) ??
      _macWord(text) ??
      _firstRule(_after, text) ??
      (device.conn == ConnKind.wifi
          ? LucideIcons.smartphone
          : LucideIcons.monitorSmartphone);
}
