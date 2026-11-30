// SPDX-License-Identifier: GPL-3.0-or-later

class WgLink {
  const WgLink({required this.name, required this.up, this.peers = 0});

  final String name;
  final bool up;
  final int peers;
}

class OvpnLink {
  const OvpnLink({
    required this.name,
    required this.enabled,
    required this.running,
  });

  final String name;
  final bool enabled;
  final bool running;
}

class TailscaleLink {
  const TailscaleLink({
    this.configured = false,
    this.running = false,
    this.node = '',
    this.ip = '',
    this.state = '',
    this.peers = 0,
    this.section,
  });

  final bool configured;
  final bool running;
  final String node;
  final String ip;
  final String state;
  final int peers;
  final String? section;

  bool get needsLogin => state.toLowerCase() == 'needslogin';
}

class DaemonLink {
  const DaemonLink({
    this.configured = false,
    this.enabled = false,
    this.running = false,
    this.label = '',
    this.section,
  });

  final bool configured;
  final bool enabled;
  final bool running;
  final String label;
  final String? section;
}

class VpnData {
  const VpnData({
    this.wireguard = const [],
    this.openvpn = const [],
    this.tailscale = const TailscaleLink(),
    this.nextdns = const DaemonLink(),
    this.cloudflared = const DaemonLink(),
  });

  final List<WgLink> wireguard;
  final List<OvpnLink> openvpn;
  final TailscaleLink tailscale;
  final DaemonLink nextdns;
  final DaemonLink cloudflared;
}

enum VpnKind { wireguard, openvpn, tailscale, nextdns, cloudflared }

class VpnItem {
  const VpnItem({
    required this.kind,
    required this.id,
    required this.title,
    required this.line,
    this.on,
  });

  final VpnKind kind;
  final String id;
  final String title;
  final String line;
  final bool? on;

  String get key => '${kind.name}/$id';
}

const _examples = {'custom_config', 'sample_client', 'sample_server'};

String _count(int c, String one) => '$c $one${c == 1 ? '' : 's'}';

String _named(String base, String name) =>
    name.isEmpty ? base : '$base · $name';

List<VpnItem> vpnItems(VpnData d) {
  final ts = d.tailscale;
  final dns = d.nextdns;
  final cf = d.cloudflared;
  return [
    for (final w in d.wireguard)
      VpnItem(
        kind: VpnKind.wireguard,
        id: w.name,
        title: 'WireGuard · ${w.name}',
        line: [
          w.up ? 'On' : 'Off',
          if (w.peers > 0) _count(w.peers, 'peer'),
        ].join(' · '),
      ),
    for (final v in d.openvpn)
      if (v.enabled || v.running || !_examples.contains(v.name))
        VpnItem(
          kind: VpnKind.openvpn,
          id: v.name,
          title: 'OpenVPN · ${v.name}',
          line: v.running
              ? 'Connected'
              : v.enabled
              ? 'On, not connected yet'
              : 'Off',
          on: v.enabled || v.running,
        ),
    if (ts.configured)
      VpnItem(
        kind: VpnKind.tailscale,
        id: 'tailscale',
        title: _named('Tailscale', ts.node),
        line: ts.needsLogin
            ? 'Needs signing in. Run "tailscale up" on the router.'
            : ts.running
            ? [
                'Connected',
                if (ts.ip.isNotEmpty) ts.ip,
                if (ts.peers > 0) _count(ts.peers, 'device'),
              ].join(' · ')
            : 'Off',
        on: ts.running || ts.needsLogin,
      ),
    if (dns.configured)
      VpnItem(
        kind: VpnKind.nextdns,
        id: 'nextdns',
        title: 'NextDNS',
        line: dns.running ? _named('Filtering names', dns.label) : 'Off',
        on: dns.enabled || dns.running,
      ),
    if (cf.configured)
      VpnItem(
        kind: VpnKind.cloudflared,
        id: 'cloudflared',
        title: _named('Cloudflare Tunnel', cf.label),
        line: cf.running ? 'Up' : 'Off',
        on: cf.enabled || cf.running,
      ),
  ];
}
