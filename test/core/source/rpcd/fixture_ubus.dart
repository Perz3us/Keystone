import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/rpcd_source.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';

const String routerDir = 'test/fixtures/router';

class Call {
  Call(this.object, this.method, this.params);

  final String object;
  final String method;
  final Map<String, Object?> params;

  String get key => '$object.$method';

  @override
  String toString() => '$key ${jsonEncode(params)}';
}

String _slug(String path) {
  final replaced = path.replaceAll('/', '_').replaceAll(':', '_');
  return replaced.startsWith('_') ? replaced.substring(1) : replaced;
}

String _readName(String path) {
  final metrics = RegExp(r'^/tmp/5gmodem/metrics_(.+)\.(json|stamp)$');
  final m = metrics.firstMatch(path);
  if (m != null) {
    return '5gmodem_metrics_${m.group(1)}${m.group(2) == 'stamp' ? '_stamp' : ''}';
  }
  final zone = RegExp(r'^/sys/class/thermal/(thermal_zone\d+)/(temp|type)$');
  final z = zone.firstMatch(path);
  if (z != null) return '${z.group(1)}_${z.group(2)}';
  final hw = RegExp(r'^/sys/class/hwmon/(hwmon\d+)/(.+)$').firstMatch(path);
  if (hw != null) return '${hw.group(1)}_${hw.group(2)}';
  final led = RegExp(r'^/sys/class/leds/(.+)/brightness$').firstMatch(path);
  if (led != null) return 'led_${_slug(led.group(1)!)}_brightness';
  switch (path) {
    case '/tmp/resolv.conf.d/resolv.conf.auto':
      return 'resolv.conf.auto';
    case '/proc/sys/net/netfilter/nf_conntrack_count':
      return 'nf_conntrack_count';
    case '/proc/sys/net/netfilter/nf_conntrack_max':
      return 'nf_conntrack_max';
  }
  return _slug(path);
}

String _execName(String command, List<Object?> params) {
  final args = params.join(' ');
  if (command.endsWith('/ip')) return 'ip_neigh';
  if (command == '/bin/df') return 'df';
  if (command == '/usr/sbin/nlbw') return 'nlbw';
  if (command == '/bin/ls') return 'ls_init.d';
  if (command == '/sbin/logread') return 'logread';
  if (command == '/bin/dmesg') return 'dmesg';
  if (command == '/bin/top') return 'top';
  if (command == '/sbin/block') return 'block_info';
  if (command == '/sbin/sysupgrade') return 'sysupgrade_l';
  if (command == '/usr/bin/wg') return 'wg_dump';
  if (command == '/bin/ping') return 'ping';
  if (command == '/usr/bin/iwinfo') return 'iwinfo_${params.first}_assoclist';
  if (command == '/usr/bin/mmcli') {
    if (args == '-L -J') return 'mmcli_L';
    return args.contains('--signal-get') ? 'mmcli_m0_signal' : 'mmcli_m0';
  }
  if (command == '/bin/sh') return 'modem_ctrl_${params[1]}';
  return _slug(command);
}

String fixtureName(String object, String method, Map<String, Object?> p) {
  if (object == 'iwinfo' && p['device'] != null) {
    return 'iwinfo__$method${method == 'devices' ? '' : '__${p['device']}'}';
  }
  if (object == 'uci' && method == 'get') return 'uci__get__${p['config']}';
  if (object == 'luci' && method == 'getSwconfigPortState') {
    return 'luci__getSwconfigPortState__${p['switch']}';
  }
  if (object == 'file') {
    final path = '${p['path']}';
    switch (method) {
      case 'stat':
        return 'file__stat__${_slug(path)}';
      case 'read':
        return 'file__read__${_readName(path)}';
      case 'list':
        final hw = RegExp(r'^/sys/class/hwmon/(hwmon\d+)$').firstMatch(path);
        return 'file__list__${hw?.group(1) ?? _slug(path)}';
      case 'exec':
        return 'file__exec__${_execName('${p['command']}', p['params'] as List)}';
    }
  }
  return '${object}__$method';
}

class FixtureUbus implements Ubus {
  FixtureUbus({
    this.overlays = const <String>[],
    Map<String, int>? statuses,
    Map<String, List<String>>? sequences,
    Map<String, Object?>? inline,
    this.delay,
  }) : statuses = statuses ?? <String, int>{},
       sequences = sequences ?? defaultSequences(),
       inline = inline ?? <String, Object?>{};

  static Map<String, List<String>> defaultSequences() => {
    'file__read__proc_stat': [
      'file__read__proc_stat',
      'file__read__proc_stat__2',
    ],
  };

  final List<String> overlays;
  final Map<String, int> statuses;
  final Map<String, List<String>> sequences;
  final Map<String, Object?> inline;
  final Duration? delay;
  final List<Call> log = <Call>[];
  final Map<String, int> _counts = <String, int>{};
  int inFlight = 0;
  int maxInFlight = 0;
  Map<String, Object?>? _list;

  List<String> get _dirs => <String>[
    for (final o in overlays) '$routerDir/$o',
    '$routerDir/aw1000',
  ];

  Object? _load(String name, String object, String method) {
    if (inline.containsKey(name)) return inline[name];
    for (final dir in _dirs) {
      for (final candidate in [
        name,
        '${object}__${method}__ALL',
        '${object}__ALL',
      ]) {
        if (candidate != name && dir.endsWith('aw1000')) continue;
        final file = File('$dir/$candidate.json');
        if (file.existsSync()) return jsonDecode(file.readAsStringSync());
      }
    }
    return null;
  }

  Map<String, Object?> get _objects {
    if (_list != null) return _list!;
    final loaded = _load('list__all', 'list', 'all');
    return _list = (loaded as Map).cast<String, Object?>();
  }

  Future<T> _track<T>(Future<T> Function() body) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      if (delay != null) await Future<void>.delayed(delay!);
      return await body();
    } finally {
      inFlight--;
    }
  }

  CoreError? _statusFor(String key, String name) {
    final status = statuses[name] ?? statuses[key] ?? statuses['*'];
    return status == null ? null : CoreError.fromUbusStatus(status);
  }

  @override
  Future<Map<String, Object?>> call(
    String object,
    String method,
    Map<String, Object?> params, {
    Duration? timeout,
  }) {
    final call = Call(object, method, params);
    log.add(call);
    return _track(() async {
      var name = fixtureName(object, method, params);
      final sequence = sequences[name];
      if (sequence != null) {
        final n = _counts[name] = (_counts[name] ?? 0) + 1;
        name = sequence[(n - 1).clamp(0, sequence.length - 1)];
      }
      final forced = _statusFor(call.key, name);
      if (forced != null) throw forced;
      if (!_objects.containsKey(object)) throw CoreError.notFound();
      final data = _load(name, object, method);
      if (data == null) throw CoreError.notFound();
      final map = (data as Map).cast<String, Object?>();
      final status = map['_status'];
      if (status is int) throw CoreError.fromUbusStatus(status);
      return map;
    });
  }

  @override
  Future<Map<String, Object?>> list(String object) {
    log.add(Call('list', object, const {}));
    return _track(() async {
      final forced = _statusFor('list.$object', 'list__$object');
      if (forced != null) throw forced;
      if (object == '*') return _objects;
      final methods = _objects[object];
      if (methods is! Map) throw CoreError.notFound();
      return methods.cast<String, Object?>();
    });
  }

  List<Call> calls(String key) => log.where((c) => c.key == key).toList();
}

RpcdSource sourceFor(FixtureUbus ubus, {DateTime Function()? clock}) =>
    RpcdSource(ubus, clock: clock ?? () => DateTime.utc(2026, 11, 28));

const Set<String> _allowedCalls = <String>{
  'system.board',
  'system.info',
  'network.interface.dump',
  'network.device.status',
  'network.wireless.status',
  'iwinfo.devices',
  'iwinfo.info',
  'iwinfo.assoclist',
  'iwinfo.freqlist',
  'luci-rpc.getDHCPLeases',
  'luci-rpc.getHostHints',
  'luci.getMountPoints',
  'luci.getFeatures',
  'luci.getSwconfigPortState',
  'luci.getCPUUsage',
  'luci.bandix.getStatus',
  'keystone.history.info',
  'keystone.devices.usage',
  'qmodem.cell_info',
  'qmodem.get_current_band',
  'uci.configs',
  'uci.get',
  'file.list',
  'file.read',
  'file.stat',
  'file.exec',
  'session.access',
  'service.list',
  'fxs.status',
  'modem-sip.status',
  'list.*',
};

final List<RegExp> _allowedExec = <RegExp>[
  RegExp(r'^/(usr/)?s?bin/ip -s neigh show$'),
  RegExp(r'^/usr/bin/iwinfo [\w.-]+ assoclist$'),
  RegExp(r'^/bin/df -k$'),
  RegExp(r'^/bin/ls /etc/init\.d$'),
  RegExp(r'^/usr/bin/wg show all dump$'),
  RegExp(r'^/usr/sbin/tailscale status --json$'),
  RegExp(r'^/sbin/sysupgrade -l$'),
  RegExp(r'^/usr/sbin/fw_printenv $'),
  RegExp(r'^/sbin/logread -l \d+$'),
  RegExp(r'^/bin/dmesg $'),
  RegExp(r'^/bin/top -b -n 1$'),
  RegExp(r'^/sbin/block info$'),
  RegExp(r'^/usr/bin/mmcli (-L -J|-m \d+ -J|-m \d+ --signal-get -J)$'),
  RegExp(
    r'^/bin/sh /usr/share/qmodem/modem_ctrl\.sh (cell_info|get_current_band) [\w-]+$',
  ),
  RegExp(r'^/usr/sbin/nlbw -c json -g mac$'),
  RegExp(r'^\S*AdGuardHome --version$'),
  RegExp(r'^/bin/ping6? (-6 )?-c \d+ -W 2 [A-Za-z0-9.:-]+$'),
  RegExp(r'^/usr/bin/traceroute -q 1 -w 1 -m 15 [A-Za-z0-9.:-]+$'),
  RegExp(r'^/bin/traceroute -q 1 -w 1 -m 15 [A-Za-z0-9.:-]+$'),
  RegExp(r'^/usr/bin/nslookup [A-Za-z0-9.:-]+$'),
];

void expectReadOnly(FixtureUbus ubus) {
  for (final call in ubus.log) {
    final key = call.object == 'list' ? 'list.*' : call.key;
    final hostapd =
        call.object.startsWith('hostapd.') && call.method == 'get_clients';
    expect(_allowedCalls.contains(key) || hostapd, isTrue, reason: '$call');
    if (key == 'file.exec') {
      final line =
          '${call.params['command']} ${(call.params['params'] as List).join(' ')}';
      expect(_allowedExec.any((r) => r.hasMatch(line)), isTrue, reason: line);
      expect(call.params.keys.toSet(), {'command', 'params'});
    }
  }
}

Map<String, Object?>? _schemaCache;

Map<String, Object?> _schema() => _schemaCache ??=
    (jsonDecode(File('test/fixtures/agent_schema.json').readAsStringSync())
            as Map)
        .cast<String, Object?>();

void _validate(Object? schema, Object? value, String path) {
  if (schema is! Map) return;
  final ref = schema[r'$ref'];
  if (ref is String) {
    final defs = (_schema()[r'$defs'] as Map).cast<String, Object?>();
    _validate(defs[ref.split('/').last], value, path);
    return;
  }
  final type = schema['type'];
  if (type != null) {
    final ok = switch (type) {
      'object' => value is Map,
      'array' => value is List,
      'string' => value is String,
      'integer' =>
        value is int || (value is double && value == value.truncate()),
      'number' => value is num,
      'boolean' => value is bool,
      _ => true,
    };
    expect(
      ok,
      isTrue,
      reason: '$path should be $type but is ${value.runtimeType}',
    );
  }
  final values = schema['enum'];
  if (values is List) {
    expect(values, contains(value), reason: '$path not in enum');
  }
  if (value is Map) {
    for (final key in (schema['required'] as List? ?? const [])) {
      expect(value.containsKey(key), isTrue, reason: '$path missing $key');
    }
    final props = schema['properties'] as Map? ?? const {};
    final extra = schema['additionalProperties'];
    value.forEach((key, item) {
      if (props.containsKey(key)) {
        _validate(props[key], item, '$path.$key');
      } else if (extra is Map) {
        _validate(extra, item, '$path.$key');
      }
    });
  }
  if (value is List && schema['items'] != null) {
    for (var i = 0; i < value.length; i++) {
      _validate(schema['items'], value[i], '$path[$i]');
    }
  }
}

void expectSchema(
  Map<String, Object?> data,
  String def, {
  List<String> present = const <String>[],
}) {
  _validate({r'$ref': '#/\$defs/$def'}, data, def);
  expect(data.keys, containsAll(present));
}

void expectNoJunk(Object? node) {
  if (node is Map) {
    node.forEach((key, value) {
      expect(value, isNotNull, reason: 'null at $key');
      if (value is String) {
        expect(value.trim(), isNotEmpty, reason: 'empty at $key');
      }
      expectNoJunk(value);
    });
  } else if (node is List) {
    node.forEach(expectNoJunk);
  }
}

typedef RevCall =
    Future<Reply<Object>> Function(RpcdSource source, String? rev);

void commonTests(
  String name,
  RevCall call, {
  bool allFail = true,
  bool counter = false,
  List<String> overlays = const <String>[],
}) {
  group('$name common', () {
    test('rev and same', () async {
      final first = await call(
        sourceFor(FixtureUbus(overlays: overlays)),
        null,
      );
      final second = await call(
        sourceFor(FixtureUbus(overlays: overlays)),
        null,
      );
      expect(first.rev, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(second.rev, first.rev);
      final same = await call(
        sourceFor(FixtureUbus(overlays: overlays)),
        first.rev,
      );
      expect(same.same, isTrue);
      expect(same.data, isNull);
      expect(same.origin, Origin.rpcd);
    });

    if (counter) {
      test('a changed counter gives a new rev', () async {
        final first = await call(
          sourceFor(FixtureUbus(overlays: overlays)),
          null,
        );
        final moved = FixtureUbus(
          overlays: overlays,
          sequences: {
            ...FixtureUbus.defaultSequences(),
            'system__info': ['system__info__2'],
          },
        );
        final second = await call(sourceFor(moved), null);
        expect(second.rev, isNot(first.rev));
      });
    }

    if (allFail) {
      test('all sources failing throws the first error', () async {
        final ubus = FixtureUbus(overlays: overlays, statuses: {'*': 7});
        await expectLater(
          call(sourceFor(ubus), null),
          throwsA(
            isA<CoreError>().having(
              (e) => e.kind,
              'kind',
              CoreErrorKind.timeout,
            ),
          ),
        );
        expectReadOnly(ubus);
      });
    }

    test('at most 4 calls in flight and read-only', () async {
      final ubus = FixtureUbus(
        overlays: overlays,
        delay: const Duration(milliseconds: 2),
      );
      await call(sourceFor(ubus), null);
      expect(ubus.maxInFlight, lessThanOrEqualTo(4));
      expect(ubus.maxInFlight, greaterThan(1));
      expectReadOnly(ubus);
    });
  });
}
