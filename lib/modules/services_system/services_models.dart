// SPDX-License-Identifier: GPL-3.0-or-later

class RouterService {
  const RouterService({
    required this.name,
    required this.enabled,
    required this.running,
  });

  final String name;
  final bool enabled;
  final bool running;
}

final _cronField = RegExp(r'^[0-9A-Za-z*/,-]+$');

class CronLine {
  const CronLine({
    required this.expression,
    required this.command,
    required this.off,
    required this.raw,
  });

  factory CronLine.parse(String line) {
    final raw = line.trim();
    final off = raw.startsWith('#');
    final body = off ? raw.replaceFirst(RegExp(r'^#+\s*'), '') : raw;
    final parts = body.split(RegExp(r'\s+'));
    if (parts.first.startsWith('@') && parts.length > 1) {
      return CronLine(
        expression: parts.first,
        command: body.substring(parts.first.length).trim(),
        off: off,
        raw: raw,
      );
    }
    if (parts.length < 6) {
      return CronLine(expression: '', command: body, off: off, raw: raw);
    }
    var rest = body;
    for (var i = 0; i < 5; i++) {
      rest = rest.trimLeft().substring(parts[i].length);
    }
    return CronLine(
      expression: parts.take(5).join(' '),
      command: rest.trim(),
      off: off,
      raw: raw,
    );
  }

  final String expression;
  final String command;
  final bool off;
  final String raw;

  bool get isTask {
    if (!off) return true;
    if (expression.startsWith('@')) return true;
    return expression.isNotEmpty &&
        expression.split(' ').every(_cronField.hasMatch);
  }

  String get line => expression.isEmpty
      ? '${off ? '# ' : ''}$command'
      : '${off ? '# ' : ''}$expression $command';

  CronLine turned(bool on) =>
      CronLine(expression: expression, command: command, off: !on, raw: raw);
}

String cronText(List<CronLine> lines) {
  final kept = [
    for (final l in lines)
      if (l.line.trim().isNotEmpty) l.line.trim(),
  ];
  return kept.isEmpty ? '' : '${kept.join('\n')}\n';
}

const cronPresets = [
  '*/5 * * * *',
  '*/15 * * * *',
  '0 * * * *',
  '0 0 * * *',
  '0 4 * * *',
  '0 0 * * 1-5',
  '0 0 * * 0',
  '0 0 1 * *',
];

const _cronFields = [
  ('Minute', 0, 59),
  ('Hour', 0, 23),
  ('Day of Month', 1, 31),
  ('Month', 1, 12),
  ('Day of Week', 0, 7),
];

String? cronProblem(String expression) {
  final text = expression.trim();
  if (text.isEmpty) return 'Enter a schedule.';
  final parts = text.split(RegExp(r'\s+'));
  if (parts.length != _cronFields.length) {
    return 'A schedule has 5 parts: minute, hour, day of month, month, day of week.';
  }
  for (var i = 0; i < parts.length; i++) {
    final (name, low, high) = _cronFields[i];
    final problem = _cronPartProblem(parts[i], name, low, high);
    if (problem != null) return problem;
  }
  return null;
}

String? _cronPartProblem(String part, String name, int low, int high) {
  if (part == '*') return null;
  if (part.contains('/')) {
    final halves = part.split('/');
    if (halves.length != 2) return '$name: a step looks like */5.';
    final step = int.tryParse(halves[1]);
    if (step == null || step <= 0) {
      return '$name: the step must be a number above 0.';
    }
    return halves[0] == '*'
        ? null
        : _cronPartProblem(halves[0], name, low, high);
  }
  if (part.contains(',')) {
    return part
        .split(',')
        .map((p) => _cronPartProblem(p, name, low, high))
        .firstWhere((p) => p != null, orElse: () => null);
  }
  if (part.contains('-')) {
    final ends = part.split('-');
    if (ends.length != 2) return '$name: a range looks like 1-5.';
    final from = int.tryParse(ends[0]), to = int.tryParse(ends[1]);
    if (from == null || to == null) return '$name: a range needs two numbers.';
    if (from < low || from > high || to < low || to > high) {
      return '$name: use $low to $high.';
    }
    if (from > to) return '$name: the range starts after it ends.';
    return null;
  }
  final value = int.tryParse(part);
  if (value == null) return '$name: only numbers, *, , - and / are allowed.';
  if (value < low || value > high) return '$name: use $low to $high.';
  return null;
}

class DdnsService {
  const DdnsService(
    this.id,
    this.label, {
    required this.user,
    required this.password,
    required this.domain,
    required this.host,
  });

  final String id;
  final String label;
  final String user;
  final String password;
  final String domain;
  final String host;

  bool get custom => id == 'custom';
}

const ddnsServices = [
  DdnsService(
    'cloudflare.com-v4',
    'Cloudflare (v4 API)',
    user: 'Cloudflare Email or "Bearer" (if using API Token)',
    password: 'Global API Key or Scoped API Token',
    domain: 'Zone or domain name e.g. example.com',
    host: 'Full hostname to update e.g. home.example.com',
  ),
  DdnsService(
    'no-ip.com',
    'No-IP.com',
    user: 'No-IP Account Username or Email',
    password: 'No-IP Account Password or DDNS Key',
    domain: 'Full hostname e.g. myrouter.ddns.net',
    host: 'Full hostname e.g. myrouter.ddns.net',
  ),
  DdnsService(
    'duckdns.org',
    'DuckDNS.org',
    user: 'Optional (set to "token" or leave blank)',
    password: 'DuckDNS Account Token',
    domain: 'DuckDNS Subdomain e.g. myrouter (without .duckdns.org)',
    host: 'Full hostname e.g. myrouter.duckdns.org',
  ),
  DdnsService(
    'dyndns.org',
    'DynDNS.org',
    user: 'DynDNS Username',
    password: 'DynDNS Password or Update Token',
    domain: 'Registered DynDNS Hostname',
    host: 'Registered DynDNS Hostname',
  ),
  DdnsService(
    'freedns.afraid.org',
    'FreeDNS (afraid.org)',
    user: 'FreeDNS User ID or Token',
    password: 'FreeDNS Password or Direct Token Key',
    domain: 'FreeDNS Domain e.g. myhost.mooo.com',
    host: 'FreeDNS Domain e.g. myhost.mooo.com',
  ),
  DdnsService(
    'godaddy.com',
    'GoDaddy.com',
    user: 'GoDaddy API Key',
    password: 'GoDaddy API Secret',
    domain: 'Domain Name e.g. example.com',
    host: 'Full FQDN e.g. home.example.com',
  ),
  DdnsService(
    'custom',
    'Custom Update URL / Script',
    user: 'Optional Auth Username / Header',
    password: 'Optional Auth Password / Key',
    domain: 'Target Domain Name',
    host: 'Target Lookup Hostname',
  ),
];

bool _yes(Object? v, bool fallback) {
  if (v == null) return fallback;
  return const {'1', 'true', 'yes', 'on'}.contains('$v'.toLowerCase());
}

class DdnsName {
  const DdnsName({
    required this.name,
    this.enabled = true,
    this.service = 'cloudflare.com-v4',
    this.lookupHost = '',
    this.domain = '',
    this.username = '',
    this.password = '',
    this.interface = 'wan',
    this.ipSource = 'web',
    this.ipNetwork = 'wan',
    this.ipInterface = '',
    this.ipUrl = 'http://checkip.dyndns.com',
    this.updateUrl = '',
    this.updateScript = '',
    this.https = true,
    this.checkInterval = 10,
    this.checkUnit = 'minutes',
    this.forceInterval = 24,
    this.forceUnit = 'hours',
  });

  factory DdnsName.read(String name, Map<String, Object?> o) {
    String s(String k, String d) {
      final v = o[k];
      return v is String && v.isNotEmpty ? v : d;
    }

    return DdnsName(
      name: name,
      enabled: _yes(o['enabled'], true),
      service: s('service_name', 'cloudflare.com-v4'),
      lookupHost: s('lookup_host', ''),
      domain: s('domain', ''),
      username: s('username', ''),
      password: s('password', '') == '__set__' ? '' : s('password', ''),
      interface: s('interface', 'wan'),
      ipSource: s('ip_source', 'web'),
      ipNetwork: s('ip_network', 'wan'),
      ipInterface: s('ip_interface', ''),
      ipUrl: s('ip_url', 'http://checkip.dyndns.com'),
      updateUrl: s('update_url', ''),
      updateScript: s('update_script', ''),
      https: _yes(o['use_https'], true),
      checkInterval: int.tryParse(s('check_interval', '')) ?? 10,
      checkUnit: s('check_unit', 'minutes'),
      forceInterval: int.tryParse(s('force_interval', '')) ?? 24,
      forceUnit: s('force_unit', 'hours'),
    );
  }

  final String name;
  final bool enabled;
  final String service;
  final String lookupHost;
  final String domain;
  final String username;
  final String password;
  final String interface;
  final String ipSource;
  final String ipNetwork;
  final String ipInterface;
  final String ipUrl;
  final String updateUrl;
  final String updateScript;
  final bool https;
  final int checkInterval;
  final String checkUnit;
  final int forceInterval;
  final String forceUnit;

  String get title => domain.isEmpty ? name : domain;

  Map<String, Object?> values({bool withPassword = true}) => {
    'enabled': enabled ? '1' : '0',
    'service_name': service,
    'lookup_host': lookupHost,
    'domain': domain,
    'username': username,
    if (withPassword) 'password': password,
    'interface': interface,
    'ip_source': ipSource,
    'ip_network': ipNetwork,
    'use_https': https ? '1' : '0',
    'check_interval': '$checkInterval',
    'check_unit': checkUnit,
    'force_interval': '$forceInterval',
    'force_unit': forceUnit,
    if (ipSource == 'web') 'ip_url': ipUrl,
    if (ipSource == 'interface') 'ip_interface': ipInterface,
    if (service == 'custom' && updateUrl.isNotEmpty) 'update_url': updateUrl,
    if (service == 'custom' && updateScript.isNotEmpty)
      'update_script': updateScript,
  };

  DdnsName edit({
    String? name,
    bool? enabled,
    String? interface,
    String? ipSource,
    String? ipNetwork,
    String? ipInterface,
    String? password,
  }) => DdnsName(
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    service: service,
    lookupHost: lookupHost,
    domain: domain,
    username: username,
    password: password ?? this.password,
    interface: interface ?? this.interface,
    ipSource: ipSource ?? this.ipSource,
    ipNetwork: ipNetwork ?? this.ipNetwork,
    ipInterface: ipInterface ?? this.ipInterface,
    ipUrl: ipUrl,
    updateUrl: updateUrl,
    updateScript: updateScript,
    https: https,
    checkInterval: checkInterval,
    checkUnit: checkUnit,
    forceInterval: forceInterval,
    forceUnit: forceUnit,
  );
}

class DdnsState {
  const DdnsState({
    this.installed = false,
    this.on = false,
    this.hasGlobal = false,
    this.names = const [],
  });

  final bool installed;
  final bool on;
  final bool hasGlobal;
  final List<DdnsName> names;

  String freeName() {
    final taken = {for (final n in names) n.name};
    if (!taken.contains('myddns_ipv4')) return 'myddns_ipv4';
    var i = 2;
    while (taken.contains('myddns_ipv4_$i')) {
      i++;
    }
    return 'myddns_ipv4_$i';
  }
}
