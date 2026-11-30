// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/modules/noobwrt/datacap/data_plan_client.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';

class _Bus extends Fake implements Ubus {
  _Bus(this.reply);

  final Future<Json> Function(String object, String method, Json params) reply;
  final List<String> calls = <String>[];

  @override
  Future<Json> call(
    String object,
    String method,
    Json params, {
    Duration? timeout,
  }) {
    calls.add('$object $method');
    return reply(object, method, params);
  }
}

_Bus _failing(Object error) => _Bus((_, _, _) => Future<Json>.error(error));

Future<Object> _caught(Ubus bus) async {
  try {
    await noobCall(bus, 'file', 'read', {'path': '/x'});
  } catch (e) {
    return e;
  }
  return 'no error';
}

String _text(Object e) => (e as NoobRpcError).message;

void main() {
  test('core errors map to the module errors', () async {
    expect(await _caught(_failing(CoreError.denied())), NoobRpcError.refused);
    expect(await _caught(_failing(CoreError.timeout())), NoobRpcError.slow);
    expect(_text(await _caught(_failing(CoreError.notFound()))), 'Not found');
    expect(
      _text(await _caught(_failing(CoreError.methodMissing()))),
      'Method not found',
    );
    expect(
      _text(await _caught(_failing(CoreError.sessionLost()))),
      'Not signed in to a router',
    );
  });

  test('other ubus statuses keep their real names', () async {
    Future<String> status(int code) async =>
        _text(await _caught(_failing(CoreError.ubus(code))));
    expect(await status(1), 'Invalid command');
    expect(await status(2), 'Invalid argument');
    expect(await status(5), 'No data');
    expect(await status(8), 'Not supported');
    expect(await status(42), 'Error 42');
  });

  test('errors the module does not know are passed on', () async {
    expect(await _caught(_failing(CoreError.unreachable())), isA<CoreError>());
  });

  test('a good reply returns the data', () async {
    final r = await noobCall(_Bus((_, _, _) async => {'a': 1}), 'file', 'read');
    expect(r, {'a': 1});
  });

  test('a commit the router refuses falls back to apply', () async {
    final bus = _Bus((object, method, _) async {
      if (method == 'commit') throw CoreError.denied();
      return {};
    });
    await noobUciCommit(bus, 'fxs');
    expect(bus.calls, ['uci commit', 'uci apply']);
  });

  test('another commit failure is not swallowed', () async {
    final bus = _failing(CoreError.timeout());
    await expectLater(noobUciCommit(bus, 'fxs'), throwsA(NoobRpcError.slow));
    expect(bus.calls, ['uci commit']);
  });

  test('uci sections come back in file order', () async {
    final bus = _Bus(
      (_, _, _) async => {
        'values': {
          'b': {'.name': 'b', '.index': 2},
          'a': {'.name': 'a', '.index': 0},
          'c': {'.name': 'c', '.index': 1},
        },
      },
    );
    final list = await noobUciSections(bus, 'x');
    expect([for (final s in list) s['.name']], ['a', 'c', 'b']);
  });

  test('uci set stages and then commits', () async {
    final bus = _Bus((_, _, _) async => {});
    await noobUciSet(bus, 'fxs', 'main', {'a': '1'});
    expect(bus.calls, ['uci set', 'uci commit']);
  });

  test('the signed-out bus says no router', () async {
    final container = ProviderContainer(
      overrides: [activeSessionProvider.overrideWithValue(null)],
    );
    addTearDown(container.dispose);
    final bus = noobBusFor(container);
    expect(_text(await _caught(bus)), 'Not signed in to a router');
    await expectLater(bus.list('uci'), throwsA(isA<NoobRpcError>()));
  });

  test('a package that is not installed reads as missing', () async {
    final missing = await _caught(_failing(CoreError.notFound()));
    expect(keystoneMissing(missing), isTrue);
    expect(keystoneMissing(NoobRpcError.slow), isFalse);
    expect(keystoneMissing(NoobRpcError.refused), isTrue);
  });
}
