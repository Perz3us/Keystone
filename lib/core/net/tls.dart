import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/routers/kv.dart';

enum CertDecision { accept, pinAndAccept, untrusted, changed }

String normalizeHost(String host) {
  var value = host.trim().toLowerCase();
  if (value.length >= 2 && value.startsWith('[') && value.endsWith(']')) {
    value = value.substring(1, value.length - 1);
  }
  return value;
}

bool isPrivateHost(String host) {
  final value = normalizeHost(host);
  if (value.isEmpty) return false;
  if (value == 'localhost' || value == 'openwrt') return true;
  if (value.endsWith('.lan') || value.endsWith('.local')) return true;
  final address = InternetAddress.tryParse(value);
  if (address == null) return false;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    if (bytes.length != 4) return false;
    if (bytes[0] == 127) return true;
    if (bytes[0] == 10) return true;
    if (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) return true;
    if (bytes[0] == 192 && bytes[1] == 168) return true;
    if (bytes[0] == 169 && bytes[1] == 254) return true;
    return false;
  }
  if (bytes.length != 16) return false;
  var onlyLast = true;
  for (var i = 0; i < 15; i++) {
    if (bytes[i] != 0) {
      onlyLast = false;
      break;
    }
  }
  if (onlyLast && bytes[15] == 1) return true;
  if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
  if ((bytes[0] & 0xfe) == 0xfc) return true;
  return false;
}

class CertPolicy {
  const CertPolicy._();

  static String pinKey(String host, int port) => '${normalizeHost(host)}:$port';

  static CertDecision decide(
    String host,
    int port,
    String fingerprint,
    Map<String, String> pins,
  ) {
    final saved = pins[pinKey(host, port)];
    if (saved != null && saved.isNotEmpty) {
      return saved == fingerprint ? CertDecision.accept : CertDecision.changed;
    }
    if (isPrivateHost(host)) return CertDecision.pinAndAccept;
    return CertDecision.untrusted;
  }
}

String certificateFingerprint(X509Certificate certificate) =>
    sha256.convert(certificate.der).toString();

class PinStore {
  PinStore(this.store);

  static const String storageKey = 'accepted_certificates';

  final KeyValueStore store;
  final SerialQueue _queue = SerialQueue();

  Future<Map<String, String>> load() async {
    try {
      return await loadStrict();
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<Map<String, String>> loadStrict() async {
    final raw = await store.read(storageKey);
    if (raw == null || raw.isEmpty) return <String, String>{};
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return <String, String>{};
    }
    if (decoded is! Map) return <String, String>{};
    final pins = <String, String>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value is String) pins[entry.key.toString()] = value;
    }
    return pins;
  }

  Future<void> accept(CertInfo info) {
    return _queue.run(() async {
      final pins = await loadStrict();
      pins[CertPolicy.pinKey(info.host, info.port)] = info.fingerprint;
      await store.write(storageKey, jsonEncode(pins));
    });
  }

  Future<void> clearFor(String host, int port) {
    return _queue.run(() async {
      final pins = await loadStrict();
      final name = normalizeHost(host);
      final before = pins.length;
      pins.removeWhere((key, _) {
        final lower = key.toLowerCase();
        if (lower == name) return true;
        final cut = lower.lastIndexOf(':');
        if (cut == -1) return false;
        if (int.tryParse(lower.substring(cut + 1)) == null) return false;
        return normalizeHost(lower.substring(0, cut)) == name;
      });
      if (pins.length == before) return;
      await store.write(storageKey, jsonEncode(pins));
    });
  }

  Future<void> clearAll() => _queue.run(() => store.delete(storageKey));
}

class TlsGuard {
  TlsGuard(this.pins);

  final PinStore pins;
  Map<String, String> _pins = <String, String>{};
  final Map<String, CoreError> _errors = <String, CoreError>{};

  Future<void>? _loaded;

  Future<void> primePins() async {
    _pins = await pins.loadStrict();
  }

  Future<void> ready() {
    final existing = _loaded;
    if (existing != null) return existing;
    final loading = primePins();
    _loaded = loading;
    unawaited(
      loading.then(
        (_) {},
        onError: (Object _) {
          if (identical(_loaded, loading)) _loaded = null;
        },
      ),
    );
    return loading;
  }

  bool check(X509Certificate certificate, String host, int port) {
    final fingerprint = certificateFingerprint(certificate);
    final info = CertInfo(
      host: host,
      port: port,
      subject: certificate.subject,
      issuer: certificate.issuer,
      validFrom: certificate.startValidity,
      validTo: certificate.endValidity,
      fingerprint: fingerprint,
    );
    final key = CertPolicy.pinKey(host, port);
    switch (CertPolicy.decide(host, port, fingerprint, _pins)) {
      case CertDecision.accept:
        return true;
      case CertDecision.pinAndAccept:
        _pins[key] = fingerprint;
        unawaited(pins.accept(info).catchError((Object _) {}));
        return true;
      case CertDecision.untrusted:
        _errors[key] = CoreError.certUntrusted(info);
        return false;
      case CertDecision.changed:
        _errors[key] = CoreError.certChanged(info, _pins[key] ?? '');
        return false;
    }
  }

  CoreError? takeError(String host, int port) =>
      _errors.remove(CertPolicy.pinKey(host, port));
}
