import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/dhcp_dns/screens/dhcp_dns_screen.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/network/network_writer.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

String connectionName(String name, String protocol) {
  final n = name.toLowerCase();
  final p = protocol.toLowerCase();
  if (p == 'wireguard' ||
      p == 'openvpn' ||
      n.startsWith('wg') ||
      n.contains('vpn')) {
    return 'VPN · $name';
  }
  if (n == 'lan') return 'Home network';
  if (n == 'wan') return 'Internet';
  if (n == 'wan6') return 'Internet, IPv6';
  if (n.contains('guest')) return 'Guest network';
  if (const [
        'qmi',
        'qmiraw',
        'modemmanager',
        'ncm',
        'mbim',
        '3g',
      ].contains(p) ||
      n.contains('modem') ||
      n.contains('wwan')) {
    return n.endsWith('6') ? 'Mobile internet, IPv6' : 'Mobile internet';
  }
  return name;
}

String protocolWords(String protocol) => switch (protocol.toLowerCase()) {
  'dhcp' => 'Gets its address automatically',
  'dhcpv6' => 'Gets an IPv6 address automatically',
  'static' => 'Fixed address',
  'pppoe' => 'Dial-up login (PPPoE)',
  'qmi' ||
  'qmiraw' ||
  'modemmanager' ||
  'ncm' ||
  'mbim' ||
  '3g' => 'Mobile data',
  'wireguard' => 'WireGuard tunnel',
  'none' => 'No address of its own',
  '' => 'Not set up',
  final p => p,
};

extension Connection on NetInterface {
  String get label => name ?? 'Unknown';
  bool get isUp => up ?? false;
  String get protocol => proto ?? 'N/A';
  int get upFor => uptime ?? 0;
  String get port => device ?? 'N/A';
  String? get address => ipv4.firstOrNull?.split('/').first;
  String? get netmask {
    final parts = ipv4.firstOrNull?.split('/');
    return parts == null || parts.length < 2 ? null : parts[1];
  }

  String? get via => gateway == '0.0.0.0' ? null : gateway;
  List<String> get v6 => [for (final a in ipv6) a.split('/').first];
}

List<NetInterface> readConnections(NetworkData? data) {
  final list = [
    for (final i in data?.interfaces ?? const <NetInterface>[])
      if (i.name != 'loopback') i,
  ];
  int rank(NetInterface i) {
    final n = connectionName(i.label, i.protocol);
    if (n.startsWith('Internet') || n.startsWith('Mobile')) return 0;
    if (n == 'Home network') return 1;
    return 2;
  }

  return list..sort((a, b) {
    if (a.isUp != b.isUp) return a.isUp ? -1 : 1;
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : a.label.compareTo(b.label);
  });
}

class NetworkScreen extends ConsumerWidget {
  const NetworkScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(activeRouterIdProvider);
    final async = ref.watch(networkProvider(id));
    final list = readConnections(async.valueOrNull?.data);
    return VisibleWhile(
      screen: 'network',
      child: NetworkView(
        connections: list,
        loading: !async.hasValue && !async.hasError,
        onRefresh: () => ref.read(networkProvider(id).notifier).refresh(),
        onOpen: (i) => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => ConnectionScreen(name: i.label)),
        ),
        onAddresses: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const DhcpDnsScreen())),
      ),
    );
  }
}

class NetworkView extends StatelessWidget {
  const NetworkView({
    super.key,
    required this.connections,
    required this.onOpen,
    this.onAddresses,
    this.onRefresh,
    this.loading = false,
  });

  final List<NetInterface> connections;
  final ValueChanged<NetInterface> onOpen;
  final VoidCallback? onAddresses;
  final Future<void> Function()? onRefresh;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return KsPage(
      title: 'Network',
      subtitle: 'Internet and home network connections',
      onRefresh: onRefresh,
      children: [
        const KsSection('Connections'),
        if (loading)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (connections.isEmpty)
          const KsNote("The router didn't list its connections.")
        else
          for (final i in connections)
            KsRow(
              leading: KsDot(i.isUp ? ks.ok : ks.line),
              title: connectionName(i.label, i.protocol),
              subtitle: i.isUp
                  ? [
                      if (i.upFor > 0) 'Up ${onlineFor(i.upFor)}',
                      ?i.address,
                    ].join(' · ')
                  : 'Off',
              onTap: () => onOpen(i),
            ),
        if (onAddresses != null) ...[
          const KsSection('Also here'),
          KsRow(
            leading: const Icon(LucideIcons.bookOpen),
            title: 'Addresses and DNS',
            subtitle: 'Fixed addresses, and who looks up names',
            onTap: onAddresses,
          ),
        ],
      ],
    );
  }
}

class ConnectionScreen extends ConsumerStatefulWidget {
  const ConnectionScreen({super.key, required this.name});
  final String name;

  @override
  ConsumerState<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends ConsumerState<ConnectionScreen> {
  bool _busy = false;
  List<Peer> _peers = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPeers());
  }

  Future<void> _loadPeers() async {
    if (!mounted) return;
    final id = ref.read(activeRouterIdProvider);
    final i = readConnections(
      ref.read(networkProvider(id)).valueOrNull?.data,
    ).where((c) => c.label == widget.name).firstOrNull;
    final wg =
        i != null &&
        (i.protocol.toLowerCase() == 'wireguard' ||
            i.port.toLowerCase().startsWith('wg'));
    if (!wg) return;
    final peers = await NetworkWriter.of(ref).peers(widget.name);
    if (mounted) setState(() => _peers = peers);
  }

  Future<void> _run(Future<bool> Function() send, String done) async {
    final id = ref.read(activeRouterIdProvider);
    final reload = ref.read(networkProvider(id).notifier);
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await send();
    } catch (_) {}
    if (ok) {
      try {
        await reload.refresh();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ksSay(context, ok ? done : "The router didn't do that. Nothing changed.");
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    final i = readConnections(
      ref.watch(networkProvider(id)).valueOrNull?.data,
    ).where((c) => c.label == widget.name).firstOrNull;
    if (i == null) {
      return const KsPage(
        title: 'Connection',
        children: [KsNote('This connection is gone.')],
      );
    }
    final routerIp = ref.watch(shownRouterProvider)?.hostOnly;
    final signsIn =
        routerIp != null &&
        routerIp.isNotEmpty &&
        (i.address == routerIp || i.via == routerIp);
    final writer = NetworkWriter.of(ref);
    return VisibleWhile(
      screen: 'network',
      child: ConnectionView(
        connection: i,
        signsInThrough: signsIn,
        busy: _busy,
        peers: _peers,
        onReconnect: () => _run(() => writer.restart(i.label), 'Reconnected.'),
        onSwitch: (on) => _run(
          () => writer.setOn(i.label, on),
          on ? 'Turned on.' : 'Turned off.',
        ),
      ),
    );
  }
}

class ConnectionView extends StatelessWidget {
  const ConnectionView({
    super.key,
    required this.connection,
    this.signsInThrough = false,
    this.busy = false,
    this.peers = const [],
    this.onReconnect,
    this.onSwitch,
  });

  final NetInterface connection;

  final bool signsInThrough;
  final bool busy;

  final List<(String, String)> peers;
  final VoidCallback? onReconnect;
  final ValueChanged<bool>? onSwitch;

  @override
  Widget build(BuildContext context) {
    final i = connection;
    final rx = i.rx ?? 0;
    final tx = i.tx ?? 0;
    void copy(String v) {
      Clipboard.setData(ClipboardData(text: v));
      ksSay(context, 'Copied $v');
    }

    KsRow info(String title, String? value) => KsRow(
      title: title,
      subtitle: value,
      onTap: value == null ? null : () => copy(value),
      chevron: false,
    );

    return KsPage(
      title: connectionName(i.label, i.protocol),
      subtitle: protocolWords(i.protocol),
      children: [
        KsSwitchRow(
          title: i.isUp ? 'On' : 'Off',
          subtitle: i.isUp && i.upFor > 0
              ? 'Up for ${onlineFor(i.upFor)}'
              : null,
          value: i.isUp,
          busy: busy,
          onChanged: onSwitch == null
              ? null
              : (on) async {
                  if (!on &&
                      !await ksConfirm(
                        context,
                        title:
                            'Turn off ${connectionName(i.label, i.protocol)}?',
                        body: signsInThrough
                            ? 'Keystone reaches the router through this '
                                  'connection. Turning it off cuts this app '
                                  'off until you turn it back on another '
                                  'way, or restart the router.'
                            : 'Anything using it stops working until you '
                                  'turn it back on.',
                        action: 'Turn off',
                        danger: true,
                      )) {
                    return;
                  }
                  onSwitch!(on);
                },
        ),
        KsRow(
          leading: const Icon(LucideIcons.refreshCw),
          title: 'Reconnect',
          subtitle: 'Drops and brings it back up, for a stuck connection',
          onTap: busy || onReconnect == null
              ? null
              : () async {
                  if (await ksConfirm(
                    context,
                    title: 'Reconnect?',
                    body: signsInThrough
                        ? 'Keystone loses the router for a moment while it '
                              'comes back.'
                        : 'It drops for a few seconds.',
                    action: 'Reconnect',
                  )) {
                    onReconnect!();
                  }
                },
        ),
        const KsSection('Details'),
        if (i.address != null)
          info(
            'Address',
            i.netmask == null ? i.address : '${i.address} / ${i.netmask}',
          ),
        if (i.via != null) info('Gateway', i.via),
        if (i.dns.isNotEmpty) info('Name servers', i.dns.join(', ')),
        if (i.v6.isNotEmpty) info('IPv6', i.v6.join('\n')),
        if (i.port.isNotEmpty) info('Port or device', i.port),
        if (rx + tx > 0)
          info('Data', '${sizeWords(rx)} down · ${sizeWords(tx)} up'),
        if (peers.isNotEmpty) ...[
          const KsSection('Connected to'),
          for (final (name, at) in peers) KsRow(title: name, subtitle: at),
        ],
      ],
    );
  }
}
