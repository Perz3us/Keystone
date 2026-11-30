import 'package:keystone/core/model/devices.dart';
import 'package:keystone/utils/client_naming_helper.dart';

String macKey(String? raw) => canonicalMac(raw ?? '').toLowerCase();

int? leaseLeft(Device d, [DateTime? now]) {
  final ends = d.lease?.expires;
  if (ends == null) return null;
  final left = ends - (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
  return left > 0 ? left : null;
}

bool _real(String? v, String mac) {
  final t = v?.trim() ?? '';
  return t.isNotEmpty && t != 'Unknown' && t != '*' && canonicalMac(t) != mac;
}

String nameOf(Device d) {
  final mac = canonicalMac(d.mac ?? '');
  for (final v in [d.lease?.staticName, d.hostname ?? d.name, d.name]) {
    if (_real(v, mac)) return v!.trim();
  }
  return mac;
}

extension DeviceText on Device {
  String get macText => canonicalMac(mac ?? '');
  String get ipText {
    final ip = ipv4;
    return ip == null || ip.isEmpty ? 'N/A' : ip;
  }

  String get shownName => nameOf(this);
  bool get isOn => online == true;
  bool get isFixed =>
      lease?.isStatic == true || (lease?.staticName ?? '').trim().isNotEmpty;
}

Device placeholder(String mac) => Device.fromJson(<String, Object?>{
  'mac': macKey(mac),
  'online': false,
  'conn': 'wifi',
});

String ageWords(Duration age) {
  if (age.inSeconds < 60) return 'just now';
  if (age.inMinutes < 60) return '${age.inMinutes} min ago';
  return '${age.inHours} h ago';
}

String staleNote(DateTime at, DateTime now) =>
    "Couldn't reach the router. Showing the list from "
    '${ageWords(now.difference(at))}.';
