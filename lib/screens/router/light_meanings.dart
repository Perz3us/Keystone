import 'package:keystone/screens/router/router_lights.dart';

class LightRow {
  const LightRow(this.name, this.color, this.meaning);

  final String name;
  final LightColor color;
  final String meaning;
}

String signalQuality(int percent) {
  if (percent >= 60) return 'Good';
  if (percent >= 30) return 'Fair';
  return 'Weak';
}

const _phoneWords = <String, String>{
  'idle': 'Line ready',
  'ringing': 'Ringing',
  'talking': 'In a call',
  'calling': 'Calling',
  'dialtone': 'Off the hook',
  'digits': 'Dialling',
  'busy': 'Busy',
};

List<LightRow> lightMeanings(
  RouterLights lights, {
  int? signalPercent,
  String? mode,
  int? wifiNetworksOn,
  String? phoneState,
}) {
  final slot = lights.slots;
  bool lit(int i) => slot[i] != LightColor.off;
  final fiveG = switch (slot[1]) {
    LightColor.off => 'Off',
    LightColor.red =>
      mode == null || mode.isEmpty ? 'No 5G here' : 'No 5G here, using $mode',
    _ => '5G connected',
  };
  final signal = !lit(2)
      ? 'No signal'
      : signalPercent == null
      ? 'On'
      : '${signalQuality(signalPercent)} · $signalPercent%';
  final wifi = !lit(3)
      ? 'Off'
      : wifiNetworksOn == null
      ? 'On'
      : '$wifiNetworksOn ${wifiNetworksOn == 1 ? 'network' : 'networks'} on';
  final phone = lit(5)
      ? _phoneWords[phoneState] ?? 'Line ready'
      : 'No phone line';
  final words = [
    lit(0) ? 'On' : 'Off',
    fiveG,
    signal,
    wifi,
    lit(4) ? 'Connected' : 'Not connected',
    phone,
  ];
  return [for (var i = 0; i < 6; i++) LightRow(_titles[i], slot[i], words[i])];
}

const _titles = ['Power', '5G', 'Mobile signal', 'Wi-Fi', 'Internet', 'Phone'];
