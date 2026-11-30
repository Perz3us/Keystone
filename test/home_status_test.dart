import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/screens/home/home_status.dart';

void main() {
  test('still loading says so, never "working"', () {
    final s = HomeStatus.from(online: null, devices: 0, address: '192.168.1.1');
    expect(s.headline, 'Checking your network…');
    expect(s.detail, 'Talking to the router at 192.168.1.1.');
    expect(s.unreachable, isFalse);
    expect(s.internet, LinkState.unknown);
    expect(s.internetLine, 'Checking');
  });

  test('loading without an address', () {
    final s = HomeStatus.from(online: null, devices: 0);
    expect(s.detail, 'Talking to your router.');
  });

  test('a failed first load stops saying "checking"', () {
    final s = HomeStatus.from(online: null, failed: true, devices: 0);
    expect(s.headline, "Can't reach your router.");
    expect(s.detail, "This phone isn't talking to your router right now.");
    expect(s.unreachable, isTrue);
    expect(s.internet, LinkState.unknown);
    expect(s.internetLine, 'Unknown');
  });

  test('all good names the time online and the network', () {
    final s = HomeStatus.from(
      online: true,
      uptime: 3 * 86400,
      signalPercent: 73,
      operatorName: 'airtel',
      mode: 'LTE',
      devices: 7,
    );
    expect(s.headline, "Everything's working.");
    expect(s.detail, 'Online for 3 days on airtel LTE.');
    expect(s.internet, LinkState.ok);
    expect(s.internetLine, 'Signal 73%');
    expect(s.tip, isNull);
    expect(s.devices, 7);
  });

  test('a router without a modem uses the cable link alone', () {
    final s = HomeStatus.from(online: true, uptime: 5 * 3600, devices: 2);
    expect(s.detail, 'Online for 5 hours.');
    expect(s.internetLine, 'Connected');
  });

  test('no uptime still says online', () {
    expect(HomeStatus.from(online: true, devices: 1).detail, 'Online.');
    expect(
      HomeStatus.from(online: true, uptime: 0, mode: '', devices: 1).detail,
      'Online.',
    );
  });

  test('weak signal points at one thing to do', () {
    final s = HomeStatus.from(online: true, signalPercent: 18, devices: 7);
    expect(s.headline, 'The mobile signal is weak.');
    expect(s.detail, 'Things may feel slow. Your Wi-Fi and devices are fine.');
    expect(s.internet, LinkState.weak);
    expect(s.internetLine, 'Signal 18%');
    expect(s.tip, 'Moving the router near a window often helps.');
    expect(s.action, HomeAction.findSpot);
  });

  test('25 percent is not weak', () {
    expect(
      HomeStatus.from(online: true, signalPercent: 25, devices: 1).internet,
      LinkState.ok,
    );
  });

  test('the internet being down comes before a weak signal', () {
    final s = HomeStatus.from(online: false, signalPercent: 10, devices: 3);
    expect(s.headline, 'The internet is down.');
    expect(s.detail, 'Your Wi-Fi and devices still work.');
    expect(s.internet, LinkState.down);
    expect(s.internetLine, 'Not connected');
    expect(s.action, HomeAction.openModem);
  });

  test('down without a modem offers no action', () {
    expect(HomeStatus.from(online: false, devices: 0).action, isNull);
  });

  test('time online in plain words', () {
    expect(onlineFor(0), 'less than a minute');
    expect(onlineFor(59), 'less than a minute');
    expect(onlineFor(60), '1 minute');
    expect(onlineFor(12 * 60), '12 minutes');
    expect(onlineFor(3600), '1 hour');
    expect(onlineFor(86400), '1 day');
    expect(onlineFor(2 * 86400 + 5), '2 days');
  });
}
