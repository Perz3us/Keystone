import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/source/rpcd/info.dart';
import 'package:keystone/core/source/rpcd/modem.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

(int, int)? _cpuLine(String text) {
  for (final line in text.split('\n')) {
    if (!line.startsWith('cpu ')) continue;
    final values = line
        .trim()
        .split(RegExp(r'\s+'))
        .skip(1)
        .map(int.tryParse)
        .whereType<int>()
        .toList();
    if (values.length < 4) return null;
    final total = values.take(8).fold<int>(0, (a, b) => a + b);
    final idle = values[3] + (values.length > 4 ? values[4] : 0);
    return (total - idle, total);
  }
  return null;
}

Future<double?> _luciCpu(Rpc rpc) async {
  if (!await rpc.has('luci')) return null;
  final reply = await rpc.opt(() => rpc.call('luci', 'getCPUUsage'));
  final match = RegExp(r'^\s*(\d+)').firstMatch('${reply?['cpuusage'] ?? ''}');
  return match == null ? null : double.parse(match.group(1)!);
}

Future<double?> _cpuPct(Rpc rpc) async {
  final state = rpc.state;
  final now = rpc.clock();
  final previous = state.cpu;
  final (first, _) = await rpc.attempt(() => rpc.read('/proc/stat'));
  if (first == null) return _luciCpu(rpc);
  final a = _cpuLine(first);
  if (a == null) return null;
  CpuSample base;
  CpuSample current;
  if (previous != null) {
    final age = now.difference(previous.at).inSeconds;
    if (age >= 1 && age <= 30) {
      base = previous;
      current = CpuSample(now, a.$1, a.$2);
      state.cpu = current;
      return _delta(base, current);
    }
  }
  base = CpuSample(now, a.$1, a.$2);
  await Future<void>.delayed(const Duration(milliseconds: 250));
  final second = await rpc.call('file', 'read', {'path': '/proc/stat'});
  final b = _cpuLine(readString(second['data']) ?? '');
  if (b == null) return null;
  current = CpuSample(rpc.clock(), b.$1, b.$2);
  state.cpu = current;
  return _delta(base, current);
}

double? _delta(CpuSample a, CpuSample b) {
  final total = b.total - a.total;
  if (total <= 0) return null;
  return round1((b.busy - a.busy) / total * 100);
}

Future<int?> _cores(Rpc rpc) async {
  final cached = rpc.state.cores;
  if (cached != null) return cached;
  final text = await rpc.read('/proc/cpuinfo');
  final count = RegExp(
    r'^processor\s*:',
    multiLine: true,
  ).allMatches(text).length;
  if (count == 0) return null;
  return rpc.state.cores = count;
}

class _Sensor {
  const _Sensor(this.path, this.label, this.source);

  final String path;
  final String label;
  final String source;
}

Future<List<_Sensor>> _thermalLayout(Rpc rpc) {
  return rpc.session<List<_Sensor>>('thermal.layout', () async {
    final entries = await rpc.soft(() => rpc.dir('/sys/class/thermal'));
    final zones = entries == null
        ? <String>['thermal_zone0', 'thermal_zone1']
        : <String>[
            for (final e in entries)
              if ((readString(e['name']) ?? '').startsWith('thermal_zone'))
                e['name'] as String,
          ];
    final found = await Future.wait(
      zones.map((zone) async {
        final path = '/sys/class/thermal/$zone/temp';
        if (await rpc.soft(() => rpc.read(path)) == null) return null;
        final type = await rpc.soft(
          () => rpc.read('/sys/class/thermal/$zone/type'),
        );
        return _Sensor(path, cleanText(type) ?? zone, 'thermal');
      }),
    );
    return found.whereType<_Sensor>().toList();
  });
}

Future<List<_Sensor>> _hwmonLayout(Rpc rpc) {
  return rpc.session<List<_Sensor>>('hwmon.layout', () async {
    final entries = await rpc.soft(() => rpc.dir('/sys/class/hwmon'));
    final dirs = entries == null
        ? <String>['hwmon0', 'hwmon1', 'hwmon2']
        : <String>[
            for (final e in entries)
              if ((readString(e['name']) ?? '').startsWith('hwmon'))
                e['name'] as String,
          ];
    final lists = await Future.wait(
      dirs.map((dir) async {
        final files = entries == null
            ? <Json>[
                <String, Object?>{'name': 'temp1_input'},
              ]
            : await rpc.soft(() => rpc.dir('/sys/class/hwmon/$dir'));
        if (files == null) return <_Sensor>[];
        final name = cleanText(
          await rpc.soft(() => rpc.read('/sys/class/hwmon/$dir/name')),
        );
        final inputs = <String>[
          for (final f in files)
            if (RegExp(
              r'^temp\d+_input$',
            ).hasMatch(readString(f['name']) ?? ''))
              f['name'] as String,
        ];
        final sensors = await Future.wait(
          inputs.map((file) async {
            final path = '/sys/class/hwmon/$dir/$file';
            if (await rpc.soft(() => rpc.read(path)) == null) return null;
            final label = inputs.length > 1
                ? '${name ?? dir} ${file.replaceAll('_input', '')}'
                : (name ?? dir);
            return _Sensor(path, label, 'hwmon');
          }),
        );
        return sensors.whereType<_Sensor>().toList();
      }),
    );
    return <_Sensor>[for (final list in lists) ...list];
  });
}

Future<List<Json>> _temps(Rpc rpc) async {
  final layouts = await Future.wait([_thermalLayout(rpc), _hwmonLayout(rpc)]);
  final readings = await Future.wait([
    for (final sensor in [...layouts[0], ...layouts[1]])
      rpc.opt(() => rpc.read(sensor.path)).then((text) {
        if (text == null) return null;
        final raw = double.tryParse(text.trim());
        if (raw == null) return null;
        final celsius = round1(raw / 1000);
        if (celsius < -40 || celsius > 150) return null;
        return <String, Object?>{
          'name': sensor.label,
          'celsius': celsius,
          'source': sensor.source,
        };
      }),
  ]);
  return readings.whereType<Json>().toList();
}

Future<bool?> _lights(Rpc rpc) async {
  final names = await rpc.session<List<String>?>('leds.layout', () async {
    final entries = await rpc.soft(() => rpc.dir('/sys/class/leds'));
    if (entries == null) return null;
    return <String>[
      for (final e in entries)
        if (readString(e['name']) != null) e['name'] as String,
    ].take(32).toList();
  });
  if (names == null) return null;
  final values = await Future.wait(
    names.map((name) async {
      final text = await rpc.opt(
        () => rpc.read('/sys/class/leds/$name/brightness'),
      );
      return int.tryParse((text ?? '').trim());
    }),
  );
  if (values.every((v) => v == null)) return null;
  return values.any((v) => (v ?? 0) > 0);
}

const _driveRoots = ['/mnt', '/media', '/srv', '/share', '/volume'];
final _driveDevice = RegExp(r'^(sd[a-z]|nvme|mmcblk[1-9])');
const _netFs = ['cifs', 'nfs', 'nfs4', 'sshfs', 'fuse.sshfs'];

bool isExternalMount(String mount, String? device, String? fs) {
  final onRoot = _driveRoots.any((r) => mount.startsWith(r));
  final name = (device ?? '').split('/').last;
  return onRoot || _driveDevice.hasMatch(name) || _netFs.contains(fs);
}

List<Json> mountPairs(List<Json> rows) {
  final out = <Json>[];
  for (final row in rows) {
    final mount = readString(row['mount']);
    final device = readString(row['device']);
    final fs = readString(row['fs']) ?? readString(row['type']);
    if (mount == null || !isExternalMount(mount, device, fs)) continue;
    final total = readInt(row['size']);
    final free = readInt(row['free']) ?? readInt(row['avail']);
    if (total == null || free == null) continue;
    out.add(
      prune(<String, Object?>{
        'total': total,
        'used': total - free,
        'mount': mount,
        'fs': device,
        'label': device?.split('/').last,
      }),
    );
  }
  return out;
}

Future<List<Json>> mounts(Rpc rpc) async {
  if (await rpc.has('luci')) {
    final reply = await rpc.opt(() => rpc.call('luci', 'getMountPoints'));
    if (reply != null) {
      final list = reply['result'];
      return <Json>[
        if (list is List)
          for (final e in list) ?readMap(e),
      ];
    }
  }
  final text = await rpc.exec('/bin/df', ['-k']);
  final out = <Json>[];
  for (final line in text.split('\n').skip(1)) {
    final p = line.trim().split(RegExp(r'\s+'));
    if (p.length < 6) continue;
    final total = int.tryParse(p[1]);
    final avail = int.tryParse(p[3]);
    if (total == null || avail == null) continue;
    out.add(<String, Object?>{
      'device': p[0],
      'mount': p.sublist(5).join(' '),
      'size': total * 1024,
      'free': avail * 1024,
    });
  }
  return out;
}

Json? _usage(Object? raw, String mount) {
  final map = readMap(raw);
  final total = readInt(map?['total']);
  final used = readInt(map?['used']);
  if (total == null || used == null) return null;
  return <String, Object?>{
    'total': total * 1024,
    'used': used * 1024,
    'mount': mount,
  };
}

Future<Json> buildRouter(Rpc rpc, ModemStack? caps) async {
  final board = rpc.src('board', () => rpc.sysBoard());
  final info = rpc.src('system', () => rpc.sysInfo());
  final cpu = rpc.src('cpu', () => _cpuPct(rpc), count: false);
  final cores = rpc.src('cpu', () => _cores(rpc), count: false);
  final temperatures = rpc.src(null, () => _temps(rpc), count: false);
  final mountList = rpc.src('storage', () => mounts(rpc));
  final lights = rpc.src('lights', () => _lights(rpc), count: false);
  final modemTemp = rpc.opt(() async {
    final stack = caps ?? await detectModem(rpc);
    return modemSummary(rpc, stack);
  });

  await Future.wait<Object?>([
    board,
    info,
    cpu,
    cores,
    temperatures,
    mountList,
    lights,
    modemTemp,
  ]);
  final boardReply = await board;
  final infoReply = await info;
  final load = infoReply?['load'];
  final memory = readMap(infoReply?['memory']);
  final total = readInt(memory?['total']);
  final available = memAvailable(memory);
  final storage = <String, Object?>{
    'overlay': _usage(infoReply?['root'], '/overlay'),
    'tmp': _usage(infoReply?['tmp'], '/tmp'),
  };
  final external = mountPairs((await mountList) ?? <Json>[]);
  if (external.isNotEmpty) storage['external'] = external;
  final temps = <Json>[...?await temperatures];
  final summary = await modemTemp;
  final modemValue = parseNum(summary?['temp']);
  if (modemValue != null && modemValue >= -40 && modemValue <= 150) {
    temps.add(<String, Object?>{
      'name': 'modem',
      'celsius': round1(modemValue),
      'source': 'modem',
    });
  }
  final on = await lights;
  return prune(<String, Object?>{
    ...releaseBoard(boardReply),
    'hostname': readString(boardReply?['hostname']),
    'uptime': readInt(infoReply?['uptime']),
    'load': load is List
        ? <double>[
            for (final v in load.take(3))
              if (readDouble(v) != null) round2(readDouble(v)! / 65536),
          ]
        : null,
    'cpu_pct': await cpu,
    'cores': await cores,
    'mem': total == null
        ? null
        : prune(<String, Object?>{
            'total': total,
            'used': total - available,
            'cached': readInt(memory?['cached']),
            'available': available,
          }),
    'storage': (storage..removeWhere((_, v) => v == null)).isEmpty
        ? null
        : storage,
    'temps': temps,
    'lights': on == null ? null : <String, Object?>{'on': on},
  });
}
