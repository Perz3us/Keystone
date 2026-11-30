enum LinkState { ok, weak, down, unknown }

enum HomeAction { findSpot, openModem }

class HomeStatus {
  const HomeStatus({
    required this.headline,
    required this.detail,
    required this.internet,
    required this.internetLine,
    required this.devices,
    this.tip,
    this.action,
    this.unreachable = false,
  });

  factory HomeStatus.from({
    required bool? online,
    int? uptime,
    int? signalPercent,
    String? operatorName,
    String? mode,
    required int devices,
    bool failed = false,
    String? address,
  }) {
    if (online == null) {
      return failed
          ? HomeStatus(
              headline: "Can't reach your router.",
              detail: "This phone isn't talking to your router right now.",
              internet: LinkState.unknown,
              internetLine: 'Unknown',
              devices: devices,
              unreachable: true,
            )
          : HomeStatus(
              headline: 'Checking your network…',
              detail: address == null
                  ? 'Talking to your router.'
                  : 'Talking to the router at $address.',
              internet: LinkState.unknown,
              internetLine: 'Checking',
              devices: devices,
            );
    }
    if (!online) {
      return HomeStatus(
        headline: 'The internet is down.',
        detail: 'Your Wi-Fi and devices still work.',
        internet: LinkState.down,
        internetLine: 'Not connected',
        devices: devices,
        action: signalPercent == null ? null : HomeAction.openModem,
      );
    }
    if (signalPercent != null && signalPercent < 25) {
      return HomeStatus(
        headline: 'The mobile signal is weak.',
        detail: 'Things may feel slow. Your Wi-Fi and devices are fine.',
        internet: LinkState.weak,
        internetLine: 'Signal $signalPercent%',
        devices: devices,
        tip: 'Moving the router near a window often helps.',
        action: HomeAction.findSpot,
      );
    }
    final since = uptime != null && uptime > 0
        ? 'Online for ${onlineFor(uptime)}'
        : 'Online';
    final network = [
      operatorName,
      mode,
    ].whereType<String>().where((s) => s.isNotEmpty).join(' ');
    return HomeStatus(
      headline: "Everything's working.",
      detail: network.isEmpty ? '$since.' : '$since on $network.',
      internet: LinkState.ok,
      internetLine: signalPercent == null
          ? 'Connected'
          : 'Signal $signalPercent%',
      devices: devices,
    );
  }

  final String headline;
  final String detail;
  final LinkState internet;
  final String internetLine;
  final int devices;
  final String? tip;
  final HomeAction? action;
  final bool unreachable;

  HomeStatus withNote(String note) => HomeStatus(
    headline: headline,
    detail: '$detail $note',
    internet: internet,
    internetLine: internetLine,
    devices: devices,
    tip: tip,
    action: action,
    unreachable: unreachable,
  );
}

String onlineFor(int seconds) {
  const units = [(86400, 'day'), (3600, 'hour'), (60, 'minute')];
  for (final (size, name) in units) {
    final count = seconds ~/ size;
    if (count > 0) return count == 1 ? '1 $name' : '$count ${name}s';
  }
  return 'less than a minute';
}
