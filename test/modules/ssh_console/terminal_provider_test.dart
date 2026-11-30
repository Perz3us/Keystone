// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/modules/ssh_console/host_keys.dart';
import 'package:keystone/modules/ssh_console/ssh_link.dart';
import 'package:keystone/modules/ssh_console/terminal_provider.dart';

import 'support.dart';

class _Rig {
  _Rig(this.kv, {List<FakeLink>? links, bool reviewer = false})
    : links = links ?? [FakeLink()] {
    c = container(kv, reviewer: reviewer);
    sub = c.listen(terminalProvider('r1'), (_, _) {});
    n = c.read(terminalProvider('r1').notifier);
    if (!reviewer) n.linkFor = () => this.links[made++];
  }

  final MemoryKeyValueStore kv;
  final List<FakeLink> links;
  late final ProviderContainer c;
  late final ProviderSubscription<TermState> sub;
  late final TermNotifier n;
  int made = 0;

  TermStatus get status => c.read(terminalProvider('r1')).status;
}

void main() {
  test(
    'connects with the saved router and pipes the shell both ways',
    () async {
      final r = _Rig(routerKv(host: '192.168.1.1:8080'));
      await settle();
      final link = r.links.single;
      expect(r.status, TermStatus.live);
      expect(link.host, '192.168.1.1');
      expect(link.port, 22);
      expect(link.user, 'root');
      expect(link.password, 'secret');
      expect(link.sizes, isNotEmpty);
      link.out.add('hello');
      await settle();
      expect(r.n.text(), contains('hello'));
      r.n.send('  uptime ');
      r.n.key(TerminalKey.arrowUp);
      r.n.ctrlC();
      expect(link.written, ['uptime\r', '\x1b[A', '\x03']);
    },
  );

  test('no password asks for one and sends nothing', () async {
    final r = _Rig(routerKv(password: ''));
    await settle();
    expect(r.status, TermStatus.needsPassword);
    expect(r.made, 0);
    expect(r.n.text(), contains('[Waiting for the router password]'));
  });

  test('a typed password is used and a wrong one is reported', () async {
    final r = _Rig(
      routerKv(password: ''),
      links: [
        FakeLink(fail: CoreErrorKind.wrongPassword),
        FakeLink(),
      ],
    );
    await settle();
    await r.n.signIn('typed');
    expect(r.status, TermStatus.wrongPassword);
    expect(r.links[0].password, 'typed');
    await r.n.signIn('typed2');
    expect(r.status, TermStatus.live);
    expect(r.links[1].password, 'typed2');
  });

  test('unreachable and timeout show as cannot reach', () async {
    final r = _Rig(
      routerKv(),
      links: [
        FakeLink(fail: CoreErrorKind.timeout),
        FakeLink(),
      ],
    );
    await settle();
    expect(r.status, TermStatus.unreachable);
    expect(r.n.text(), contains('[failed: timeout]'));
    await r.n.reconnect();
    expect(r.status, TermStatus.live);
  });

  test('the first key is remembered and a changed key is refused', () async {
    final kv = routerKv();
    final r = _Rig(
      kv,
      links: [
        FakeLink(fingerprint: 'aa'),
        FakeLink(fingerprint: 'bb'),
        FakeLink(fingerprint: 'bb'),
      ],
    );
    await settle();
    expect(kv.values[HostKeys.keyFor('192.168.1.1', 22)], 'aa');
    await r.n.reconnect();
    expect(r.status, TermStatus.keyChanged);
    expect(r.links[1].password, isNull);
    await r.n.trustNewKey();
    expect(kv.values[HostKeys.keyFor('192.168.1.1', 22)], 'bb');
    expect(r.status, TermStatus.live);
    expect(r.links[2].password, 'secret');
  });

  test('trust only accepts the key that was shown', () async {
    final kv = routerKv()..values[HostKeys.keyFor('192.168.1.1', 22)] = 'aa';
    final r = _Rig(
      kv,
      links: [
        FakeLink(fingerprint: 'bb'),
        FakeLink(fingerprint: 'cc'),
      ],
    );
    await settle();
    await r.n.trustNewKey();
    expect(r.status, TermStatus.keyChanged);
    expect(r.links[1].password, isNull);
  });

  test('a stale attempt is dropped and closed', () async {
    final gate = Completer<void>();
    final r = _Rig(
      routerKv(),
      links: [
        FakeLink(gate: gate),
        FakeLink(),
      ],
    );
    await settle();
    expect(r.status, TermStatus.connecting);
    await r.n.reconnect();
    expect(r.status, TermStatus.live);
    gate.complete();
    await settle();
    expect(r.links[0].closed, isTrue);
    expect(r.status, TermStatus.live);
  });

  test('closing the screen closes the link and sets no state', () async {
    final gate = Completer<void>();
    final r = _Rig(
      routerKv(),
      links: [
        FakeLink(),
        FakeLink(gate: gate),
      ],
    );
    await settle();
    unawaited(r.n.reconnect());
    await settle();
    r.sub.close();
    await settle();
    expect(r.links[0].closed, isTrue);
    expect(r.links[1].closed, isTrue);
    gate.complete();
    await settle();
    r.c.dispose();
  });

  test('a notifier kept by the screen is inert after it closes', () async {
    final r = _Rig(routerKv());
    await settle();
    r.sub.close();
    await settle();
    r.n.send('reboot');
    r.n.ctrlC();
    r.n.key(TerminalKey.enter);
    await r.n.signIn('x');
    await r.n.trustNewKey();
    expect(r.links.single.written, isEmpty);
    expect(r.made, 1);
  });

  test('input is ignored while not live', () async {
    final gate = Completer<void>();
    final r = _Rig(routerKv(), links: [FakeLink(gate: gate)]);
    await settle();
    r.n.send('ls');
    r.n.ctrlC();
    r.n.key(TerminalKey.enter);
    expect(r.links.single.written, isEmpty);
  });

  test('the shell ending shows Disconnected', () async {
    final r = _Rig(routerKv());
    await settle();
    await r.links.single.out.close();
    await settle();
    expect(r.status, TermStatus.idle);
  });

  test('the password never shows in the terminal text', () async {
    final r = _Rig(
      routerKv(),
      links: [FakeLink(fail: CoreErrorKind.wrongPassword)],
    );
    await settle();
    expect(r.n.text(), isNot(contains('secret')));
  });

  test('reviewer mode runs the demo shell without a router', () async {
    final r = _Rig(MemoryKeyValueStore(), reviewer: true);
    await settle();
    expect(r.status, TermStatus.live);
    expect(r.n.text(), contains('Demo session: nothing here touches'));
    r.n.send('uptime');
    await settle();
    expect(r.n.text(), contains('load average'));
  });

  test('the demo link echoes keys and answers Ctrl+C', () async {
    final link = DemoLink();
    final seen = <String>[];
    link.output.listen(seen.add);
    await link.open(
      host: 'h',
      port: 22,
      user: 'root',
      password: 'x',
      checkKey: (_) async => true,
    );
    link.write('ab\x7f\x03');
    await settle();
    expect(seen.join(), contains('a'));
    expect(seen.join(), contains('\b \b'));
    expect(seen.join(), contains('^C'));
  });

  test('fingerprints are written as hex', () {
    expect(hexOf([0, 15, 255]), '000fff');
  });
}
