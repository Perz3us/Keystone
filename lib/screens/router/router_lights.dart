// SPDX-License-Identifier: GPL-3.0-or-later

enum LightColor { off, green, red, blue }

class RouterLights {
  const RouterLights(this.slots);

  final List<LightColor> slots;

  static const names = [
    'power',
    '5G',
    'mobile signal',
    'Wi-Fi',
    'internet',
    'phone',
  ];

  static const unlit = RouterLights([
    LightColor.off,
    LightColor.off,
    LightColor.off,
    LightColor.off,
    LightColor.off,
    LightColor.off,
  ]);

  bool get anyLit => slots.any((s) => s != LightColor.off);
}

typedef UbusCall =
    Future<dynamic> Function(
      String object,
      String method,
      Map<String, dynamic> params,
    );

class RouterLightsService {
  RouterLightsService(this._call);

  final UbusCall _call;

  static const _dir = '/sys/class/leds';

  static const _slots = [
    ['green:power'],
    ['red:5g', 'green:5g', 'blue:5g'],
    ['red:signal', 'green:signal', 'blue:signal'],
    ['green:wifi'],
    ['green:internet'],
    ['green:phone'],
  ];

  Future<RouterLights> read() async {
    try {
      final listing = _payload(await _call('file', 'list', {'path': _dir}));
      final present = {
        for (final e in (listing?['entries'] as List? ?? const []))
          if (e is Map) e['name']?.toString(),
      };
      final wanted = _slots.expand((s) => s).where(present.contains).toList();
      if (wanted.isEmpty) return RouterLights.unlit;

      final lit = await _readAll(wanted) ?? await _readEach(wanted);
      return RouterLights([
        for (final names in _slots) _colour(names.where(lit.contains)),
      ]);
    } catch (_) {
      return RouterLights.unlit;
    }
  }

  Future<Set<String>?> _readAll(List<String> wanted) async {
    try {
      final res = _payload(
        await _call('file', 'exec', {
          'command': '/bin/cat',
          'params': [for (final name in wanted) '$_dir/$name/brightness'],
        }),
      );
      final code = res?['code'];
      if (res == null || (code is int && code != 0)) return null;
      final values = res['stdout']?.toString().trim().split('\n') ?? const [];
      if (values.length != wanted.length) return null;
      return {
        for (var i = 0; i < wanted.length; i++)
          if ((int.tryParse(values[i].trim()) ?? 0) > 0) wanted[i],
      };
    } catch (_) {
      return null;
    }
  }

  Future<Set<String>> _readEach(List<String> wanted) async {
    final lit = <String>{};
    await Future.wait(
      wanted.map((name) async {
        try {
          final res = _payload(
            await _call('file', 'read', {'path': '$_dir/$name/brightness'}),
          );
          final v = int.tryParse(res?['data']?.toString().trim() ?? '') ?? 0;
          if (v > 0) lit.add(name);
        } catch (_) {}
      }),
    );
    return lit;
  }

  static LightColor _colour(Iterable<String> litNames) {
    final first = litNames.firstOrNull;
    if (first == null) return LightColor.off;
    return switch (first.split(':').first) {
      'red' => LightColor.red,
      'blue' => LightColor.blue,
      _ => LightColor.green,
    };
  }

  static Map<String, dynamic>? _payload(dynamic res) => switch (res) {
    final Map<String, dynamic> body => body,
    [0, final Map body, ...] => Map<String, dynamic>.from(body),
    _ => null,
  };
}
