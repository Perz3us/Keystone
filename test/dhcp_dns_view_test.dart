import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_models.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_provider.dart';
import 'package:keystone/modules/dhcp_dns/screens/dhcp_dns_screen.dart';

const _o = DhcpState(
  dns: DnsSettings(servers: ['1.1.1.1'], domain: 'lan', rebind: true),
  given: [
    GivenAddress(
      mac: 'AA:00:00:00:00:01',
      ip: '192.168.1.20',
      name: 'android-1',
      secondsLeft: 597240,
    ),
  ],
  fixed: [
    FixedAddress(
      section: 'h',
      macs: ['AA:00:00:00:00:05'],
      ip: '192.168.1.5',
      name: 'nas',
    ),
  ],
);

Widget _app(DhcpDnsView v) => MaterialApp(theme: keystoneLight(), home: v);

void main() {
  testWidgets('names, fixed addresses and what is given out', (t) async {
    final calls = <String>[];
    await t.pumpWidget(
      _app(
        DhcpDnsView(
          overview: _o,
          nameFor: (mac) => mac.endsWith('01') ? 'Phone' : null,
          onRestart: () => calls.add('restart'),
          onAddFixed: () => calls.add('add'),
          onFixed: (m) => calls.add('fixed ${m.name}'),
          onLease: (l) => calls.add('lease ${l.ip}'),
        ),
      ),
    );
    expect(find.text('Addresses and DNS'), findsOneWidget);
    expect(find.text('1.1.1.1'), findsOneWidget);
    expect(find.text('.lan'), findsOneWidget);
    expect(find.text('192.168.1.5 · AA:00:00:00:00:05'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Phone'), 200);
    expect(find.text('192.168.1.20 · Ends in 6 d 21 h'), findsOneWidget);

    await t.tap(find.text('Phone'));
    await t.tap(find.text('nas'));
    await t.tap(find.text('Add'));
    expect(calls, ['lease 192.168.1.20', 'fixed nas', 'add']);
  });

  testWidgets('an encrypted DNS proxy shows both rows', (t) async {
    await t.pumpWidget(
      _app(
        const DhcpDnsView(
          overview: DhcpState(
            dns: DnsSettings(servers: ['127.0.0.1#5053']),
            summary: 'Quad9 (DoH) via 127.0.0.1#5053',
            endpoint: 'https://dns.quad9.net/dns-query',
          ),
        ),
      ),
    );
    expect(find.text('Quad9 (DoH) via 127.0.0.1#5053'), findsOneWidget);
    expect(find.text('Encrypted through'), findsOneWidget);
    expect(find.text('https://dns.quad9.net/dns-query'), findsOneWidget);
  });

  testWidgets('a fixed address without a name shows its MAC', (t) async {
    await t.pumpWidget(
      _app(
        const DhcpDnsView(
          overview: DhcpState(
            fixed: [
              FixedAddress(
                section: 'h',
                macs: ['AA:00:00:00:00:07'],
                ip: '192.168.1.7',
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('AA:00:00:00:00:07'), findsOneWidget);
    expect(find.text('Unnamed Host'), findsNothing);
  });

  testWidgets('spinner and read failure only without data', (t) async {
    await t.pumpWidget(
      _app(const DhcpDnsView(overview: DhcpState(loading: true))),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Looked up by'), findsNothing);
    await t.pumpWidget(
      _app(const DhcpDnsView(overview: DhcpState(error: 'No answer'))),
    );
    expect(find.text("Couldn't read the router: No answer"), findsOneWidget);
    await t.pumpWidget(_app(const DhcpDnsView(overview: _o)));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining("Couldn't read"), findsNothing);
  });
}
