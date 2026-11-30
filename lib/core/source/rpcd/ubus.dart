import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';

typedef Json = Map<String, Object?>;

abstract interface class Ubus {
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  });

  Future<Json> list(String object);
}

class SessionUbus implements Ubus {
  SessionUbus(this._session);

  final Session _session;

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) => _session.call(object, method, params, timeout: timeout);

  @override
  Future<Json> list(String object) => _session.list(object);
}

class Limiter {
  Limiter([this.max = 4]);

  final int max;
  int _active = 0;
  final List<Completer<void>> _queue = <Completer<void>>[];

  Future<T> run<T>(Future<T> Function() task) async {
    if (_active >= max) {
      final turn = Completer<void>();
      _queue.add(turn);
      await turn.future;
    } else {
      _active++;
    }
    try {
      return await task();
    } finally {
      if (_queue.isNotEmpty) {
        _queue.removeAt(0).complete();
      } else {
        _active--;
      }
    }
  }
}

class CpuSample {
  const CpuSample(this.at, this.busy, this.total);

  final DateTime at;
  final int busy;
  final int total;
}

class RpcdState {
  Future<Set<String>?>? objects;
  final Map<String, bool> single = <String, bool>{};
  CpuSample? cpu;
  final Map<String, Future<Object?>> once = <String, Future<Object?>>{};
  bool coreChecked = false;
  int? cores;
  final Map<String, bool> present = <String, bool>{};
  final Map<String, String> winners = <String, String>{};
}

bool _transient(CoreError e) =>
    e.kind == CoreErrorKind.timeout || e.kind == CoreErrorKind.badReply;

SectionError? sectionOf(CoreError error) {
  switch (error.kind) {
    case CoreErrorKind.notFound:
    case CoreErrorKind.methodMissing:
    case CoreErrorKind.ubus:
      return SectionError.missing;
    case CoreErrorKind.denied:
      return SectionError.denied;
    case CoreErrorKind.timeout:
      return SectionError.timeout;
    case CoreErrorKind.badReply:
      return SectionError.badData;
    default:
      return null;
  }
}

class Rpc {
  Rpc(this.ubus, this.state, this.clock);

  final Ubus ubus;
  final RpcdState state;
  final DateTime Function() clock;
  final Limiter limiter = Limiter(4);
  final Map<String, SectionError> errors = <String, SectionError>{};
  final Map<String, Future<Object?>> _memo = <String, Future<Object?>>{};
  int _ok = 0;
  int _failed = 0;
  CoreError? firstError;

  bool get allFailed => _ok == 0 && _failed > 0;

  Future<T> memo<T>(String key, Future<T> Function() task) {
    return (_memo[key] ??= task()) as Future<T>;
  }

  Future<Json> call(
    String object,
    String method, [
    Json params = const <String, Object?>{},
    Duration? timeout,
  ]) {
    return limiter.run(
      () => ubus.call(object, method, params, timeout: timeout),
    );
  }

  Future<(T?, CoreError?)> attempt<T>(Future<T> Function() task) async {
    try {
      return (await task(), null);
    } on CoreError catch (error) {
      if (sectionOf(error) == null) rethrow;
      return (null, error);
    }
  }

  Future<T?> opt<T>(Future<T> Function() task) async {
    return (await attempt(task)).$1;
  }

  Future<T?> src<T>(
    String? section,
    Future<T> Function() task, {
    bool count = true,
  }) async {
    final (value, error) = await attempt(task);
    if (error == null) {
      if (count) _ok++;
      return value;
    }
    if (count) {
      _failed++;
      firstError ??= error;
    }
    if (section != null) errors[section] = sectionOf(error)!;
    return null;
  }

  Future<Set<String>?> allObjects() {
    final cached = state.objects;
    if (cached != null) return cached;
    final probe = _probeAll();
    state.objects = probe;
    probe.catchError((Object _) {
      if (identical(state.objects, probe)) state.objects = null;
      return null;
    });
    return probe;
  }

  Future<Set<String>?> _probeAll() async {
    final (reply, error) = await attempt(
      () => limiter.run(() => ubus.list('*')),
    );
    if (error != null && _transient(error)) throw error;
    return reply?.keys.toSet();
  }

  Future<bool> has(String object, {bool strict = false}) async {
    final Set<String>? all;
    try {
      all = await allObjects();
    } on CoreError catch (error) {
      if (strict || !_transient(error)) rethrow;
      return false;
    }
    if (all != null) return all.contains(object);
    final known = state.single[object];
    if (known != null) return known;
    final (reply, error) = await attempt(
      () => limiter.run(() => ubus.list(object)),
    );
    if (error != null && _transient(error)) {
      if (strict) throw error;
      return false;
    }
    return state.single[object] = reply != null;
  }

  Future<T> session<T>(String key, Future<T> Function() task) {
    final cached = state.once[key];
    if (cached != null) return cached as Future<T>;
    final future = task();
    state.once[key] = future;
    future.catchError((Object e) {
      if (identical(state.once[key], future)) state.once.remove(key);
      throw e;
    }).ignore();
    return future;
  }

  Future<Json?> features() => session<Json?>('features', () async {
    if (!await has('luci', strict: true)) return null;
    return soft(() => call('luci', 'getFeatures'));
  });

  Future<String> switchModel() => session<String>('switch', () async {
    final known = await features();
    final swconfig = known?['swconfig'];
    if (swconfig is bool) return swconfig ? 'swconfig' : 'dsa';
    final (values, error) = await attempt(() => uci('network'));
    if (error != null) {
      if (_transient(error)) throw error;
      return 'unknown';
    }
    final has = uciSections(
      values,
    ).any((s) => s['.type'] == 'switch' || s['.type'] == 'switch_vlan');
    return has ? 'swconfig' : 'dsa';
  });

  Future<Json> sysInfo() =>
      memo<Json>('system.info', () => call('system', 'info'));

  Future<Json> ifaceDump() =>
      memo<Json>('iface.dump', () => call('network.interface', 'dump'));

  Future<Json> sysBoard() =>
      memo<Json>('system.board', () => call('system', 'board'));

  Future<String> read(String path) {
    return memo<String>('read:$path', () async {
      final data = (await call('file', 'read', {'path': path}))['data'];
      if (data is! String) throw CoreError.badReply();
      return data;
    });
  }

  Future<List<Json>> dir(String path) {
    return memo<List<Json>>('dir:$path', () async {
      final reply = await call('file', 'list', {'path': path});
      final entries = reply['entries'];
      if (entries is! List) throw CoreError.badReply();
      return <Json>[for (final entry in entries) ?readMap(entry)];
    });
  }

  Future<bool> exists(String path, {bool strict = false}) async {
    final known = state.present[path];
    if (known != null) return known;
    final (reply, error) = await attempt(
      () => call('file', 'stat', {'path': path}),
    );
    if (error != null && _transient(error)) {
      if (strict) throw error;
      return false;
    }
    return state.present[path] = reply != null;
  }

  Future<T?> soft<T>(Future<T> Function() task) async {
    final (value, error) = await attempt(task);
    if (error != null && _transient(error)) throw error;
    return value;
  }

  Future<String> exec(
    String command,
    List<String> params, {
    Duration? timeout,
  }) async {
    final reply = await execRaw(command, params, timeout: timeout);
    final stdout = reply['stdout'];
    final code = readInt(reply['code']);
    if (code != 0 || stdout is! String) throw CoreError.badReply();
    return stdout;
  }

  Future<Json> execRaw(
    String command,
    List<String> params, {
    Duration? timeout,
  }) {
    return call('file', 'exec', {
      'command': command,
      'params': params,
    }, timeout);
  }

  Future<Json?> uci(String config) {
    return memo<Json?>('uci:$config', () async {
      try {
        final reply = await call('uci', 'get', {'config': config});
        final values = readMap(reply['values']);
        if (values == null) throw CoreError.badReply();
        return values;
      } on CoreError catch (error) {
        if (error.kind == CoreErrorKind.notFound ||
            error.kind == CoreErrorKind.ubus) {
          return null;
        }
        rethrow;
      }
    });
  }

  Future<Json?> serviceList(String name) async {
    return opt(() => call('service', 'list', {'name': name}));
  }
}

List<Json> uciSections(Json? values, {String? type}) {
  if (values == null) return <Json>[];
  final out = <Json>[
    for (final value in values.values)
      if (readMap(value) case final map?)
        if (type == null || map['.type'] == type) map,
  ];
  out.sort(
    (a, b) => (readInt(a['.index']) ?? 0).compareTo(readInt(b['.index']) ?? 0),
  );
  return out;
}

String? cleanText(Object? value) {
  final String text;
  if (value is String) {
    text = value;
  } else if (value is num || value is bool) {
    text = '$value';
  } else {
    return null;
  }
  final decoded = text.replaceAllMapped(RegExp(r'&(#?\w+);'), (match) {
    switch (match.group(1)) {
      case 'deg':
        return '°';
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case '#39':
        return "'";
      default:
        return '';
    }
  }).trim();
  final lower = decoded.toLowerCase();
  if (decoded.isEmpty ||
      decoded == '-' ||
      decoded == '--' ||
      lower == 'n/a' ||
      lower == 'unknown') {
    return null;
  }
  return decoded;
}

num? parseNum(Object? value) {
  if (value is num) return value;
  final text = cleanText(value);
  if (text == null) return null;
  final match = RegExp(r'^[-+]?\d+(?:\.\d+)?').firstMatch(text);
  return match == null ? null : num.tryParse(match.group(0)!);
}

int? parseDuration(Object? value) {
  final text = cleanText(value);
  if (text == null) return null;
  final match = RegExp(
    r'^(?:(\d+)d,?\s*)?(\d+):(\d{2}):(\d{2})$',
  ).firstMatch(text);
  if (match == null) return null;
  final days = int.tryParse(match.group(1) ?? '0') ?? 0;
  return days * 86400 +
      int.parse(match.group(2)!) * 3600 +
      int.parse(match.group(3)!) * 60 +
      int.parse(match.group(4)!);
}

final RegExp _macPattern = RegExp(r'^([0-9a-f]{2}:){5}[0-9a-f]{2}$');

String? normMac(Object? value) {
  if (value is! String) return null;
  final mac = value.trim().toLowerCase().replaceAll('-', ':');
  if (!_macPattern.hasMatch(mac)) return null;
  if (mac == '00:00:00:00:00:00' || mac == 'ff:ff:ff:ff:ff:ff') return null;
  return mac;
}

List<String> stringList(Object? value) {
  if (value is List) {
    return <String>[
      for (final item in value)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
  }
  if (value is String) {
    return value.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  }
  return <String>[];
}

bool isGlobalV6(String address) {
  final text = address.split('/').first.toLowerCase().trim();
  if (!text.contains(':') || text == '::1' || text == '::') return false;
  return !(RegExp(r'^fe[89ab]').hasMatch(text) ||
      RegExp(r'^f[cd]').hasMatch(text));
}

bool flag(Object? value) => value == true || value == '1' || value == 1;

double round1(num value) => (value * 10).round() / 10;

double round2(num value) => (value * 100).round() / 100;

Object? _sorted(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return <String, Object?>{for (final key in keys) key: _sorted(value[key])};
  }
  if (value is List) return value.map(_sorted).toList();
  return value;
}

String revOf(Json data) {
  return md5.convert(utf8.encode(jsonEncode(_sorted(data)))).toString();
}

Json prune(Json map) {
  map.removeWhere((_, value) => value == null);
  return map;
}

bool serviceRunning(Json? reply, String name) {
  final instances = readMap(readMap(reply?[name])?['instances']);
  if (instances == null) return false;
  return instances.values.any((i) => readMap(i)?['running'] == true);
}

Object? decodeJson(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    throw CoreError.badReply();
  }
}

int memAvailable(Json? memory) =>
    readInt(memory?['available']) ??
    (readInt(memory?['free']) ?? 0) +
        (readInt(memory?['buffered']) ?? 0) +
        (readInt(memory?['cached']) ?? 0);

Json releaseBoard(Json? board) {
  final release = readMap(board?['release']);
  return <String, Object?>{
    if (release != null)
      'release': prune(<String, Object?>{
        'version': readString(release['version']),
        'revision': readString(release['revision']),
        'target': readString(release['target']),
        'distribution': readString(release['distribution']),
      }),
    if (board != null)
      'board': prune(<String, Object?>{
        'model': readString(board['model']),
        'name': readString(board['board_name']),
        'hostname': readString(board['hostname']),
        'kernel': readString(board['kernel']),
      }),
  };
}

List<Json> parsePackages(String text, {required bool apk}) {
  final nameKey = apk ? 'P:' : 'Package:';
  final versionKey = apk ? 'V:' : 'Version:';
  final out = <Json>[];
  String? name;
  String? version;
  for (final line in '$text\n'.split('\n')) {
    if (line.startsWith(nameKey)) name = line.substring(nameKey.length).trim();
    if (line.startsWith(versionKey)) {
      version = line.substring(versionKey.length).trim();
    }
    if (line.trim().isEmpty && name != null) {
      out.add(prune(<String, Object?>{'name': name, 'version': version}));
      name = null;
      version = null;
    }
  }
  return out.take(2048).toList();
}

const Set<String> _secretOptions = <String>{
  'key',
  'auth_secret',
  'password',
  'sae_password',
  'token',
};

bool isSecretOption(String name) =>
    _secretOptions.contains(name) ||
    RegExp(r'^key\d$').hasMatch(name) ||
    name.endsWith('_key') ||
    name.endsWith('_password');

CoreError badParam(String text) =>
    CoreError.agent(AgentErrorCode.badParam, text);

CoreError unsupported(String text) =>
    CoreError.agent(AgentErrorCode.unsupported, text);
