import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';

import '../noobwrt/noob_fakes.dart';
import '../support/reviewer.dart';

void main() {
  test('root with everything may write and change the password', () {
    final a = Access.fromJson({
      'ubus': {
        '*': ['*'],
        'luci': ['getVersion', 'setPassword'],
      },
      'uci': {
        '*': ['read', 'write'],
      },
    });
    expect(a.canWriteUci, isTrue);
    expect(a.canWriteFirewall, isTrue);
    expect(a.canSetPassword, isTrue);
  });

  test('a read-only login may not write', () {
    final a = Access.fromJson({
      'ubus': {
        'uci': ['get', 'changes'],
      },
      'uci': {
        'network': ['read'],
      },
    });
    expect(a.canWriteUci, isFalse);
    expect(a.canWriteFirewall, isFalse);
    expect(a.canSetPassword, isFalse);
  });

  test('uci writes without firewall write keep the firewall read-only', () {
    final a = Access.fromJson({
      'ubus': {
        'uci': ['get', 'set', 'commit'],
      },
      'uci': {
        'wireless': ['read', 'write'],
        'firewall': ['read'],
      },
    });
    expect(a.canWriteUci, isTrue);
    expect(a.canWriteFirewall, isFalse);
  });

  test('an unread ACL allows everything, as before', () {
    expect(Access.unknown.canWriteUci, isTrue);
    expect(Access.unknown.canWriteFirewall, isTrue);
    expect(Access.unknown.canSetPassword, isFalse);
  });

  test('the provider asks once and falls back on failure', () async {
    var asks = 0;
    ProviderContainer make(bool fail) {
      final c = ProviderContainer(
        overrides: [
          reviewerAs(false),
          activeSessionProvider.overrideWithValue(
            FakeSession((o, m, p) async {
              asks++;
              if (fail) throw CoreError.denied();
              return {
                'ubus': {
                  'luci': ['setPassword'],
                },
              };
            }),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    final good = make(false);
    expect((await good.read(accessProvider.future)).canSetPassword, isTrue);
    await good.read(accessProvider.future);
    expect(asks, 1);
    expect((await make(true).read(accessProvider.future)).read, isFalse);
  });

  test('the demo may do everything', () async {
    final c = ProviderContainer(overrides: [reviewerAs(true)]);
    addTearDown(c.dispose);
    final a = await c.read(accessProvider.future);
    expect(a.canSetPassword, isTrue);
    expect(a.canWriteFirewall, isTrue);
  });
}
