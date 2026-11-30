// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/screens/splash_screen.dart';

const home = RouterTarget(
  id: 'home',
  host: '10.0.0.1',
  username: 'admin',
  password: 'secret',
  https: true,
);
const office = RouterTarget(
  id: 'office',
  host: '10.0.1.1',
  username: 'root',
  password: 'pw',
  https: false,
);

void main() {
  test('signs straight in to the selected router', () {
    final page = savedSignIn(const RoutersState([home, office], 'office'));
    expect(page.address, '10.0.1.1');
    expect(page.username, 'root');
    expect(page.password, 'pw');
    expect(page.autoConnect, isTrue);
  });

  test('falls back to the first real router when the demo was selected', () {
    final page = savedSignIn(
      const RoutersState([demoRouter, home], 'reviewer-mock-router'),
    );
    expect(page.address, '10.0.0.1');
    expect(page.autoConnect, isTrue);
  });

  test('opens an empty sign-in when only the demo is saved', () {
    final page = savedSignIn(
      const RoutersState([demoRouter], 'reviewer-mock-router'),
    );
    expect(page.address, isNull);
    expect(page.autoConnect, isFalse);
  });

  test('opens an empty sign-in when nothing is saved', () {
    final page = savedSignIn(const RoutersState([], null));
    expect(page.address, isNull);
    expect(page.autoConnect, isFalse);
  });
}
