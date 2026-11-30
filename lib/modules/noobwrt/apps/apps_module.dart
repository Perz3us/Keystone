// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:keystone/core/providers.dart';

import '../noob_rpc.dart';
import '../noob_widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class NoobApp {
  final String name;
  final String about;
  final IconData icon;
  final String? service;
  final String? luciPath;
  final int? webPort;
  const NoobApp(
    this.name,
    this.about,
    this.icon, {
    this.service,
    this.luciPath,
    this.webPort,
  });
}

const noobApps = [
  NoobApp(
    '5G Modem',
    'The full modem page: bands, texts, advanced commands',
    LucideIcons.radioTower,
    service: '5gmodem-sessionwatch',
    luciPath: 'admin/modem/5gmodem',
  ),
  NoobApp(
    'Phone web',
    'The full phone port settings page',
    LucideIcons.phone,
    service: 'fxsd',
    webPort: 7766,
  ),
  NoobApp(
    'SIP server',
    'Lets phones on Wi-Fi make calls through the router',
    LucideIcons.phoneForwarded,
    service: 'msipd',
  ),
  NoobApp(
    'Preferred towers',
    'Sticks to the towers you prefer',
    LucideIcons.listOrdered,
    service: 'auto-pci-cell',
  ),
  NoobApp(
    'Samba',
    'Share USB drives on the network',
    LucideIcons.folderSymlink,
    service: 'samba4',
    luciPath: 'admin/services/samba4',
  ),
  NoobApp(
    'qBittorrent',
    'Downloads torrents to a USB drive',
    LucideIcons.download,
    service: 'qbittorrent',
    luciPath: 'admin/services/qbittorrent',
    webPort: 8080,
  ),
  NoobApp(
    'Remote access (frpc)',
    'Reach the router from outside through your own server',
    LucideIcons.route,
    service: 'frpc',
    luciPath: 'admin/services/frpc',
  ),
  NoobApp(
    'Terminal',
    'A command line in the browser',
    LucideIcons.terminal,
    service: 'ttyd',
    luciPath: 'admin/services/ttyd',
    webPort: 7681,
  ),
  NoobApp(
    'Disk sleep',
    'Lets USB drives sleep when unused',
    LucideIcons.moon,
    service: 'hd-idle',
    luciPath: 'admin/services/hd_idle',
  ),
  NoobApp(
    'Watchcat',
    'Reboot or restart when the internet drops',
    LucideIcons.pawPrint,
    service: 'watchcat',
    luciPath: 'admin/services/watchcat',
  ),
  NoobApp(
    'Multi WAN',
    'Switches to a backup connection when one drops',
    LucideIcons.split,
    service: 'mwan3',
    luciPath: 'admin/status/mwan3',
  ),
  NoobApp(
    'Disk manager',
    'Partition and format drives',
    LucideIcons.hardDrive,
    luciPath: 'admin/services/mini-diskmanager',
  ),
  NoobApp(
    'File manager',
    'Browse the files on the router',
    LucideIcons.folderOpen,
    luciPath: 'admin/system/filemanager',
  ),
];

class AppsScreen extends ConsumerStatefulWidget {
  const AppsScreen({super.key});

  @override
  ConsumerState<AppsScreen> createState() => _AppsScreenState();
}

class _AppsScreenState extends ConsumerState<AppsScreen> {
  Map<String, dynamic>? _rc;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rc = await noobServices(noobBus(ref));
      if (mounted) {
        setState(() {
          _rc = rc;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _open(NoobApp a) {
    final router = ref.read(routersProvider).valueOrNull?.selected;
    if (router == null) return;
    final host = router.host;
    final uri = a.webPort != null
        ? Uri.parse('http://$host:${a.webPort}/')
        : Uri.parse(
            '${router.https ? 'https' : 'http'}://$host/cgi-bin/luci/${a.luciPath}',
          );
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final rc = _rc;
    if (rc == null) {
      return NoobPage(
        title: 'Router Apps',
        body: _error == null
            ? const Center(child: CircularProgressIndicator())
            : NoobProblem(
                title: 'Router Apps',
                detail: "The router didn't send its list of apps.",
                error: _error,
                onRetry: _load,
              ),
      );
    }
    return NoobPage(
      title: 'Router Apps',
      subtitle: 'Tap one to open it',
      onRefresh: _load,
      children: [
        for (final a in noobApps)
          if (a.service == null || rc.containsKey(a.service))
            _tile(a, rc[a.service]),
      ],
    );
  }

  Widget _tile(NoobApp a, dynamic s) {
    final info = s is Map ? s : const {};
    final running = info['running'] == true;
    final enabled = info['enabled'] == true;
    final canOpen = a.luciPath != null || a.webPort != null;
    final ks = context.ks;
    return KsRow(
      leading: a.service == null
          ? Icon(a.icon, size: 20, color: ks.mu)
          : KsDot(running ? ks.ok : ks.line),
      title: a.name,
      subtitle: a.service == null
          ? a.about
          : [
              a.about,
              [
                if (!info.containsKey('running'))
                  'Status unknown'
                else if (!running)
                  'Stopped',
                if (!enabled) 'off at start-up',
              ].join(' · '),
            ].where((l) => l.isNotEmpty).join('\n'),
      onTap: canOpen ? () => _open(a) : null,
      trailing: canOpen
          ? Icon(LucideIcons.externalLink, size: 18, color: ks.mu)
          : null,
    );
  }
}
