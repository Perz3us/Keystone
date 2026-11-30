import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/screens/router/router_lights.dart';

const _aw1000 = [
  'green:power',
  'red:5g',
  'green:5g',
  'blue:5g',
  'red:signal',
  'green:signal',
  'blue:signal',
  'green:wifi',
  'green:internet',
  'green:phone',
];

UbusCall fake({
  List<String> names = _aw1000,
  Set<String> lit = const {},
  String? failRead,
  bool failList = false,
  Object? exec,
  List<String>? calls,
}) {
  return (object, method, params) async {
    calls?.add(method);
    if (method == 'exec') {
      if (exec is Exception) throw exec;
      if (exec != null) return exec;
      final paths = params['params'] as List<String>;
      return [
        0,
        {
          'code': 0,
          'stdout': [
            for (final p in paths) lit.contains(p.split('/')[4]) ? '255' : '0',
          ].join('\n'),
        },
      ];
    }
    final path = params['path'] as String;
    if (method == 'list') {
      if (failList) return [6];
      return [
        0,
        {
          'entries': [
            for (final n in names) {'name': n, 'type': 'symlink'},
          ],
        },
      ];
    }
    final name = path.split('/')[4];
    if (name == failRead) throw Exception('read failed');
    return [
      0,
      {'data': lit.contains(name) ? '255\n' : '0\n'},
    ];
  };
}

void main() {
  const g = LightColor.green, r = LightColor.red, off = LightColor.off;

  test('reads the AW1000 lights into six slots', () async {
    final lights = await RouterLightsService(
      fake(
        lit: {
          'green:power',
          'red:5g',
          'green:signal',
          'green:wifi',
          'green:internet',
        },
      ),
    ).read();
    expect(lights.slots, [g, r, g, g, g, off]);
  });

  test('red wins over green on a multi-colour light', () async {
    final lights = await RouterLightsService(
      fake(lit: {'red:signal', 'green:signal'}),
    ).read();
    expect(lights.slots[2], r);
  });

  test('a plain map reply reads the same as the [0, map] form', () async {
    final wrapped = fake(lit: {'green:power'});
    final lights = await RouterLightsService((o, m, p) async {
      final reply = await wrapped(o, m, p) as List;
      return reply[1];
    }).read();
    expect(lights.slots, [g, off, off, off, off, off]);
  });

  test('a refused listing leaves everything unlit', () async {
    final lights = await RouterLightsService(fake(failList: true)).read();
    expect(lights.slots, RouterLights.unlit.slots);
  });

  test('a listing that throws leaves everything unlit', () async {
    final lights = await RouterLightsService(
      (o, m, p) async => throw Exception('no file access'),
    ).read();
    expect(lights.slots, RouterLights.unlit.slots);
  });

  test('another router model leaves everything unlit', () async {
    final lights = await RouterLightsService(
      fake(names: ['tp-link:green:system', 'tp-link:green:wan']),
    ).read();
    expect(lights.slots, RouterLights.unlit.slots);
  });

  test('one failed read only darkens that light', () async {
    final lights = await RouterLightsService(
      fake(
        lit: {'green:power', 'green:wifi'},
        failRead: 'green:power',
        exec: Exception('exec refused'),
      ),
    ).read();
    expect(lights.slots, [off, off, off, g, off, off]);
  });

  test('reads every light with one exec call', () async {
    final calls = <String>[];
    final lights = await RouterLightsService(
      fake(lit: {'green:power', 'blue:5g'}, calls: calls),
    ).read();
    expect(lights.slots, [g, LightColor.blue, off, off, off, off]);
    expect(calls, ['list', 'exec']);
  });

  test('a refused exec falls back to one read per light', () async {
    final calls = <String>[];
    final lights = await RouterLightsService(
      fake(
        lit: {'green:wifi'},
        exec: [
          0,
          {'code': 1},
        ],
        calls: calls,
      ),
    ).read();
    expect(lights.slots, [off, off, off, g, off, off]);
    expect(calls.where((c) => c == 'read'), hasLength(_aw1000.length));
  });

  test('a short exec reply falls back to one read per light', () async {
    final lights = await RouterLightsService(
      fake(
        lit: {'green:phone'},
        exec: [
          0,
          {'code': 0, 'stdout': '0\n255'},
        ],
      ),
    ).read();
    expect(lights.slots, [off, off, off, off, off, g]);
  });
}
