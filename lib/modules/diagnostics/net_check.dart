// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/network.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/modules/diagnostics/tool_parse.dart';
import 'package:keystone/modules/diagnostics/troubleshoot_models.dart';

typedef StepReport = void Function(double progress, String title);

String errorText(Object error) => error is CoreError ? error.message : '$error';

class Collected {
  Collected({
    required this.interfaces,
    required this.routes,
    required this.firewall,
  });

  final List<NetInterface> interfaces;
  final List<RouteRow> routes;
  final Map<String, UciSection>? firewall;

  late final NetInterface? uplink = _pickUplink();

  RouteRow? get defaultRoute {
    for (final route in routes) {
      if (route.isDefault) return route;
    }
    return null;
  }

  bool get hasDefaultRoute => defaultRoute != null || _gw(uplink) != null;

  List<String> get gateways {
    final out = <String>[];
    for (final i in interfaces) {
      final gw = _gw(i);
      if (gw != null && !gw.contains(':') && !out.contains(gw)) out.add(gw);
    }
    for (final r in routes) {
      final gw = r.gateway;
      if (r.isDefault && gw != null && gw != '0.0.0.0' && !out.contains(gw)) {
        out.add(gw);
      }
    }
    return out;
  }

  bool get ipv6Configured => interfaces.any(
    (i) => i.ipv6.any((a) {
      final lower = a.toLowerCase();
      return !lower.startsWith('fe80:') && lower.split('/').first != '::1';
    }),
  );

  Iterable<UciSection> _sections(String type) =>
      (firewall?.values ?? const <UciSection>[]).where((s) => s.type == type);

  bool get forwardingAllowed {
    final lanToWan = _sections('forwarding').where(
      (s) =>
          s.option('src') == 'lan' &&
          (s.option('dest') == 'wan' || s.option('dest') == 'wan6'),
    );
    return lanToWan.isEmpty || lanToWan.any((s) => s.option('enabled') != '0');
  }

  Iterable<UciSection> get _wanZones => _sections(
    'zone',
  ).where((s) => s.option('name') == 'wan' || s.option('name') == 'wan6');

  bool get masqueradeOff => _wanZones.any((s) {
    final masq = s.option('masq');
    return masq != null && masq != '1' && masq != 'true';
  });

  bool get mssClamping => _wanZones.any((s) {
    final fix = s.option('mtu_fix');
    return fix == '1' || fix == 'true';
  });

  static String? _gw(NetInterface? i) {
    final gw = i?.gateway?.trim();
    return gw == null || gw.isEmpty ? null : gw;
  }

  NetInterface? _pickUplink() {
    final candidates = <NetInterface>[];
    for (final i in interfaces) {
      final name = i.name ?? '';
      if (name == 'loopback' || name == 'lan' || name == 'br-lan') continue;
      final named =
          name.startsWith('wan') ||
          name.startsWith('wwan') ||
          name.startsWith('lte') ||
          name.startsWith('modem') ||
          name.contains('uplink');
      final addressed = i.ipv4.isNotEmpty || i.ipv6.isNotEmpty;
      if (_gw(i) != null || i.wan == true || (named && addressed)) {
        candidates.add(i);
      }
    }
    if (candidates.isNotEmpty) {
      int rank(NetInterface i) =>
          (i.up == true ? 0 : 2) + (_gw(i) != null ? 0 : 1);
      final ordered = [for (final (index, i) in candidates.indexed) (index, i)]
        ..sort((a, b) {
          final byRank = rank(a.$2).compareTo(rank(b.$2));
          return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
        });
      return ordered.first.$2;
    }
    final iface = defaultRoute?.iface;
    if (iface == null) return null;
    for (final i in interfaces) {
      if (i.name == iface || i.device == iface) return i;
    }
    return null;
  }
}

const _skippedTitles = [
  ('wan_interface_state', 'Checking the internet connection'),
  ('default_route_verification', 'Checking the way out'),
  ('gateway_reachability', "Checking your provider's equipment"),
  ('dns_resolution', 'Checking website names'),
  ('ipv4_external_reachability', 'Reaching the internet'),
  ('ipv6_external_reachability', 'Reaching the internet over IPv6'),
  ('client_forwarding_policy', 'Checking the firewall'),
  ('path_mtu_check', 'Checking packet size'),
];

const _ipv4Targets = ['1.1.1.1', '8.8.8.8', '9.9.9.9'];
const _ipv6Targets = ['2606:4700:4700::1111', '2001:4860:4860::8888'];
const _mtuSizes = [1472, 1464, 1452, 1432, 1400, 1300];

class _Stopped implements Exception {}

Future<(T?, Object?)> _settle<T>(Future<T> future) async {
  try {
    return (await future, null);
  } catch (error) {
    return (null, error);
  }
}

String _ms(double? value) => value == null ? 'N/A' : value.toStringAsFixed(1);

class NetCheck {
  NetCheck(
    this.tools, {
    this.onStep,
    bool Function()? stopped,
    this.infoTimeout = const Duration(seconds: 4),
  }) : _stopped = stopped ?? (() => false);

  final Tools tools;
  final StepReport? onStep;
  final bool Function() _stopped;
  final Duration infoTimeout;
  final List<CheckResult> _checks = [];

  void _report(double progress, CheckResult result) {
    _checks.add(result);
    onStep?.call(progress, result.title);
  }

  void _boundary() {
    if (_stopped()) throw _Stopped();
  }

  Future<CheckReport> run() async {
    try {
      return await _run();
    } on _Stopped {
      return CheckReport(
        verdict: CheckStatus.inconclusive,
        headline: 'Stopped before all the checks finished.',
        checks: List.of(_checks),
      );
    }
  }

  Future<Collected> _collect() async {
    final source = tools.source;
    final (network, diagnostics, firewall) = await (
      _settle(source.network()),
      _settle(source.module('diagnostics')),
      _settle(source.module('firewall')),
    ).wait;
    return Collected(
      interfaces: network.$1?.data?.interfaces ?? const [],
      routes: moduleRoutes(diagnostics.$1?.data),
      firewall: firewall.$1?.data?.configs['firewall'],
    );
  }

  Future<CheckReport> _run() async {
    final source = tools.source;
    final (info, infoError) = await _settle(source.info().timeout(infoTimeout));
    if (info == null || infoError != null) {
      _report(
        0.15,
        const CheckResult(
          'router_management_api',
          'Talking to the router',
          CheckStatus.failureConfirmed,
          "Couldn't talk to the router.",
        ),
      );
      for (final (id, title) in _skippedTitles) {
        _checks.add(
          CheckResult(
            id,
            title,
            CheckStatus.notTested,
            "Skipped: The router couldn't be reached.",
          ),
        );
      }
      return CheckReport(
        verdict: CheckStatus.failureConfirmed,
        headline: "Can't talk to the router.",
        checks: List.of(_checks),
        findings: [_routerFinding],
      );
    }
    _report(
      0.15,
      const CheckResult(
        'router_management_api',
        'Talking to the router',
        CheckStatus.healthy,
        'Signed in and answering.',
      ),
    );

    _boundary();
    final net = await _collect();
    _boundary();
    final uplink = net.uplink;
    final gateway = net.gateways.isNotEmpty
        ? net.gateways.first
        : Collected._gw(uplink);
    final gatewayPing = gateway == null ? null : _settle(tools.ping(gateway));
    final lookups = [
      for (final name in const ['openwrt.org', 'google.com'])
        _settle(tools.lookup(name)),
    ];
    final pings4 = [for (final t in _ipv4Targets) _settle(tools.ping(t))];

    _boundary();
    final uplinkCheck = _uplink(uplink);
    _report(0.30, uplinkCheck);

    _report(
      0.45,
      net.hasDefaultRoute
          ? const CheckResult(
              'default_route_verification',
              'Checking the way out',
              CheckStatus.healthy,
              'There is a default route.',
            )
          : const CheckResult(
              'default_route_verification',
              'Checking the way out',
              CheckStatus.failureConfirmed,
              "The router doesn't know where to send internet traffic.",
            ),
    );

    _report(0.55, await _gateway(gateway, gatewayPing, uplink));

    _boundary();
    var resolved = 0;
    for (final lookup in lookups) {
      final (result, _) = await lookup;
      if (result != null && result.success && result.addresses.isNotEmpty) {
        resolved++;
      }
    }
    final names = resolved == 2
        ? const CheckResult(
            'dns_resolution',
            'Checking website names',
            CheckStatus.healthy,
            'Names resolve.',
          )
        : resolved == 1
        ? const CheckResult(
            'dns_resolution',
            'Checking website names',
            CheckStatus.degraded,
            "Some names resolve and some don't.",
          )
        : const CheckResult(
            'dns_resolution',
            'Checking website names',
            CheckStatus.failureConfirmed,
            'No names resolve.',
          );
    _report(0.70, names);

    _boundary();
    final times4 = <double?>[];
    for (final ping in pings4) {
      final (result, _) = await ping;
      _boundary();
      if (result != null && result.received > 0) times4.add(result.avg);
    }
    final ipv4 = _ipv4(times4, names.status == CheckStatus.healthy);
    _report(0.85, ipv4);

    _boundary();
    final ipv6 = await _ipv6(net.ipv6Configured);
    _report(0.90, ipv6);

    _boundary();
    _report(0.95, _forwarding(net));

    _boundary();
    final mtu = ipv4.status == CheckStatus.healthy
        ? await _mtu(net, uplink?.proto)
        : const CheckResult(
            'path_mtu_check',
            'Checking packet size',
            CheckStatus.unsupported,
            "Skipped because the router can't reach the internet.",
          );
    _boundary();
    _report(1.0, mtu);

    final findings = findingsFor(
      _checks,
      wanProto: uplink?.proto,
      wanName: uplink?.name,
      ipv6Configured: net.ipv6Configured,
    );
    final (status, summary) = overallLine(_checks, findings);
    return CheckReport(
      verdict: status,
      headline: summary,
      checks: List.of(_checks),
      findings: findings,
    );
  }

  CheckResult _uplink(NetInterface? uplink) {
    const id = 'wan_interface_state';
    const title = 'Checking the internet connection';
    if (uplink == null) {
      return const CheckResult(
        id,
        title,
        CheckStatus.suspected,
        'No internet connection is set up on the router.',
      );
    }
    final name = uplink.name ?? '';
    final proto = uplink.proto ?? '';
    if (uplink.up != true) {
      return CheckResult(
        id,
        title,
        CheckStatus.failureConfirmed,
        '"$name" is turned off or not connected.',
      );
    }
    if (proto == 'dhcp' && uplink.ipv4.isEmpty) {
      return const CheckResult(
        id,
        title,
        CheckStatus.failureConfirmed,
        "Connected, but the provider didn't give the router an address.",
      );
    }
    if (proto == 'pppoe' && uplink.ipv4.isEmpty && uplink.ipv6.isEmpty) {
      return const CheckResult(
        id,
        title,
        CheckStatus.failureConfirmed,
        "PPPoE hasn't connected.",
      );
    }
    return CheckResult(
      id,
      title,
      CheckStatus.healthy,
      '"$name" is connected ($proto).',
    );
  }

  Future<CheckResult> _gateway(
    String? gateway,
    Future<(PingResult?, Object?)>? ping,
    NetInterface? uplink,
  ) async {
    const id = 'gateway_reachability';
    const title = "Checking your provider's equipment";
    if (gateway == null || ping == null) {
      return uplink?.proto == 'pppoe'
          ? const CheckResult(
              id,
              title,
              CheckStatus.healthy,
              'PPPoE connection, no gateway needed.',
            )
          : const CheckResult(
              id,
              title,
              CheckStatus.inconclusive,
              "Couldn't find your provider's equipment address.",
            );
    }
    final (result, error) = await ping;
    if (result == null) {
      return CheckResult(
        id,
        title,
        CheckStatus.inconclusive,
        "Couldn't test $gateway: ${errorText(error!)}",
      );
    }
    if (result.received > 0) {
      return CheckResult(
        id,
        title,
        CheckStatus.healthy,
        result.avg == null
            ? '$gateway answers.'
            : '$gateway answers in ${_ms(result.avg)} ms.',
      );
    }
    return CheckResult(
      id,
      title,
      CheckStatus.suspected,
      "$gateway didn't answer a ping. Many providers block that.",
    );
  }

  CheckResult _ipv4(List<double?> times, bool namesHealthy) {
    const id = 'ipv4_external_reachability';
    const title = 'Reaching the internet';
    if (times.length == _ipv4Targets.length) {
      final known = times.whereType<double>();
      final fastest = known.isEmpty
          ? null
          : known.reduce((a, b) => a < b ? a : b);
      return CheckResult(
        id,
        title,
        CheckStatus.healthy,
        'Everything answered (fastest ${_ms(fastest)} ms).',
      );
    }
    if (times.isNotEmpty) {
      return CheckResult(
        id,
        title,
        CheckStatus.degraded,
        'Only ${times.length} of 3 test addresses answered.',
      );
    }
    return namesHealthy
        ? const CheckResult(
            id,
            title,
            CheckStatus.healthy,
            'The internet works, but pings are blocked.',
          )
        : const CheckResult(
            id,
            title,
            CheckStatus.failureConfirmed,
            "The router can't reach the internet over IPv4.",
          );
  }

  Future<CheckResult> _ipv6(bool configured) async {
    const id = 'ipv6_external_reachability';
    const title = 'Reaching the internet over IPv6';
    if (!configured) {
      return const CheckResult(
        id,
        title,
        CheckStatus.notApplicable,
        "This network doesn't use IPv6.",
      );
    }
    final pings = [for (final t in _ipv6Targets) _settle(tools.ping(t))];
    var answered = 0;
    for (final ping in pings) {
      final (result, error) = await ping;
      _boundary();
      if (_noPing6(error)) {
        return const CheckResult(
          id,
          title,
          CheckStatus.unsupported,
          "This router can't test IPv6.",
        );
      }
      if (result != null && result.received > 0) answered++;
    }
    if (answered == _ipv6Targets.length) {
      return const CheckResult(id, title, CheckStatus.healthy, 'IPv6 works.');
    }
    if (answered > 0) {
      return CheckResult(
        id,
        title,
        CheckStatus.degraded,
        'Only $answered of 2 IPv6 test addresses answered.',
      );
    }
    return const CheckResult(
      id,
      title,
      CheckStatus.failureConfirmed,
      "IPv6 is set up but can't reach the internet.",
    );
  }

  static bool _noPing6(Object? error) =>
      error is CoreError &&
      (error.kind == CoreErrorKind.methodMissing ||
          error.kind == CoreErrorKind.notFound ||
          error.kind == CoreErrorKind.denied ||
          (error.kind == CoreErrorKind.agent &&
              error.agentCode == AgentErrorCode.unsupported));

  CheckResult _forwarding(Collected net) {
    const id = 'client_forwarding_policy';
    const title = 'Checking the firewall';
    if (!net.forwardingAllowed) {
      return const CheckResult(
        id,
        title,
        CheckStatus.failureConfirmed,
        'The firewall blocks your devices from the internet.',
      );
    }
    if (net.masqueradeOff) {
      return const CheckResult(
        id,
        title,
        CheckStatus.degraded,
        "Address sharing (NAT) is off, so your devices can't get online.",
      );
    }
    return const CheckResult(
      id,
      title,
      CheckStatus.healthy,
      'The firewall lets your devices out.',
    );
  }

  Future<CheckResult> _mtu(Collected net, String? proto) async {
    const id = 'path_mtu_check';
    const title = 'Checking packet size';
    const unclear = CheckResult(
      id,
      title,
      CheckStatus.inconclusive,
      "The packet size test didn't give a clear answer.",
    );
    const fullSize = CheckResult(
      id,
      title,
      CheckStatus.healthy,
      'Full-size packets get through.',
    );
    try {
      int? largest;
      for (final size in _mtuSizes) {
        final (output, code) = await tools.rawPing([
          '-c',
          '1',
          '-W',
          '2',
          '-M',
          'do',
          '-s',
          '$size',
          '1.1.1.1',
        ]);
        _boundary();
        if (code != 0 && usageReply.hasMatch(output)) {
          return await _busyboxMtu(net, proto, unclear, fullSize);
        }
        if (parsePing('1.1.1.1', output, code).received > 0) {
          largest = size;
          break;
        }
      }
      if (largest == null) return unclear;
      if (largest == _mtuSizes.first) return fullSize;
      final mtu = largest + 28;
      return net.mssClamping
          ? CheckResult(
              id,
              title,
              CheckStatus.healthy,
              'The path takes packets up to $mtu bytes and the router adjusts '
              'for it.',
            )
          : CheckResult(
              id,
              title,
              CheckStatus.degraded,
              'Packets over $mtu bytes get lost on the way.',
            );
    } on _Stopped {
      rethrow;
    } catch (_) {
      return const CheckResult(
        id,
        title,
        CheckStatus.unsupported,
        "This router can't run the packet size test.",
      );
    }
  }

  Future<CheckResult> _busyboxMtu(
    Collected net,
    String? proto,
    CheckResult unclear,
    CheckResult fullSize,
  ) async {
    var (output, code) = await tools.rawPing([
      '-c',
      '1',
      '-W',
      '2',
      '-s',
      '1472',
      '1.1.1.1',
    ]);
    _boundary();
    if (code != 0 && usageReply.hasMatch(output)) {
      (output, code) = await tools.rawPing([
        '-c',
        '1',
        '-s',
        '1472',
        '1.1.1.1',
      ]);
      _boundary();
    }
    if (parsePing('1.1.1.1', output, code).received == 0) return unclear;
    if (proto == 'pppoe' && !net.mssClamping) {
      return const CheckResult(
        'path_mtu_check',
        'Checking packet size',
        CheckStatus.degraded,
        'PPPoE without packet size adjustment. Large packets may get lost.',
      );
    }
    return fullSize;
  }
}

const _routerFinding = Finding(
  "Can't Reach the Router",
  "Keystone can't talk to the router. It may be off, restarting, or on a "
      "different network. The other checks couldn't run.",
  CheckStatus.failureConfirmed,
  [
    "Check that this phone is on the router's Wi-Fi.",
    "Check the router's address and password in Manage Routers.",
    'Check that the router is on.',
  ],
);

List<Finding> findingsFor(
  List<CheckResult> checks, {
  String? wanProto,
  String? wanName,
  bool ipv6Configured = false,
}) {
  CheckStatus? of(String id) {
    for (final c in checks) {
      if (c.id == id) return c.status;
    }
    return null;
  }

  const failure = CheckStatus.failureConfirmed;
  const degraded = CheckStatus.degraded;
  const healthy = CheckStatus.healthy;
  if (of('router_management_api') == failure) return const [_routerFinding];
  final out = <Finding>[];
  final uplink = of('wan_interface_state');
  final names = of('dns_resolution');
  final ipv4 = of('ipv4_external_reachability');
  final ipv6 = of('ipv6_external_reachability');
  if (uplink == failure) {
    out.add(switch (wanProto) {
      'pppoe' => Finding(
        "PPPoE Isn't Connected",
        'The active WAN interface (${wanName ?? 'pppoe-wan'}) is configured '
            "for PPPoE, but it hasn't connected. The username or password may "
            'be wrong, the modem may not be in bridge mode, or your provider '
            'may be down.',
        failure,
        const [
          'Check the PPPoE username and password.',
          'Check that the modem is in bridge mode and connected.',
          'Ask your provider if the line is working.',
        ],
      ),
      'dhcp' => Finding(
        'No Address From Your Provider',
        'The active WAN interface (${wanName ?? 'wan'}) is set to DHCP, but '
            'nothing gave it an address. Check the cable and the modem.',
        failure,
        const [
          "Check the cable from the router's internet port to the modem.",
          'Turn the modem off and on, then wait 2 minutes.',
          'Ask your provider if it needs a VLAN or a certain MAC address.',
        ],
      ),
      _ => Finding(
        'Internet Connection Is Down',
        "The internet connection (${wanName ?? 'wan'}) is down and there's no "
            'other one.',
        failure,
        const [
          'Check the cable in the internet port.',
          'Check that the modem is on.',
          'Check the internet settings under Interfaces.',
        ],
      ),
    });
  }
  if (of('default_route_verification') == failure) {
    out.add(
      const Finding(
        'No Way Out to the Internet',
        "The router doesn't know where to send internet traffic.",
        failure,
        [
          'Check that the WAN interface has a gateway.',
          'With several WANs or policy routing, check the metrics and rules.',
        ],
      ),
    );
  }
  if (ipv4 == healthy && (names == failure || names == degraded)) {
    out.add(
      const Finding(
        "Website Names Don't Work",
        "The router reaches the internet, but website names don't turn into "
            "addresses, so sites won't open.",
        failure,
        [
          'Check the DNS servers in DHCP & DNS.',
          'If you set your own DNS servers, check that they answer.',
          "If you use AdGuard Home or NextDNS, check that it's running.",
          'Clear the name cache and try again.',
        ],
      ),
    );
  }
  if (uplink == healthy && ipv4 == failure && names != healthy) {
    out.add(
      const Finding(
        'Your Provider Seems Down',
        'The router is connected and has an address, but nothing on the '
            'internet answers. The problem is probably at your provider.',
        failure,
        [
          'Restart the modem.',
          'Check if your provider has an outage.',
          'Check that your account is paid and active.',
        ],
      ),
    );
  }
  if (ipv6Configured &&
      (ipv6 == failure || ipv6 == degraded) &&
      ipv4 == healthy) {
    out.add(
      const Finding(
        "IPv6 Isn't Working (IPv4 Is Fine)",
        "IPv4 works but IPv6 doesn't. Devices may be slow to connect while "
            'they try IPv6 first.',
        degraded,
        [
          'Check the IPv6 settings under Interfaces.',
          'Ask your provider if it supports IPv6.',
          "If it doesn't, turn IPv6 off on the WAN.",
        ],
      ),
    );
  }
  if (ipv4 == healthy && of('client_forwarding_policy') == failure) {
    out.add(
      const Finding(
        'Your Devices Are Blocked',
        'The router has internet, but the firewall stops your devices from '
            'using it.',
        failure,
        [
          'In Firewall, allow forwarding from the "lan" zone to the "wan" zone.',
          'Turn on address sharing (NAT) for the WAN zone.',
        ],
      ),
    );
  }
  if (of('path_mtu_check') == degraded) {
    out.add(
      const Finding(
        "Large Packets Don't Get Through",
        'Large packets get lost on the way. Pages may load slowly and VPNs may '
            'stall.',
        degraded,
        [
          'Turn on "MSS clamping" for the wan zone in Firewall.',
          'If you use PPPoE, set the MTU to 1492.',
        ],
      ),
    );
  }
  return out;
}

(CheckStatus, String) overallLine(
  List<CheckResult> checks,
  List<Finding> findings,
) {
  if (checks.isEmpty) {
    return (
      CheckStatus.notTested,
      'Nothing checked yet. Tap "Check everything" to start.',
    );
  }
  CheckStatus? of(String id) {
    for (final c in checks) {
      if (c.id == id) return c.status;
    }
    return null;
  }

  if (of('router_management_api') == CheckStatus.failureConfirmed) {
    return (CheckStatus.failureConfirmed, "Can't talk to the router.");
  }
  for (final f in findings) {
    if (f.status == CheckStatus.failureConfirmed) return (f.status, f.title);
  }
  for (final f in findings) {
    if (f.status == CheckStatus.degraded || f.status == CheckStatus.suspected) {
      return (f.status, f.title);
    }
  }
  if (of('ipv4_external_reachability') == CheckStatus.healthy &&
      of('dns_resolution') == CheckStatus.healthy) {
    return (CheckStatus.healthy, 'The internet works.');
  }
  if (checks.any((c) => c.status == CheckStatus.failureConfirmed)) {
    return (CheckStatus.failureConfirmed, 'At least one check failed.');
  }
  if (checks.any((c) => c.status == CheckStatus.degraded)) {
    return (CheckStatus.degraded, 'The internet partly works.');
  }
  return (
    CheckStatus.inconclusive,
    "The checks didn't give a clear answer. See each one below.",
  );
}
