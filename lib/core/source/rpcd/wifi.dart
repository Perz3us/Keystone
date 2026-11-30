import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/source/rpcd/devices.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';

final RegExp wifiIdPattern = RegExp(r'^[A-Za-z0-9_@\[\]-]{1,64}$');

String _ifaceId(Json section, int ordinal) {
  final anonymous = section['.anonymous'] == true;
  return anonymous
      ? '@wifi-iface[$ordinal]'
      : (readString(section['.name']) ?? '@wifi-iface[$ordinal]');
}

Json? _findIface(Json? values, String id) {
  var ordinal = 0;
  for (final section in uciSections(values, type: 'wifi-iface')) {
    if (_ifaceId(section, ordinal) == id || section['.name'] == id) {
      return section;
    }
    ordinal++;
  }
  return null;
}

Future<Json> buildWifi(Rpc rpc) async {
  final results = await Future.wait<Object?>([
    rpc.src<Json?>('radios', () => rpc.uci('wireless')),
    rpc.src<Json>('status', () => wirelessStatus(rpc)),
    rpc.src<List<Station>>('stations', () => loadStations(rpc)),
  ]);
  final values = results[0] as Json?;
  final status = (results[1] as Json?) ?? <String, Object?>{};
  final stations = (results[2] as List<Station>?) ?? const <Station>[];

  final ifnameOf = <String, String>{};
  final upRadios = <String, String>{};
  for (final entry in status.entries) {
    final radio = readMap(entry.value);
    final interfaces = radio?['interfaces'];
    if (interfaces is! List) continue;
    for (final iface in interfaces) {
      final map = readMap(iface);
      final section = readString(map?['section']);
      final ifname = readString(map?['ifname']);
      if (section != null && ifname != null) {
        ifnameOf[section] = ifname;
        if (radio?['up'] == true) upRadios.putIfAbsent(entry.key, () => ifname);
      }
    }
  }

  final infoByRadio = <String, Json?>{};
  final freqByRadio = <String, Json?>{};
  if (await rpc.has('iwinfo')) {
    await Future.wait([
      for (final entry in upRadios.entries) ...[
        rpc
            .opt(() => rpc.call('iwinfo', 'info', {'device': entry.value}))
            .then((reply) => infoByRadio[entry.key] = reply),
        rpc
            .opt(
              () => rpc.session<Json?>(
                'freq:${entry.key}',
                () => rpc.soft(
                  () => rpc.call('iwinfo', 'freqlist', {'device': entry.value}),
                ),
              ),
            )
            .then((reply) => freqByRadio[entry.key] = reply),
      ],
    ]);
  }

  final radios = <Json>[];
  for (final radio in uciSections(values, type: 'wifi-device')) {
    final id = readString(radio['.name']);
    if (id == null) continue;
    final statusRadio = readMap(status[id]);
    final up = statusRadio?['up'] == true;
    final live = infoByRadio[id];
    final channelText = readString(radio['channel']);
    final auto = channelText == null || channelText == 'auto';
    final uciChannel = auto ? null : readInt(channelText);
    final channel = (up ? readInt(live?['channel']) : null) ?? uciChannel;
    final hwmode = readString(radio['hwmode']);
    var band = bandOf(readString(radio['band']));
    if (band == null && hwmode != null) {
      band = hwmode.contains('g') ? '2g' : (hwmode.contains('a') ? '5g' : null);
    }
    band ??= bandOf(null, channel: channel);
    final freq = freqByRadio[id]?['results'];
    final channels = <int>[];
    if (freq is List) {
      for (final entry in freq) {
        final map = readMap(entry);
        final number = readInt(map?['channel']);
        if (number != null && map?['restricted'] != true) channels.add(number);
      }
    }
    radios.add(
      prune(<String, Object?>{
        'id': id,
        'band': band,
        'channel': channel,
        'auto_channel': auto,
        'htmode': readString(radio['htmode']),
        'txpower':
            (up ? readDouble(live?['txpower']) : null) ??
            readDouble(radio['txpower']),
        'country': readString(radio['country']),
        'up': up,
        'disabled': flag(radio['disabled']),
        'hwmodes': live == null ? null : readStrings(live['hwmodes']),
        'channels': channels.isEmpty ? null : channels,
      }),
    );
  }

  final counts = <String, int>{};
  for (final station in stations) {
    counts[station.ifname] = (counts[station.ifname] ?? 0) + 1;
  }

  final networks = <Json>[];
  var ordinal = 0;
  for (final iface in uciSections(values, type: 'wifi-iface')) {
    final id = _ifaceId(iface, ordinal++);
    final section = readString(iface['.name']);
    final ifname = section == null ? null : ifnameOf[section];
    final nets = stringList(iface['network']);
    final maclist = stringList(
      iface['maclist'],
    ).where((m) => normMac(m) != null);
    networks.add(
      prune(<String, Object?>{
        'id': id,
        'radio': readString(iface['device']),
        'ssid': readString(iface['ssid']),
        'mode': readString(iface['mode']),
        'encryption': readString(iface['encryption']),
        'hidden': flag(iface['hidden']),
        'disabled': flag(iface['disabled']),
        'up': ifname != null,
        'ifname': ifname,
        'network': nets,
        'guest': flag(iface['isolate']) || nets.any((n) => n != 'lan'),
        'stations': ifname == null ? null : (counts[ifname] ?? 0),
        'macfilter': readString(iface['macfilter']) ?? 'disable',
        'maclist_count': maclist.length,
      }),
    );
  }

  return <String, Object?>{'radios': radios, 'networks': networks};
}

Future<Json> buildWifiKey(Rpc rpc, String id) async {
  final values = await rpc.uci('wireless');
  final section = _findIface(values, id);
  if (section == null) {
    throw CoreError.notFound(agentCode: AgentErrorCode.notFound);
  }
  return prune(<String, Object?>{
    'ssid': readString(section['ssid']),
    'encryption': readString(section['encryption']),
    'key': cleanKey(section['key']),
  });
}

String? cleanKey(Object? value) {
  if (value is! String || value.isEmpty) return null;
  return value;
}
