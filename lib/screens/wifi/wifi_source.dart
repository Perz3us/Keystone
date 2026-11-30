import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/screens/wifi/wifi_info.dart';
import 'package:keystone/utils/client_naming_helper.dart';

enum Security { wpa3, wpa23, wpa2, wpa, owe, wep, enterprise, open, unknown }

Security securityOf(String? encryption) {
  final text = (encryption ?? '').trim().toLowerCase();
  if (text.isEmpty || text == 'none') return Security.open;
  if (text.startsWith('sae-mixed')) return Security.wpa23;
  if (text.startsWith('sae')) return Security.wpa3;
  if (text.startsWith('owe')) return Security.owe;
  if (text.contains('psk2')) return Security.wpa2;
  if (text.contains('psk')) return Security.wpa;
  if (text.contains('wep')) return Security.wep;
  if (text.startsWith('wpa')) return Security.enterprise;
  return Security.unknown;
}

String securityWord(Security s) => switch (s) {
  Security.wpa3 => 'WPA3',
  Security.wpa23 => 'WPA2/WPA3',
  Security.wpa2 => 'WPA2',
  Security.wpa => 'WPA (old)',
  Security.owe => 'Enhanced Open',
  Security.wep => 'WEP (unsafe)',
  Security.open => 'No password',
  Security.enterprise => 'Enterprise',
  Security.unknown => 'Secured',
};

bool needsPassword(Security s) => s != Security.open && s != Security.owe;

String qrType(Security s) => switch (s) {
  Security.open || Security.owe => 'nopass',
  Security.wpa3 => 'SAE',
  Security.wep => 'WEP',
  _ => 'WPA',
};

bool isAp(WifiNetwork n) {
  final mode = n.mode?.toLowerCase();
  return mode == 'ap' || mode == 'master';
}

List<WifiNetwork> apsOf(WifiData? data) => [
  if (data != null)
    for (final n in data.networks)
      if (isAp(n)) n,
];

bool isGuest(WifiNetwork n, Set<String> custom, Set<String> excluded) {
  final id = n.id ?? '';
  final ifname = n.ifname ?? '';
  if (excluded.contains(id) || excluded.contains(ifname)) return false;
  if (custom.contains(id) || custom.contains(ifname)) return true;
  if (n.guest == true) return true;
  bool tagged(String s) {
    final low = s.toLowerCase();
    return low.contains('guest') || low.contains('gst');
  }

  if (n.network.any(tagged) || tagged(id) || tagged(ifname)) return true;
  final ssid = (n.ssid ?? '').toLowerCase();
  return const ['guest', 'gst', 'visitor', 'visit'].any(ssid.contains);
}

WifiRadio? radioOf(WifiData? data, String? id) {
  if (data == null || id == null) return null;
  for (final r in data.radios) {
    if (r.id == id) return r;
  }
  return null;
}

String bandLabel(WifiRadio? radio) {
  if (radio == null) return 'Wi-Fi';
  switch (radio.band) {
    case Band.g2:
      return '2.4 GHz';
    case Band.g5:
      return '5 GHz';
    case Band.g6:
      return '6 GHz';
    case Band.g60:
      return '60 GHz';
    case Band.unknown:
      final ch = radio.channel;
      if (ch != null && ch > 14) return '5 GHz';
      if (ch != null && ch >= 1) return '2.4 GHz';
      return 'Wi-Fi';
  }
}

bool isEnabled(WifiData? data, WifiNetwork n) =>
    n.disabled != true && radioOf(data, n.radio)?.disabled != true;

WifiNetwork? homeAp(WifiData? data, Set<String> custom, Set<String> excluded) {
  final homes = [
    for (final n in apsOf(data))
      if (!isGuest(n, custom, excluded)) n,
  ];
  for (final n in homes) {
    if (isEnabled(data, n)) return n;
  }
  return homes.isEmpty ? null : homes.first;
}

WifiNetwork? guestAp(WifiData? data, Set<String> custom, Set<String> excluded) {
  for (final n in apsOf(data)) {
    if (isGuest(n, custom, excluded)) return n;
  }
  return null;
}

int _stations(Iterable<WifiNetwork> nets) =>
    nets.fold(0, (sum, n) => sum + (n.stations ?? 0));

List<WifiBand> bandsOf(
  WifiData? data,
  Set<String> custom,
  Set<String> excluded,
) {
  if (data == null) return const [];
  final out = <WifiBand>[];
  for (final radio in data.radios) {
    final nets = [
      for (final n in apsOf(data))
        if (n.radio == radio.id && !isGuest(n, custom, excluded)) n,
    ];
    if (nets.isEmpty || radio.id == null) continue;
    out.add(
      WifiBand(
        radio: radio.id!,
        label: bandLabel(radio),
        on: radio.disabled != true,
        devices: _stations(nets),
      ),
    );
  }
  return out;
}

WifiNet netOf(
  WifiData? data,
  WifiNetwork n, {
  String? key,
  required int devices,
}) => WifiNet(
  ssid: n.ssid ?? '',
  key: key,
  security: qrType(securityOf(n.encryption)),
  hidden: n.hidden == true,
  enabled: isEnabled(data, n),
  devices: devices,
  section: n.id,
);

WifiNet? homeNet(
  WifiData? data,
  Set<String> custom,
  Set<String> excluded, {
  String? key,
}) {
  final ap = homeAp(data, custom, excluded);
  if (ap == null) return null;
  final devices = _stations([
    for (final n in apsOf(data))
      if (!isGuest(n, custom, excluded)) n,
  ]);
  return netOf(data, ap, key: key, devices: devices);
}

WifiNet? guestNet(
  WifiData? data,
  Set<String> custom,
  Set<String> excluded, {
  String? key,
}) {
  final ap = guestAp(data, custom, excluded);
  if (ap == null) return null;
  final devices = _stations([
    for (final n in apsOf(data))
      if (isGuest(n, custom, excluded)) n,
  ]);
  return netOf(data, ap, key: key, devices: devices);
}

String radioLine(WifiRadio r) {
  final parts = <String>[
    r.autoChannel == true || r.channel == null
        ? 'Channel auto'
        : 'Channel ${r.channel}',
    if ((r.htmode ?? '').isNotEmpty) r.htmode!,
    if (r.txpower != null) '${r.txpower!.round()} dBm',
    if ((r.country ?? '').isNotEmpty) r.country!,
  ];
  return parts.join(' · ');
}

List<Device> stationsOf(DevicesData? devices, WifiData? data, WifiNetwork net) {
  if (devices == null) return const [];
  final band = radioOf(data, net.radio)?.band;
  return [
    for (final d in devices.devices)
      if (d.conn == ConnKind.wifi && d.online == true)
        if ((d.iface ?? '').isNotEmpty
            ? (d.iface == net.id || d.iface == net.ifname)
            : (d.ssid == net.ssid && (band == null || d.band == band)))
          d,
  ];
}

Device? thisPhone(DevicesData? devices, Set<String> local) {
  if (devices == null || local.isEmpty) return null;
  final addresses = {for (final a in local) a.toLowerCase().trim()};
  final macs = {for (final a in local) canonicalMac(a)};
  for (final d in devices.devices) {
    final ip = d.ipv4?.toLowerCase();
    if (ip != null && addresses.contains(ip)) return d;
    if (d.ipv6.any((a) => addresses.contains(a.toLowerCase()))) return d;
    final mac = d.mac;
    if (mac != null && macs.contains(canonicalMac(mac))) {
      return d;
    }
  }
  return null;
}

bool phoneOn(
  Device? phone,
  DevicesData? devices,
  WifiData? data,
  WifiNetwork n,
) {
  if (phone == null) return false;
  return stationsOf(devices, data, n).any((d) => d.mac == phone.mac);
}

bool phoneOnRadio(
  Device? phone,
  DevicesData? devices,
  WifiData? data,
  String radio,
) {
  if (phone == null || data == null) return false;
  return data.networks.any(
    (n) => n.radio == radio && phoneOn(phone, devices, data, n),
  );
}

Set<int> validChannels(Band band, String? country) {
  final cc = (country ?? '').toUpperCase();
  switch (band) {
    case Band.g2:
      final top = cc == 'US' || cc == 'CA' ? 11 : 13;
      return {for (var c = 1; c <= top; c++) c};
    case Band.g5:
      return {
        36,
        40,
        44,
        48,
        for (var c = 52; c <= 64; c += 4) c,
        for (var c = 100; c <= 144; c += 4) c,
        for (var c = 149; c <= 165; c += 4) c,
      };
    case Band.g6:
      return {for (var c = 1; c <= 233; c += 4) c};
    default:
      return {1, 6, 11};
  }
}

const countryNames = <String, String>{
  '00': 'World / Global (Universal)',
  'AE': 'United Arab Emirates',
  'AR': 'Argentina',
  'AT': 'Austria',
  'AU': 'Australia',
  'BE': 'Belgium',
  'BR': 'Brazil',
  'CA': 'Canada',
  'CH': 'Switzerland',
  'CL': 'Chile',
  'CN': 'China',
  'CZ': 'Czech Republic',
  'DE': 'Germany',
  'DK': 'Denmark',
  'ES': 'Spain',
  'FI': 'Finland',
  'FR': 'France',
  'GB': 'United Kingdom',
  'GR': 'Greece',
  'HK': 'Hong Kong',
  'HU': 'Hungary',
  'ID': 'Indonesia',
  'IE': 'Ireland',
  'IL': 'Israel',
  'IN': 'India',
  'IT': 'Italy',
  'JP': 'Japan',
  'KR': 'South Korea',
  'MX': 'Mexico',
  'MY': 'Malaysia',
  'NL': 'Netherlands',
  'NO': 'Norway',
  'NZ': 'New Zealand',
  'PH': 'Philippines',
  'PL': 'Poland',
  'PT': 'Portugal',
  'RO': 'Romania',
  'SA': 'Saudi Arabia',
  'SE': 'Sweden',
  'SG': 'Singapore',
  'TH': 'Thailand',
  'TR': 'Turkey',
  'TW': 'Taiwan',
  'US': 'United States',
  'VN': 'Vietnam',
  'ZA': 'South Africa',
};

List<String> fallbackChannels(Band band) => switch (band) {
  Band.g2 => [for (var c = 1; c <= 13; c++) '$c'],
  Band.g5 || Band.g6 => [
    for (var c = 36; c <= 64; c += 4) '$c',
    for (var c = 100; c <= 144; c += 4) '$c',
    for (var c = 149; c <= 165; c += 4) '$c',
  ],
  _ => const [],
};

List<String> fallbackModes(Band band) => band == Band.g2
    ? const ['HT20', 'HT40']
    : const [
        'HT20',
        'HT40',
        'VHT20',
        'VHT40',
        'VHT80',
        'VHT160',
        'HE20',
        'HE40',
        'HE80',
        'HE160',
        'EHT20',
        'EHT40',
        'EHT80',
        'EHT160',
        'EHT320',
      ];

String htmodeLabel(String mode) {
  final m = RegExp(r'^(HT|VHT|HE|EHT)(\d+)$').firstMatch(mode);
  if (m == null) return mode;
  final gen = switch (m[1]) {
    'HT' => 'Wi-Fi 4',
    'VHT' => 'Wi-Fi 5',
    'HE' => 'Wi-Fi 6',
    _ => 'Wi-Fi 7',
  };
  return '${m[2]} MHz, $gen';
}

const fallbackTxpowers = <int>[30, 23, 20, 17, 14, 10];
