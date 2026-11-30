import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

class WifiRadio {
  const WifiRadio({
    required this.id,
    required this.band,
    required this.channel,
    required this.autoChannel,
    required this.htmode,
    required this.txpower,
    required this.country,
    required this.up,
    required this.disabled,
    required this.hwmodes,
    required this.channels,
    required this.raw,
  });

  factory WifiRadio.fromJson(Map<String, Object?> json) {
    return WifiRadio(
      id: readString(json['id']),
      band: Band.from(json['band']),
      channel: readInt(json['channel']),
      autoChannel: readBool(json['auto_channel']),
      htmode: readString(json['htmode']),
      txpower: readDouble(json['txpower']),
      country: readString(json['country']),
      up: readBool(json['up']),
      disabled: readBool(json['disabled']),
      hwmodes: readStrings(json['hwmodes']),
      channels: readInts(json['channels']),
      raw: json,
    );
  }

  final String? id;
  final Band band;
  final int? channel;
  final bool? autoChannel;
  final String? htmode;
  final double? txpower;
  final String? country;
  final bool? up;
  final bool? disabled;
  final List<String> hwmodes;
  final List<int> channels;
  final Map<String, Object?> raw;
}

class WifiNetwork {
  const WifiNetwork({
    required this.id,
    required this.radio,
    required this.ssid,
    required this.mode,
    required this.encryption,
    required this.hidden,
    required this.disabled,
    required this.up,
    required this.ifname,
    required this.network,
    required this.guest,
    required this.stations,
    required this.macfilter,
    required this.maclistCount,
    required this.raw,
  });

  factory WifiNetwork.fromJson(Map<String, Object?> json) {
    final raw = <String, Object?>{...json};
    raw.remove('key');
    return WifiNetwork(
      id: readString(json['id']),
      radio: readString(json['radio']),
      ssid: readString(json['ssid']),
      mode: readString(json['mode']),
      encryption: readString(json['encryption']),
      hidden: readBool(json['hidden']),
      disabled: readBool(json['disabled']),
      up: readBool(json['up']),
      ifname: readString(json['ifname']),
      network: readStrings(json['network']),
      guest: readBool(json['guest']),
      stations: readInt(json['stations']),
      macfilter: MacFilter.from(json['macfilter']),
      maclistCount: readInt(json['maclist_count']),
      raw: raw,
    );
  }

  final String? id;
  final String? radio;
  final String? ssid;
  final String? mode;
  final String? encryption;
  final bool? hidden;
  final bool? disabled;
  final bool? up;
  final String? ifname;
  final List<String> network;
  final bool? guest;
  final int? stations;
  final MacFilter macfilter;
  final int? maclistCount;
  final Map<String, Object?> raw;
}

class WifiData {
  const WifiData({
    required this.radios,
    required this.networks,
    required this.raw,
  });

  factory WifiData.fromJson(Map<String, Object?> json) {
    return WifiData(
      radios: readList(json['radios'], WifiRadio.fromJson),
      networks: readList(json['networks'], WifiNetwork.fromJson),
      raw: json,
    );
  }

  final List<WifiRadio> radios;
  final List<WifiNetwork> networks;
  final Map<String, Object?> raw;
}

class WifiKey {
  const WifiKey({
    required this.ssid,
    required this.encryption,
    required this.key,
    required this.raw,
  });

  factory WifiKey.fromJson(Map<String, Object?> json) {
    return WifiKey(
      ssid: readString(json['ssid']),
      encryption: readString(json['encryption']),
      key: readString(json['key']),
      raw: json,
    );
  }

  final String? ssid;
  final String? encryption;
  final String? key;
  final Map<String, Object?> raw;
}
