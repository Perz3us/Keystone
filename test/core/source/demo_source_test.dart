import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/core/source/source.dart';

void main() {
  final paths = <String>[];
  DemoSource make() => DemoSource(
    load: (path) async {
      paths.add(path);
      return File(path).readAsString();
    },
  );

  test('answers every method from bundled replies with no network', () async {
    final demo = make();
    final replies = <Reply<Object>>[
      await demo.info(),
      await demo.home(),
      await demo.devices(),
      await demo.device('aa:bb:cc:dd:ee:01'),
      await demo.wifi(),
      await demo.wifiKey('default_radio0'),
      await demo.modem(),
      await demo.router(),
      await demo.network(),
      await demo.traffic('live'),
      await demo.module('logs'),
      await demo.module('packages'),
      await demo.module('sqm'),
      await demo.diag('ping', '192.168.1.1'),
    ];
    for (final reply in replies) {
      expect(reply.origin, Origin.demo);
      expect(reply.data, isNotNull);
      expect(reply.same, isFalse);
    }
    expect(paths.every((p) => p.startsWith('assets/demo/')), isTrue);
  });

  test('services module has its own reply', () async {
    final demo = make();
    paths.clear();
    final module = await demo.module('services');
    expect(module.data!.configs['dhcp'], isNotEmpty);
    expect(module.data!.configs['https-dns-proxy'], isNotEmpty);
    expect(module.data!.configs['ddns']!.keys, [
      'global',
      'myddns_ipv4',
      'backup_noip',
    ]);
    expect(module.data!.status['cron'], contains('/sbin/reboot'));
    expect(paths, ['assets/demo/module_services.json']);
  });

  test('parental module has its own reply with the parental config', () async {
    final demo = make();
    paths.clear();
    final module = await demo.module('parental');
    expect(module.data!.configs['parental']!.keys, ['profile_1', 'profile_2']);
    expect(paths, ['assets/demo/module_parental.json']);
  });

  test('vpn module has its own reply that the VPN screen reads', () async {
    final demo = make();
    paths.clear();
    final module = await demo.module('vpn');
    expect(paths, ['assets/demo/module_vpn.json']);
    expect(module.data!.configs['openvpn']!.keys, [
      'custom_client',
      'sample_client',
    ]);
    expect(module.data!.status['services'], {
      'tailscale': true,
      'nextdns': true,
      'cloudflared': true,
    });
  });

  test('sqm module has its own reply with two queues', () async {
    final demo = make();
    paths.clear();
    final module = await demo.module('sqm');
    expect(paths, ['assets/demo/module_sqm.json']);
    expect(module.data!.configs['sqm']!.keys, ['eth0', 'eth1']);
    expect(module.data!.status['running'], ['eth0']);
  });

  test(
    'diagnostics module and each diag tool have their own replies',
    () async {
      final demo = make();
      paths.clear();
      final module = await demo.module('diagnostics');
      expect(module.data!.status['conntrack'], {'count': 812, 'max': 16384});
      for (final tool in ['ping', 'ping6', 'traceroute', 'nslookup']) {
        final reply = await demo.diag(tool, 'example.lan');
        expect(reply.data!.code, 0);
        expect(reply.data!.output, isNotEmpty);
      }
      expect(paths, [
        'assets/demo/module_diagnostics.json',
        'assets/demo/diag_ping.json',
        'assets/demo/diag_ping6.json',
        'assets/demo/diag_traceroute.json',
        'assets/demo/diag_nslookup.json',
      ]);
      final fallback = DemoSource(
        load: (path) async {
          if (path.contains('diag_')) throw StateError('missing');
          return File(path).readAsString();
        },
      );
      expect(
        (await fallback.diag('ping', 'x')).data!.output,
        startsWith('Test diagnostic output'),
      );
    },
  );

  test('counters and uptime move between calls', () async {
    final demo = make();
    final a = await demo.home();
    final b = await demo.home();
    expect(b.up! > a.up!, isTrue);
    final rxA = (a.data!.raw['wan_bytes'] as Map)['rx'] as num;
    final rxB = (b.data!.raw['wan_bytes'] as Map)['rx'] as num;
    expect(rxB > rxA, isTrue);
  });

  test('counters keep growing after a rebuild and per reply kind', () async {
    final a = await make().home();
    await make().wifi();
    await make().wifi();
    final b = await make().home();
    final rxA = (a.data!.raw['wan_bytes'] as Map)['rx'] as num;
    final rxB = (b.data!.raw['wan_bytes'] as Map)['rx'] as num;
    expect(b.up! - a.up!, 3);
    expect(rxB - rxA, inInclusiveRange(24000, 26000));
  });

  test('demo files hold only private addresses', () {
    final public = RegExp(r'\b(\d{1,3})\.(\d{1,3})\.\d{1,3}\.\d{1,3}\b');
    for (final file in Directory('assets/demo').listSync().whereType<File>()) {
      for (final match in public.allMatches(file.readAsStringSync())) {
        final a = int.parse(match.group(1)!);
        final b = int.parse(match.group(2)!);
        final private =
            a == 10 ||
            (a == 192 && b == 168) ||
            (a == 172 && b >= 16 && b <= 31) ||
            (a == 100 && b >= 64 && b <= 127) ||
            a == 127 ||
            a == 0 ||
            (a == 255 && b == 255);
        expect(private, isTrue, reason: '${file.path}: ${match.group(0)}');
      }
    }
  });
}
