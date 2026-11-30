// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

const packageHelper = '/usr/libexec/package-manager-call';
const installTimeout = Duration(seconds: 120);
final _unavailable = RegExp(
  r'not found|unknown package|no such package|cannot find|unable to select',
);

class InstallFailed implements Exception {
  const InstallFailed(this.output);

  final String output;

  String get words => installProblem(output);

  @override
  String toString() => output;
}

String installProblem(String output) {
  final text = output.toLowerCase();
  if (RegExp(r'space|enospc').hasMatch(text)) {
    return "It didn't install. Check the router has space.";
  }
  if (RegExp(
    r'wget|failed to download|download failed|resolve|unable to connect',
  ).hasMatch(text)) {
    return "It didn't install. The router couldn't reach the internet.";
  }
  return "It didn't install.";
}

Future<bool> _exists(Ubus bus, String path) async {
  try {
    await bus.call('file', 'stat', {'path': path});
    return true;
  } on CoreError catch (e) {
    return e.kind != CoreErrorKind.notFound && e.kind != CoreErrorKind.ubus;
  }
}

Future<(int, String)> _exec(
  Ubus bus,
  String command,
  List<String> params,
) async {
  final reply = await bus.call('file', 'exec', {
    'command': command,
    'params': params,
  }, timeout: installTimeout);
  final out = '${reply['stdout'] ?? ''}${reply['stderr'] ?? ''}';
  return (readInt(reply['code']) ?? 1, out);
}

Future<void> installPackages(
  Ubus bus,
  PkgEngine engine,
  String package, {
  String? optional,
}) async {
  if (await _exists(bus, packageHelper)) {
    final (code, out) = await _exec(bus, packageHelper, [
      'install',
      package,
      ?optional,
    ]);
    if (code != 0) throw InstallFailed(out);
    return;
  }
  final apk = engine == PkgEngine.apk;
  final tool = apk ? '/usr/bin/apk' : '/bin/opkg';
  final add = apk ? 'add' : 'install';
  final (listed, listOut) = await _exec(bus, tool, ['update']);
  final (code, out) = await _exec(bus, tool, [add, package]);
  if (code != 0) {
    throw InstallFailed(listed == 0 ? out : '$listOut\n$out');
  }
  if (optional == null) return;
  final (extra, extraOut) = await _exec(bus, tool, [add, optional]);
  if (extra != 0 && !_unavailable.hasMatch(extraOut.toLowerCase())) {
    throw InstallFailed(extraOut);
  }
}
