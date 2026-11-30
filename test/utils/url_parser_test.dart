// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/utils/url_parser.dart';

void main() {
  (String, int, bool, bool, String) read(String s) {
    final p = parseRouterAddress(s);
    return (p.host, p.port, p.useHttps, p.isValid, p.hostWithPort);
  }

  test('bare hosts and ports', () {
    expect(read('192.168.1.1'), (
      '192.168.1.1',
      80,
      false,
      true,
      '192.168.1.1',
    ));
    expect(read(' openwrt.lan/ '), (
      'openwrt.lan',
      80,
      false,
      true,
      'openwrt.lan',
    ));
    expect(read('10.0.0.1:8080'), (
      '10.0.0.1',
      8080,
      false,
      true,
      '10.0.0.1:8080',
    ));
    expect(read('10.0.0.1:443'), ('10.0.0.1', 443, true, true, '10.0.0.1'));
    expect(read('10.0.0.1:8443'), (
      '10.0.0.1',
      8443,
      true,
      true,
      '10.0.0.1:8443',
    ));
  });

  test('schemes', () {
    expect(read('https://r.lan'), ('r.lan', 443, true, true, 'r.lan'));
    expect(read('http://r.lan:81/cgi-bin//'), (
      'r.lan',
      81,
      false,
      true,
      'r.lan:81',
    ));
    expect(read('https://[fd00::1]:4443'), (
      'fd00::1',
      4443,
      true,
      true,
      'fd00::1:4443',
    ));
  });

  test('IPv6', () {
    expect(read('fe80::1'), ('[fe80::1]', 80, false, true, '[fe80::1]'));
    expect(read('[fd00::1]:8443'), (
      '[fd00::1]',
      8443,
      true,
      true,
      '[fd00::1]:8443',
    ));
    expect(read('[fd00::1]:99999'), (
      '[fd00::1]',
      80,
      false,
      true,
      '[fd00::1]',
    ));
  });

  test('bad input', () {
    expect(
      parseRouterAddress('1.2.3.4:0').error,
      'That port number isn’t valid.',
    );
    expect(parseRouterAddress('1.2.3.4:abc').isValid, isFalse);
    expect(
      parseRouterAddress('a:b:c').error,
      'That address doesn’t look right.',
    );
    expect(
      parseRouterAddress('[::1:2:3').error,
      'That address doesn’t look right.',
    );
    expect(parseRouterAddress('').isValid, isFalse);
    expect(parseRouterAddress('http://').isValid, isFalse);
  });
}
