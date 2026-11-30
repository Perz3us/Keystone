// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_models.dart';

void main() {
  test('https-dns-proxy by port, else the first with a URL', () {
    final byPort = dnsSummary(
      servers: ['127.0.0.1#5054'],
      httpsDnsProxy: {
        'a': {
          'listen_port': '5053',
          'resolver_url': 'https://dns.google/dns-query',
        },
        'b': {
          'listen_port': '5054',
          'resolver_url': 'https://dns.quad9.net/dns-query',
        },
      },
    );
    expect(byPort.summary, 'Quad9 (DoH) via 127.0.0.1#5054');
    expect(byPort.endpoint, 'https://dns.quad9.net/dns-query');
    final first = dnsSummary(
      servers: ['127.0.0.1'],
      httpsDnsProxy: {
        'a': {
          'listen_port': '5099',
          'resolver_url': 'https://doh.example.net/q',
        },
      },
    );
    expect(first.summary, 'doh.example.net (DoH) via 127.0.0.1');
  });

  test('stubby, smartdns, nextdns, cloudflared and the dnsmasq backup', () {
    expect(
      dnsSummary(
        servers: ['127.0.0.1#5453'],
        stubby: {
          's': {'tls_auth_name': 'cloudflare-dns.com'},
        },
      ),
      (
        summary: 'Cloudflare (DoT) via 127.0.0.1#5453',
        endpoint: 'cloudflare-dns.com',
      ),
    );
    expect(
      dnsSummary(
        servers: ['127.0.0.1:6053'],
        smartdns: {
          's': {
            'server-https': ['https://dns.adguard-dns.com/dns-query'],
          },
        },
      ).summary,
      'AdGuard DNS (DoH) via 127.0.0.1:6053',
    );
    expect(
      dnsSummary(
        servers: ['::1#5353'],
        nextdns: {
          'n': {'profile': 'abc'},
        },
      ).summary,
      'NextDNS via ::1#5353',
    );
    expect(
      dnsSummary(
        servers: ['localhost#5053'],
        cloudflared: {
          'c': {'enabled': '1'},
        },
      ).summary,
      'Cloudflare (DoH) via localhost#5053',
    );
    expect(
      dnsSummary(
        servers: ['0.0.0.0#5053'],
        dohBackup: ['https://dns.google/dns-query'],
      ).summary,
      'Google DNS (DoH) via 0.0.0.0#5053',
    );
  });

  test('plain servers, then the WAN servers, then nothing', () {
    expect(
      dnsSummary(servers: ['192.0.2.1', '9.9.9.9']).summary,
      'Quad9 (9.9.9.9)',
    );
    expect(
      dnsSummary(
        servers: [],
        wanDns: [
          ['208.67.222.222'],
        ],
      ).summary,
      'OpenDNS via WAN (208.67.222.222)',
    );
    expect(dnsSummary(servers: ['192.0.2.1']).summary, isNull);
  });

  test('every known provider and the protocol from the prefix', () {
    expect(knownProvider('149.112.112.112')?.name, 'Quad9');
    expect(knownProvider('one.one.one.one')?.name, 'Cloudflare');
    expect(knownProvider('2001:4860:4860::8888')?.name, 'Google DNS');
    expect(knownProvider('94.140.15.15')?.name, 'AdGuard DNS');
    expect(knownProvider('208.67.220.220')?.name, 'OpenDNS');
    expect(knownProvider('45.90.28.0 nextdns')?.proto, 'DoH');
    expect(knownProvider('185.228.168.9')?.name, 'CleanBrowsing');
    expect(knownProvider('76.76.2.0')?.name, 'Control D');
    expect(knownProvider('194.242.2.2')?.name, 'Mullvad DNS');
    expect(knownProvider('tls://dot.example.org')?.proto, 'DoT');
    expect(knownProvider('tls://dot.example.org')?.name, 'dot.example.org');
    expect(knownProvider('https://dns.quad9.net/dns-query')?.proto, 'DoH');
    expect(knownProvider('192.0.2.1'), isNull);
  });
}
