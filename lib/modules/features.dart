// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/screens/devices/devices_tab.dart';
import 'package:keystone/screens/network/network_screen.dart';
import 'package:keystone/screens/wifi/wifi_settings_screen.dart';

import 'adguard_home/screens/adguard_home_screen.dart';
import 'diagnostics/screens/diagnostics_screen.dart';
import 'firewall_security/screens/firewall_security_screen.dart';
import 'noobwrt/apps/apps_module.dart';
import 'noobwrt/cellular/cellular_module.dart';
import 'noobwrt/modem/modem_screen.dart';
import 'noobwrt/passwall/passwall_module.dart';
import 'noobwrt/phone/phone_screen.dart';
import 'noobwrt/tools/tools_module.dart';
import 'package_manager/screens/package_manager_screen.dart';
import 'parental_controls/screens/parental_controls_screen.dart';
import 'services_system/screens/services_system_screen.dart';
import 'sqm/screens/sqm_screen.dart';
import 'ssh_console/screens/ssh_console_screen.dart';
import 'system_backup_upgrade/screens/system_backup_upgrade_screen.dart';
import 'vpn_connectivity/screens/vpn_connectivity_screen.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class Feature {
  const Feature(
    this.id,
    this.name,
    this.description,
    this.icon,
    this.priority,
    this.screen, {
    this.ubus = const {},
    this.configs = const {},
    this.tab = false,
    this.alsoWhen,
  });

  final String id;
  final String name;
  final String description;
  final IconData icon;
  final int priority;
  final Widget Function() screen;
  final Set<String> ubus;
  final Set<String> configs;
  final bool tab;
  final bool Function(Info)? alsoWhen;

  bool get addon =>
      id.startsWith('noobwrt_') || ubus.isNotEmpty || configs.isNotEmpty;

  bool shownOn(Reply<Info>? reply) {
    final info = reply?.data;
    if (info == null || reply!.origin == Origin.demo) return true;
    if (alsoWhen?.call(info) ?? false) return true;
    bool met(String section, Set<String> need, List<String> have) =>
        reply.errors.containsKey(section) || need.every(have.contains);
    return met('ubus', ubus, info.ubus) &&
        met('configs', configs, info.configs);
  }
}

Feature _passwall(PasswallKind kind) => Feature(
  kind.moduleId,
  kind.title,
  'Proxy on or off, nodes, add from a link',
  LucideIcons.shieldEllipsis,
  14,
  () => PasswallScreen(kind: kind),
  configs: {kind.config},
);

final List<Feature> features = [
  Feature(
    'noobwrt_cellular',
    'Mobile network',
    '4G and 5G signal, carriers, band and cell lock',
    LucideIcons.signal,
    11,
    () => const CellularScreen(),
    configs: const {'qmodem'},
  ),
  Feature(
    'noobwrt_modem',
    'Modem',
    'Signal, bands, the tower and SIM details',
    LucideIcons.radioTower,
    12,
    () => const ModemScreen(),
    configs: const {'5gmodem'},
    alsoWhen: (info) => info.modem == ModemSource.fiveGModem,
  ),
  Feature(
    'noobwrt_phone',
    'Phone',
    'The phone line, calls and text messages',
    LucideIcons.phone,
    13,
    () => const PhoneScreen(),
    ubus: const {'fxs'},
  ),
  for (final kind in PasswallKind.all) _passwall(kind),
  Feature(
    'noobwrt_bandix',
    'Traffic per device',
    'Which devices used the most data',
    LucideIcons.arrowUpDown,
    15,
    () => const AllDevicesScreen(byData: true),
    ubus: const {'luci.bandix'},
  ),
  Feature(
    'noobwrt_tools',
    'Router Tools',
    'Wake a device, lights at night, free up memory',
    LucideIcons.wrench,
    16,
    () => const ToolsScreen(),
  ),
  Feature(
    'noobwrt_apps',
    'Router Apps',
    'Open the extra apps that come with the firmware',
    LucideIcons.layoutGrid,
    17,
    () => const AppsScreen(),
  ),
  Feature(
    'wireless_management',
    'Wi-Fi settings',
    'Every network, channels and who can join',
    LucideIcons.wifi,
    25,
    () => const WifiSettingsScreen(),
    tab: true,
  ),
  Feature(
    'interfaces',
    'Network',
    'Internet and home network connections',
    LucideIcons.network,
    30,
    () => const NetworkScreen(),
    tab: true,
  ),
  Feature(
    'diagnostics',
    'Troubleshoot',
    'Find out why the internet is slow or down',
    LucideIcons.stethoscope,
    32,
    () => const DiagnosticsScreen(),
  ),
  Feature(
    'sqm',
    'Smooth connection (SQM)',
    'Keep calls and games smooth while others download',
    LucideIcons.waves,
    33,
    () => const SqmScreen(),
    configs: const {'sqm'},
  ),
  Feature(
    'parental_controls',
    'Parental Controls',
    'Bedtimes, daily limits and site filters per device',
    LucideIcons.users,
    35,
    () => const ParentalControlsScreen(),
  ),
  Feature(
    'vpn_connectivity',
    'VPN',
    'WireGuard, OpenVPN, Tailscale and other tunnels',
    LucideIcons.shieldEllipsis,
    38,
    () => const VpnConnectivityScreen(),
  ),
  Feature(
    'firewall_security',
    'Firewall',
    'Port forwarding and what may come in from outside',
    LucideIcons.shield,
    40,
    () => const FirewallSecurityScreen(),
  ),
  Feature(
    'services_system',
    'Services',
    'Start or stop router services, scheduled tasks, dynamic DNS',
    LucideIcons.settings2,
    50,
    () => const ServicesSystemScreen(),
  ),
  Feature(
    'adguard_home',
    'AdGuard Home',
    'Block ads and trackers for every device',
    LucideIcons.shield,
    52,
    () => const AdGuardHomeScreen(),
    configs: const {'adguardhome'},
  ),
  Feature(
    'ssh_console',
    'SSH Terminal',
    'A command line on the router, with saved commands',
    LucideIcons.terminal,
    56,
    () => const SshConsoleScreen(),
  ),
  Feature(
    'package_manager',
    'Software',
    'Install, update and remove router software',
    LucideIcons.package,
    60,
    () => const PackageManagerScreen(),
  ),
  Feature(
    'system_backup_upgrade',
    'Backup and firmware',
    'Save or restore settings, reset, or install firmware',
    LucideIcons.download,
    75,
    () => const SystemBackupUpgradeScreen(),
  ),
];

Feature? featureById(String id) {
  for (final f in features) {
    if (f.id == id) return f;
  }
  return null;
}

bool featureShown(String id, Reply<Info>? caps) =>
    featureById(id)?.shownOn(caps) ?? false;

List<Feature> featuresFor(Reply<Info>? caps) => [
  for (final f in features)
    if (f.shownOn(caps)) f,
];
