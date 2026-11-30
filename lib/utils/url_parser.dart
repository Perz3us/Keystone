// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

class RouterAddress {
  const RouterAddress({
    required this.host,
    required this.port,
    required this.useHttps,
    required this.isValid,
    this.error,
  });

  const RouterAddress.rejected(String this.error)
    : host = '',
      port = 80,
      useHttps = false,
      isValid = false;

  final String host;
  final int port;
  final bool useHttps;
  final bool isValid;
  final String? error;

  String get hostWithPort =>
      port == (useHttps ? 443 : 80) ? host : '$host:$port';
}

final _bracketedV6 = RegExp(r'\[([^\]]+)\](?::(\d+))?');

int? _validPort(String text) {
  final n = int.tryParse(text);
  return n != null && n > 0 && n < 65536 ? n : null;
}

bool _looksSecure(int port) => port == 443 || port == 8443;

bool _plausibleHost(String host) =>
    host.isNotEmpty &&
    (InternetAddress.tryParse(host) != null ||
        Uri.tryParse('http://$host')?.hasAuthority == true);

RouterAddress parseRouterAddress(String input) {
  final text = input.trim().replaceFirst(RegExp(r'/+$'), '');
  final lower = text.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return _fromUrl(text);
  }
  final parts = text.split(':');
  if (parts.length == 1) {
    return RouterAddress(
      host: text,
      port: 80,
      useHttps: false,
      isValid: _plausibleHost(text),
    );
  }
  if (parts.length == 2) {
    final port = _validPort(parts[1]);
    if (port == null) {
      return const RouterAddress.rejected('That port number isn’t valid.');
    }
    return RouterAddress(
      host: parts[0],
      port: port,
      useHttps: _looksSecure(port),
      isValid: _plausibleHost(parts[0]),
    );
  }
  if (text.contains('[') && text.contains(']')) return _fromBracketed(text);
  if (InternetAddress.tryParse(text)?.type == InternetAddressType.IPv6) {
    return RouterAddress(
      host: '[$text]',
      port: 80,
      useHttps: false,
      isValid: true,
    );
  }
  return const RouterAddress.rejected('That address doesn’t look right.');
}

RouterAddress _fromUrl(String text) {
  final Uri uri;
  try {
    uri = Uri.parse(text);
  } on FormatException {
    return const RouterAddress.rejected('That web address isn’t valid.');
  }
  final secure = uri.scheme.toLowerCase() == 'https';
  return RouterAddress(
    host: uri.host,
    port: uri.hasPort ? uri.port : (secure ? 443 : 80),
    useHttps: secure,
    isValid: uri.host.isNotEmpty,
  );
}

RouterAddress _fromBracketed(String text) {
  final m = _bracketedV6.firstMatch(text);
  if (m == null) {
    return const RouterAddress.rejected('That IPv6 address isn’t valid.');
  }
  final port = m.group(2) == null ? null : _validPort(m.group(2)!);
  return RouterAddress(
    host: '[${m.group(1)}]',
    port: port ?? 80,
    useHttps: port != null && _looksSecure(port),
    isValid: true,
  );
}
