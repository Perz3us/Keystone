// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/utils/os_platform_integration.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

bool _blank(String? v) {
  final t = v?.trim().toLowerCase() ?? '';
  return t.isEmpty || t == '*' || t == 'any';
}

bool _mayBeTcp(String? proto) {
  final t = proto?.trim().toLowerCase() ?? '';
  if (const {'', 'any', 'all', '*', 'none'}.contains(t)) return true;
  final words = t.split(RegExp(r'[\s/+]+')).where((w) => w.isNotEmpty);
  if (words.isEmpty) return true;
  return words.any((w) => w == 'tcp' || w == 'tcpudp' || w == 'tcp_udp');
}

List<(int, int)> _portRanges(String spec) {
  final t = spec.trim().toLowerCase();
  if (const {'', 'any', 'all', '*'}.contains(t)) return const [(1, 65535)];
  final out = <(int, int)>[];
  final piece = RegExp(r'^(\d+)\s*(?:[-:]\s*(\d+))?$');
  for (final part in t.split(',')) {
    final m = piece.firstMatch(part.trim());
    if (m == null) continue;
    final a = int.parse(m.group(1)!);
    final b = int.parse(m.group(2) ?? m.group(1)!);
    if (a >= 1 && b <= 65535 && a <= b) out.add((a, b));
  }
  return out.isEmpty ? const [(1, 65535)] : out;
}

InternetAddress? _address(String text) =>
    InternetAddress.tryParse(text.trim().split('%').first);

bool _within(String target, String candidate) {
  final slash = target.indexOf('/');
  final net = _address(slash < 0 ? target : target.substring(0, slash));
  final one = _address(candidate);
  if (net == null || one == null || net.type != one.type) return false;
  final width = net.rawAddress.length * 8;
  final prefix = slash < 0
      ? width
      : int.tryParse(target.substring(slash + 1).trim());
  if (prefix == null || prefix < 0) return false;
  final a = net.rawAddress;
  final b = one.rawAddress;
  for (var bit = 0; bit < prefix && bit < width; bit++) {
    final mask = 0x80 >> (bit % 8);
    if ((a[bit ~/ 8] & mask) != (b[bit ~/ 8] & mask)) return false;
  }
  return true;
}

class _PhoneAddressCache {
  Set<String>? addresses;
  DateTime? readAt;
  bool pinned = false;

  bool get fresh =>
      addresses != null &&
      (pinned ||
          (readAt != null &&
              DateTime.now().difference(readAt!) <
                  const Duration(seconds: 10)));
}

final _phoneCache = _PhoneAddressCache();
final Map<String, Set<int>> _adminPortsByRouter = {};

@visibleForTesting
void fakePhoneAddresses(Set<String>? addresses) {
  _phoneCache
    ..pinned = addresses != null
    ..addresses = addresses == null ? null : {...addresses}
    ..readAt = addresses == null ? null : DateTime.now();
}

void rememberAdminPorts(String routerId, Set<int> ports) =>
    _adminPortsByRouter[routerId] = ports;

Set<int> adminPorts([String? routerId]) {
  final own = routerId == null ? null : _adminPortsByRouter[routerId];
  return {
    22,
    80,
    443,
    ...?own,
    if (own == null)
      for (final p in _adminPortsByRouter.values) ...p,
  };
}

void forgetAdminPorts([String? routerId]) {
  if (routerId == null) {
    _adminPortsByRouter.clear();
  } else {
    _adminPortsByRouter.remove(routerId);
  }
}

Future<Set<String>> phoneAddresses() async {
  if (_phoneCache.fresh) return _phoneCache.addresses!;
  final found = <String>{};
  final started = DateTime.now();
  try {
    final links = await NetworkInterface.list(
      includeLinkLocal: true,
    ).timeout(const Duration(seconds: 2), onTimeout: () => const []);
    for (final link in links) {
      for (final a in link.addresses) {
        final text = a.address.toLowerCase().trim();
        if (text.isNotEmpty) found.add(text);
      }
    }
  } catch (_) {}
  _phoneCache
    ..addresses = found
    ..readAt = started;
  return found;
}

bool _usable(String? v) => v != null && v.isNotEmpty && v != 'N/A';

Future<bool> isThisPhone({String? mac, String? ip}) async {
  final mine = await phoneAddresses();
  if (_usable(ip)) {
    final wanted = ip!.toLowerCase().trim();
    if (mine.contains(wanted) || mine.any((a) => _within(wanted, a))) {
      return true;
    }
  }
  if (_usable(mac)) {
    final wanted = canonicalMac(mac!);
    if (mine.any((a) => canonicalMac(a) == wanted)) return true;
  }
  return false;
}

Future<bool> wouldLockOutAdmin({
  required String target,
  required String srcZone,
  String? destZone,
  List<String> srcMac = const [],
  String? srcIp,
  String? destPort,
  String? proto,
  Set<int>? managementPorts,
  String? routerId,
}) async {
  final verdict = target.trim().toUpperCase();
  if (verdict != 'DROP' && verdict != 'REJECT') return false;
  for (final mac in srcMac) {
    if (await isThisPhone(mac: mac)) return true;
  }
  final anySource = _blank(srcIp);
  if (!anySource && await isThisPhone(ip: srcIp)) return true;
  if (srcMac.isNotEmpty || !anySource) return false;

  final from = srcZone.trim().toLowerCase();
  if (from != 'lan' && from != '*') return false;
  final to = destZone?.trim().toLowerCase() ?? '';
  if (to.isNotEmpty && to != '*' && to != 'lan') return false;
  if (!_mayBeTcp(proto)) return false;
  if (_blank(destPort)) return true;
  final ranges = _portRanges(destPort!);
  final watched = managementPorts ?? adminPorts(routerId);
  return watched.any((p) => ranges.any((r) => p >= r.$1 && p <= r.$2));
}

Future<bool> confirmNotThisPhone(
  BuildContext context, {
  String? mac,
  String? ip,
  String? hostname,
}) async {
  if (!await isThisPhone(mac: mac, ip: ip) || !context.mounted) return true;
  final who = hostname ?? ip ?? mac ?? 'Current device';
  unawaited(buzz(Buzz.medium));
  return ksConfirm(
    context,
    title: 'This is your phone',
    body:
        '$who is the phone you’re using. Doing this would cut Keystone off '
        'from the router.',
    action: 'Do it anyway',
    danger: true,
    dismissible: false,
  );
}
