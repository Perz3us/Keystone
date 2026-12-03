// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/utils/app_update.dart';
import '../history/helper_installer.dart';
import '../history/helper_sheet.dart';
import '../noob_rpc.dart';

@immutable
class Addon {
  const Addon({
    required this.name,
    required this.about,
    required this.helper,
    required this.open,
  });
  final String name;
  final String about;
  final HelperInstaller helper;
  final Future<void> Function(BuildContext, HelperInstaller) open;
}

List<Addon> addonsFor(Ubus bus, {NoobRunner? write}) {
  HelperInstaller helper([String package = 'keystone-history']) =>
      HelperInstaller(bus, package: package, write: write);
  final alerts = helper('keystone-alerts');
  final devices = helper('keystone-devices');
  final guard = helper('keystone-cellguard');
  return [
    Addon(
      name: agentText.name,
      about: 'Each screen loads in one request',
      helper: helper('keystone-agent'),
      open: (c, h) => showHelperSheet(c, h, text: agentText),
    ),
    Addon(
      name: signalHistoryText.name,
      about: 'Signal, line ping and data over time',
      helper: helper(),
      open: (c, h) => showHelperSheet(
        c,
        h,
        dependents: [
          (alertsText.name, alerts),
          (devicesText.name, devices),
          (cellGuardText.name, guard),
        ],
      ),
    ),
    Addon(
      name: alertsText.name,
      about: 'Outages, weak signal, new devices and data use',
      helper: alerts,
      open: (c, h) => showHelperSheet(c, h, text: alertsText),
    ),
    Addon(
      name: devicesText.name,
      about: 'Data each device uses per billing period',
      helper: devices,
      open: (c, h) => showHelperSheet(c, h, text: devicesText),
    ),
    Addon(
      name: cellGuardText.name,
      about: 'Removes a cell lock that leaves the router offline',
      helper: guard,
      open: (c, h) => showHelperSheet(c, h, text: cellGuardText),
    ),
  ];
}

@immutable
class AddonStatus {
  const AddonStatus({this.have, this.release, this.offline = false});
  final String? have;
  final HelperRelease? release;
  final bool offline;

  bool get listed => have != null || release != null || offline;

  bool get update {
    final h = have, r = release;
    return h != null && r != null && isNewerVersion(r.version, h);
  }
}

Future<AddonStatus> addonStatus(HelperInstaller helper) async {
  final have = await helper.installed();
  try {
    return AddonStatus(have: have, release: await helper.latestRelease());
  } catch (_) {
    return AddonStatus(have: have, offline: true);
  }
}

final addonUpdates = ValueNotifier<(String, int)?>(null);

int addonUpdatesFor(String? routerId) {
  final u = addonUpdates.value;
  return u != null && u.$1 == routerId ? u.$2 : 0;
}

String addonsLine(int updates) => switch (updates) {
  0 => 'Extra features for this router',
  1 => '1 update available',
  _ => '$updates updates available',
};

void noteAddons(String? routerId, Iterable<AddonStatus> all) {
  if (routerId == null || all.any((s) => s.offline)) return;
  final n = all.where((s) => s.update).length;
  if (n > 0) {
    addonUpdates.value = (routerId, n);
  } else if (addonUpdates.value?.$1 == routerId) {
    addonUpdates.value = null;
  }
}

String? _checked;

Future<void> checkAddons(String? id, Ubus bus, {List<Addon>? addons}) async {
  if (id == null || id == _checked) return;
  _checked = id;
  noteAddons(id, [
    for (final a in addons ?? addonsFor(bus)) await addonStatus(a.helper),
  ]);
}
