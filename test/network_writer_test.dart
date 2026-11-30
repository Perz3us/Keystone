// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/screens/network/network_writer.dart';

import 'core/write/write_test.dart' show FakeUbus;

void main() {
  late FakeUbus ubus;
  late DateTime now;

  NetworkWriter writer() => NetworkWriter(
    ubus,
    safe: () => SafeApply(
      ubus: ubus,
      pin: () {},
      unpin: () {},
      signIn: () async {},
      now: () => now,
      sleep: (d) async => now = now.add(d),
    ),
  );

  setUp(() {
    ubus = FakeUbus();
    now = DateTime(2026, 11, 30);
  });

  test('turning off goes through rollback and is confirmed', () async {
    expect(await writer().setOn('wan', false), isTrue);
    expect(
      ubus.calls.first,
      'uci.set {config: network, section: wan, '
      'values: {disabled: 1}}',
    );
    expect(
      ubus.calls.where((c) => c.startsWith('uci.apply')).single,
      contains('rollback: true'),
    );
    expect(ubus.calls, contains('uci.confirm'));
    expect(ubus.calls.any((c) => c.startsWith('uci.commit')), isFalse);
    expect(ubus.calls.any((c) => c.startsWith('rc.init')), isFalse);
  });

  test('losing the router rolls the change back and reports failure', () async {
    ubus.failures['session.access'] = CoreError.unreachable();
    expect(await writer().setOn('wan', false), isFalse);
    expect(ubus.calls, isNot(contains('uci.confirm')));
  });

  test('a dropped apply also reverts the staged change', () async {
    ubus.failures['uci.apply'] = CoreError.unreachable();
    ubus.failures['session.access'] = CoreError.unreachable();
    expect(await writer().setOn('lan', true), isFalse);
    expect(ubus.calls, contains('uci.revert {config: network}'));
  });

  test('firmware without confirm still applies the change', () async {
    ubus.hasConfirm = false;
    expect(await writer().setOn('wan', true), isTrue);
    expect(
      ubus.calls.where((c) => c.startsWith('uci.apply')).single,
      contains('rollback: false'),
    );
  });

  test('a refused set reverts and changes nothing', () async {
    ubus.failures['uci.set'] = CoreError.denied();
    expect(await writer().setOn('wan', false), isFalse);
    expect(ubus.calls.any((c) => c.startsWith('uci.apply')), isFalse);
    expect(ubus.calls, contains('uci.revert {config: network}'));
  });
}
