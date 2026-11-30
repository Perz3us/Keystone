// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/package_install.dart';
import 'package:keystone/modules/package_manager/package_writer.dart';

import '../system_backup_upgrade/support.dart';

PackageWriter _w(FakeUbus u, {bool reviewer = false}) =>
    PackageWriter(null, WriteQueue(), reviewer, ubus: u);

Object? Function(String, Json) _router({bool helper = false, Json? exec}) =>
    (name, p) {
      if (name == 'file.stat') {
        return helper && p['path'] == packageHelper
            ? <String, Object?>{'type': 'file'}
            : CoreError.notFound();
      }
      if (name == 'file.exec') return exec ?? execOk();
      return null;
    };

void main() {
  test('names and links are checked', () {
    expect(isPackageName('luci-app-sqm'), isTrue);
    expect(isPackageName('-rf'), isFalse);
    expect(isPackageName('a b'), isFalse);
    expect(isPackageName('a;reboot'), isFalse);
    expect(isPackageTarget('https://x.org/a_1.0.ipk'), isTrue);
    expect(isPackageTarget('/tmp/a.apk'), isTrue);
    expect(isPackageTarget('/tmp/a.sh'), isFalse);
    expect(isCorePackage('kmod-usb-net'), isTrue);
    expect(isCorePackage('htop'), isFalse);
  });

  test('a core package is never removed and bad names make no call', () async {
    final u = FakeUbus(_router());
    await expectLater(
      _w(u).act(PkgAction.remove, PkgEngine.opkg, 'busybox'),
      throwsArgumentError,
    );
    await expectLater(
      _w(u).act(PkgAction.remove, PkgEngine.opkg, '--force-removal'),
      throwsArgumentError,
    );
    await expectLater(
      _w(u).act(PkgAction.install, PkgEngine.opkg, ''),
      throwsArgumentError,
    );
    expect(u.log, isEmpty);
  });

  test('without the helper, apk and opkg get their own words', () async {
    final opkg = FakeUbus(_router());
    await _w(opkg).act(PkgAction.remove, PkgEngine.opkg, 'htop');
    final apk = FakeUbus(_router());
    await _w(apk).act(PkgAction.upgrade, PkgEngine.apk, 'htop');
    expect(
      [
        for (final c in [...opkg.execs, ...apk.execs]) '${c.command} ${c.args}',
      ],
      ['/bin/opkg [remove, htop]', '/usr/bin/apk [add, --upgrade, htop]'],
    );
  });

  test('the helper runs the action when the router has it', () async {
    final u = FakeUbus(_router(helper: true));
    await _w(u).act(PkgAction.update, PkgEngine.apk);
    expect(u.execs.single.command, packageHelper);
    expect(u.execs.single.args, ['update']);
  });

  test('the helper wrapping a failure is reported with its output', () async {
    final u = FakeUbus(
      _router(
        helper: true,
        exec: execOk(
          jsonEncode({'code': 1, 'stdout': '', 'stderr': 'No space left'}),
        ),
      ),
    );
    await expectLater(
      _w(u).act(PkgAction.remove, PkgEngine.opkg, 'htop'),
      throwsA(
        isA<PackageFailed>().having((e) => e.output, 'output', 'No space left'),
      ),
    );
  });

  test('a router with no package tool says so', () async {
    final u = FakeUbus(_router());
    await expectLater(
      _w(u).act(PkgAction.remove, PkgEngine.none, 'htop'),
      throwsA(isA<PackageFailed>()),
    );
    expect(u.execs, isEmpty);
  });

  test('install goes through the shared installer', () async {
    final u = FakeUbus(_router(exec: execFail()));
    await expectLater(
      _w(u).act(PkgAction.install, PkgEngine.opkg, 'htop'),
      throwsA(isA<PackageFailed>()),
    );
    expect([for (final c in u.execs) c.args.first], ['update', 'install']);
  });

  test('reviewer mode makes no calls', () async {
    final u = FakeUbus(_router());
    await _w(u, reviewer: true).act(PkgAction.remove, PkgEngine.opkg, 'htop');
    expect(u.log, isEmpty);
  });
}
