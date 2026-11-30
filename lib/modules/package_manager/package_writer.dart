// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/package_install.dart';

final _name = RegExp(r'^[A-Za-z0-9_.+][A-Za-z0-9_.+-]{0,127}$');
final _link = RegExp(r'^(https?://\S+|/\S+)\.(ipk|apk)$');
const _reviewerDelay = Duration(milliseconds: 300);

const corePackages = {
  'base-files',
  'busybox',
  'dropbear',
  'kernel',
  'libc',
  'libgcc',
  'luci',
  'luci-base',
  'luci-mod-admin-full',
  'luci-mod-status',
  'luci-app-package-manager',
  'netifd',
  'rpcd',
  'rpcd-mod-file',
  'rpcd-mod-luci',
  'rpcd-mod-rrdns',
  'rpcd-mod-ucode',
  'uhttpd',
  'apk-mbedtls',
  'apk-openssl',
  'opkg',
  'ubus',
  'ubusd',
  'uci',
};

bool isCorePackage(String name) {
  final n = name.toLowerCase().trim();
  return corePackages.contains(n) ||
      n.startsWith('luci-mod-') ||
      n.startsWith('kmod-');
}

bool isPackageName(String s) => _name.hasMatch(s);

bool isPackageTarget(String s) =>
    isPackageName(s) || (_link.hasMatch(s) && !s.startsWith('-'));

class PackageFailed implements Exception {
  const PackageFailed(this.output);

  final String output;

  @override
  String toString() => output;
}

enum PkgAction { install, remove, upgrade, update }

class PackageWriter {
  PackageWriter(this.session, this.queue, this.reviewer, {Ubus? ubus})
    : _ubus = ubus;

  final Session? session;
  final WriteQueue queue;
  final bool reviewer;
  final Ubus? _ubus;

  Ubus get bus {
    final b = _ubus;
    if (b != null) return b;
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return SessionUbus(s);
  }

  static Future<bool> hasHelper(Ubus bus) async {
    try {
      await bus.call('file', 'stat', {'path': packageHelper});
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String> run(Ubus bus, String command, List<String> args) async {
    final reply = await bus.call('file', 'exec', {
      'command': command,
      'params': args,
    }, timeout: installTimeout);
    var code = readInt(reply['code']) ?? 1;
    var out = '${reply['stdout'] ?? ''}';
    var err = '${reply['stderr'] ?? ''}';
    final t = out.trim();
    if (command == packageHelper && t.startsWith('{') && t.endsWith('}')) {
      try {
        final inner = readMap(jsonDecode(t));
        if (inner != null && inner.containsKey('code')) {
          code = readInt(inner['code']) ?? code;
          out = '${inner['stdout'] ?? ''}';
          err = '${inner['stderr'] ?? ''}';
        }
      } on FormatException {
        return out;
      }
    }
    if (code != 0) {
      throw PackageFailed(
        [err.trim(), out.trim()].where((s) => s.isNotEmpty).join('\n'),
      );
    }
    return out;
  }

  static List<String> _toolArgs(bool apk, PkgAction a, String pkg) =>
      switch (a) {
        PkgAction.install => [apk ? 'add' : 'install', pkg],
        PkgAction.remove => [apk ? 'del' : 'remove', pkg],
        PkgAction.upgrade => apk ? ['add', '--upgrade', pkg] : ['upgrade', pkg],
        PkgAction.update => ['update'],
      };

  Future<void> act(PkgAction a, PkgEngine engine, [String pkg = '']) async {
    final target = pkg.trim();
    if (a != PkgAction.update) {
      final ok = a == PkgAction.install
          ? isPackageTarget(target)
          : isPackageName(target);
      if (!ok) throw ArgumentError('Not a package: $target');
      if (a == PkgAction.remove && isCorePackage(target)) {
        throw ArgumentError('Core package: $target');
      }
    }
    if (reviewer) {
      await Future<void>.delayed(_reviewerDelay);
      return;
    }
    final b = bus;
    await queue.run(() async {
      if (a == PkgAction.install) {
        try {
          await installPackages(b, engine, target);
        } on InstallFailed catch (e) {
          throw PackageFailed(e.output);
        }
        return;
      }
      if (await hasHelper(b)) {
        await run(b, packageHelper, [a.name, if (target.isNotEmpty) target]);
        return;
      }
      if (engine != PkgEngine.apk && engine != PkgEngine.opkg) {
        throw const PackageFailed('No package manager on this router.');
      }
      final apk = engine == PkgEngine.apk;
      await run(
        b,
        apk ? '/usr/bin/apk' : '/bin/opkg',
        _toolArgs(apk, a, target),
      );
    });
  }
}
