import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';

import '../../core/t07_support.dart';

WifiNetwork net(Map<String, Object?> over) => WifiNetwork.fromJson({
  'id': 'n',
  'radio': 'radio0',
  'ssid': 'Home',
  'mode': 'ap',
  'encryption': 'psk2',
  ...over,
});

WifiRadio radio(Map<String, Object?> over) =>
    WifiRadio.fromJson({'id': 'radio0', 'band': '5g', ...over});

WifiData data(
  List<Map<String, Object?>> radios,
  List<Map<String, Object?>> nets,
) => WifiData.fromJson({'radios': radios, 'networks': nets});

void main() {
  const none = <String>{};

  group('AP filter and guest rules', () {
    test('only ap and master (any case) are APs', () {
      final d = data(
        [
          {'id': 'radio0', 'band': '5g'},
        ],
        [
          {'id': 'a', 'radio': 'radio0', 'mode': 'AP'},
          {'id': 'b', 'radio': 'radio0', 'mode': 'master'},
          {'id': 'c', 'radio': 'radio0', 'mode': 'sta'},
          {'id': 'd', 'radio': 'radio0'},
        ],
      );
      expect(apsOf(d).map((n) => n.id), ['a', 'b']);
      expect(apsOf(null), isEmpty);
    });

    test('excluded beats custom beats model beats names', () {
      final named = net({'id': 'x', 'ssid': 'My Guest'});
      expect(isGuest(named, none, none), isTrue);
      expect(isGuest(named, none, {'x'}), isFalse);
      expect(isGuest(named, {'x'}, {'x'}), isFalse);
      final plain = net({'id': 'p', 'ifname': 'wlan0'});
      expect(isGuest(plain, none, none), isFalse);
      expect(isGuest(plain, {'wlan0'}, none), isTrue);
      expect(isGuest(net({'guest': true}), none, none), isTrue);
      expect(
        isGuest(
          net({
            'network': ['lan_gst'],
          }),
          none,
          none,
        ),
        isTrue,
      );
      expect(isGuest(net({'id': 'guest0'}), none, none), isTrue);
      expect(isGuest(net({'ifname': 'phy0-gst1'}), none, none), isTrue);
      expect(isGuest(net({'ssid': 'Visitor Wi-Fi'}), none, none), isTrue);
      expect(isGuest(net({'ssid': 'Visit us'}), none, none), isTrue);
      expect(isGuest(net({'ssid': 'Cafe'}), none, none), isFalse);
    });

    test('guest rules tolerate null fields', () {
      final bare = WifiNetwork.fromJson(const {});
      expect(isGuest(bare, none, none), isFalse);
      expect(isEnabled(null, bare), isTrue);
    });
  });

  group('labels, enabled, bands', () {
    test('band labels, with the unknown band guessed from the channel', () {
      expect(bandLabel(radio({'band': '2g'})), '2.4 GHz');
      expect(bandLabel(radio({'band': '5g'})), '5 GHz');
      expect(bandLabel(radio({'band': '6g'})), '6 GHz');
      expect(bandLabel(radio({'band': '60g'})), '60 GHz');
      expect(bandLabel(radio({'band': 'x', 'channel': 44})), '5 GHz');
      expect(bandLabel(radio({'band': 'x', 'channel': 6})), '2.4 GHz');
      expect(bandLabel(radio({'band': 'x'})), 'Wi-Fi');
      expect(bandLabel(null), 'Wi-Fi');
    });

    test('a network is enabled only when its radio is too', () {
      final d = data(
        [
          {'id': 'radio0', 'band': '5g', 'disabled': true},
          {'id': 'radio1', 'band': '2g'},
        ],
        [
          {'id': 'a', 'radio': 'radio0'},
          {'id': 'b', 'radio': 'radio1'},
          {'id': 'c', 'radio': 'radio1', 'disabled': true},
        ],
      );
      expect(isEnabled(d, d.networks[0]), isFalse);
      expect(isEnabled(d, d.networks[1]), isTrue);
      expect(isEnabled(d, d.networks[2]), isFalse);
    });

    test('home AP picks an enabled one first and skips guests', () {
      final d = data(
        [
          {'id': 'radio0', 'band': '5g', 'disabled': true},
          {'id': 'radio1', 'band': '2g'},
        ],
        [
          {'id': 'g', 'radio': 'radio1', 'mode': 'ap', 'guest': true},
          {'id': 'a', 'radio': 'radio0', 'mode': 'ap', 'ssid': 'A'},
          {'id': 'b', 'radio': 'radio1', 'mode': 'ap', 'ssid': 'B'},
        ],
      );
      expect(homeAp(d, none, none)?.id, 'b');
      expect(guestAp(d, none, none)?.id, 'g');
      final off = data(
        [
          {'id': 'radio0', 'band': '5g', 'disabled': true},
        ],
        [
          {'id': 'a', 'radio': 'radio0', 'mode': 'ap'},
        ],
      );
      expect(homeAp(off, none, none)?.id, 'a');
      expect(homeAp(null, none, none), isNull);
    });

    test('bands skip guest-only radios and sum stations', () {
      final d = data(
        [
          {'id': 'radio0', 'band': '5g'},
          {'id': 'radio1', 'band': '2g', 'disabled': true},
          {'id': 'radio2', 'band': '6g'},
        ],
        [
          {'id': 'a', 'radio': 'radio0', 'mode': 'ap', 'stations': 2},
          {'id': 'b', 'radio': 'radio0', 'mode': 'ap', 'stations': 3},
          {'id': 'c', 'radio': 'radio1', 'mode': 'ap', 'stations': 1},
          {'id': 'g', 'radio': 'radio2', 'mode': 'ap', 'guest': true},
        ],
      );
      final bands = bandsOf(d, none, none);
      expect(bands.map((b) => b.radio), ['radio0', 'radio1']);
      expect(bands[0].devices, 5);
      expect(bands[0].on, isTrue);
      expect(bands[1].on, isFalse);
    });

    test('home and guest nets sum their own stations', () {
      final d = WifiData.fromJson(fixtureData('wifi'));
      final home = homeNet(d, none, none, key: 'k')!;
      expect(home.ssid, 'TestHome');
      expect(home.key, 'k');
      expect(home.devices, 3);
      expect(home.security, 'WPA');
      expect(home.section, 'default');
      final guest = guestNet(d, none, none)!;
      expect(guest.devices, 1);
      expect(guest.open, isTrue);
      expect(guest.hidden, isTrue);
      expect(guest.enabled, isFalse);
    });
  });

  group('security', () {
    test('every encryption maps to a word and QR type', () {
      final cases = <String?, (Security, String, String)>{
        'sae-mixed': (Security.wpa23, 'WPA2/WPA3', 'WPA'),
        'sae-mixed+ccmp': (Security.wpa23, 'WPA2/WPA3', 'WPA'),
        'sae': (Security.wpa3, 'WPA3', 'SAE'),
        'owe': (Security.owe, 'Enhanced Open', 'nopass'),
        'psk2': (Security.wpa2, 'WPA2', 'WPA'),
        'psk2+ccmp': (Security.wpa2, 'WPA2', 'WPA'),
        'psk': (Security.wpa, 'WPA (old)', 'WPA'),
        'psk-mixed': (Security.wpa, 'WPA (old)', 'WPA'),
        'wep-open': (Security.wep, 'WEP (unsafe)', 'WEP'),
        'wpa2': (Security.enterprise, 'Enterprise', 'WPA'),
        'none': (Security.open, 'No password', 'nopass'),
        '': (Security.open, 'No password', 'nopass'),
        null: (Security.open, 'No password', 'nopass'),
        'weird': (Security.unknown, 'Secured', 'WPA'),
      };
      cases.forEach((enc, want) {
        final s = securityOf(enc);
        expect(s, want.$1, reason: '$enc');
        expect(securityWord(s), want.$2, reason: '$enc');
        expect(qrType(s), want.$3, reason: '$enc');
      });
      expect(needsPassword(Security.owe), isFalse);
      expect(needsPassword(Security.wpa2), isTrue);
    });
  });

  group('radio line', () {
    test('auto channel, tx power and country', () {
      expect(
        radioLine(
          radio({
            'auto_channel': true,
            'htmode': 'HE80',
            'txpower': 23.4,
            'country': 'US',
          }),
        ),
        'Channel auto · HE80 · 23 dBm · US',
      );
      expect(radioLine(radio({'channel': 36})), 'Channel 36');
      expect(radioLine(radio({})), 'Channel auto');
    });
  });

  group('stations and this phone', () {
    final wifi = WifiData.fromJson(fixtureData('wifi'));
    final devices = DevicesData.fromJson(fixtureData('devices'));

    test('stations match by iface, then by ssid and band', () {
      final home = wifi.networks.first;
      expect(stationsOf(devices, wifi, home).map((d) => d.mac), [
        'aa:bb:cc:dd:ee:01',
      ]);
      final loose = DevicesData.fromJson({
        'devices': [
          {
            'mac': 'aa:bb:cc:00:00:01',
            'online': true,
            'conn': 'wifi',
            'ssid': 'TestHome',
            'band': '5g',
          },
          {
            'mac': 'aa:bb:cc:00:00:02',
            'online': true,
            'conn': 'wifi',
            'ssid': 'TestHome',
            'band': '2g',
          },
          {
            'mac': 'aa:bb:cc:00:00:03',
            'online': false,
            'conn': 'wifi',
            'ssid': 'TestHome',
            'band': '5g',
          },
          {
            'mac': 'aa:bb:cc:00:00:04',
            'online': true,
            'conn': 'wired',
            'ssid': 'TestHome',
            'band': '5g',
          },
        ],
      });
      expect(stationsOf(loose, wifi, home).map((d) => d.mac), [
        'aa:bb:cc:00:00:01',
      ]);
      expect(stationsOf(null, wifi, home), isEmpty);
    });

    test('this phone is matched by IPv4, IPv6 and MAC', () {
      expect(thisPhone(devices, {'192.168.10.21'})?.mac, 'aa:bb:cc:dd:ee:01');
      expect(thisPhone(devices, {'FD00::22'})?.mac, 'aa:bb:cc:dd:ee:02');
      expect(
        thisPhone(devices, {'aa-bb-cc-dd-ee-02'})?.mac,
        'aa:bb:cc:dd:ee:02',
      );
      expect(thisPhone(devices, {'10.9.9.9'}), isNull);
      expect(thisPhone(devices, {}), isNull);
      expect(thisPhone(null, {'192.168.10.21'}), isNull);
    });

    test('phone on a network and on a radio', () {
      final phone = thisPhone(devices, {'192.168.10.21'});
      expect(phoneOn(phone, devices, wifi, wifi.networks.first), isTrue);
      expect(phoneOn(phone, devices, wifi, wifi.networks.last), isFalse);
      expect(phoneOnRadio(phone, devices, wifi, 'radio0'), isTrue);
      expect(phoneOnRadio(phone, devices, wifi, 'radio1'), isFalse);
      expect(phoneOn(null, devices, wifi, wifi.networks.first), isFalse);
    });
  });

  group('valid channels', () {
    test('per band and country', () {
      expect(validChannels(Band.g2, 'US').length, 11);
      expect(validChannels(Band.g2, 'ca').length, 11);
      expect(validChannels(Band.g2, 'DE').length, 13);
      expect(
        validChannels(Band.g5, 'US'),
        containsAll([36, 64, 100, 144, 149, 165]),
      );
      expect(validChannels(Band.g5, 'US'), isNot(contains(68)));
      expect(validChannels(Band.g6, null), containsAll([1, 5, 233]));
      expect(validChannels(Band.g6, null), isNot(contains(2)));
      expect(validChannels(Band.unknown, 'US'), {1, 6, 11});
    });
  });

  group('join rules', () {
    test('summary texts', () {
      expect(
        JoinRule.from(MacFilter.disable).summary(4),
        'Anyone with the password',
      );
      expect(
        JoinRule.from(MacFilter.unknown).summary(0),
        'Anyone with the password',
      );
      expect(
        JoinRule.from(MacFilter.allow).summary(0),
        'Nobody (the list is empty)',
      );
      expect(JoinRule.from(MacFilter.allow).summary(1), 'Only 1 device');
      expect(JoinRule.from(MacFilter.allow).summary(3), 'Only 3 devices');
      expect(
        JoinRule.from(MacFilter.deny).summary(0),
        'Anyone with the password',
      );
      expect(
        JoinRule.from(MacFilter.deny).summary(2),
        'Everyone except 2 devices',
      );
      expect(
        JoinRule.from(MacFilter.deny).summary(1),
        'Everyone except 1 device',
      );
    });
  });

  group('mac helpers', () {
    test('parseMac strips junk and normalises', () {
      expect(parseMac('aa-bb-cc-dd-ee-ff'), 'AA:BB:CC:DD:EE:FF');
      expect(parseMac(' aabb.ccdd.eeff '), 'AA:BB:CC:DD:EE:FF');
      expect(parseMac('aa:bb:cc'), isNull);
      expect(parseMac('zz:bb:cc:dd:ee:ff:00:11'), isNull);
      expect(parseMac(''), isNull);
    });

    test('readMacList takes lists and strings, drops junk and duplicates', () {
      expect(
        readMacList([
          'aa:bb:cc:dd:ee:ff',
          'AA-BB-CC-DD-EE-FF',
          'junk',
          '11:22:33:44:55:66',
        ]),
        ['AA:BB:CC:DD:EE:FF', '11:22:33:44:55:66'],
      );
      expect(readMacList('aa:bb:cc:dd:ee:ff  11:22:33:44:55:66'), [
        'AA:BB:CC:DD:EE:FF',
        '11:22:33:44:55:66',
      ]);
      expect(readMacList(null), isEmpty);
      expect(readMacList(5), isEmpty);
    });
  });

  test('htmode labels', () {
    expect(htmodeLabel('VHT80'), '80 MHz, Wi-Fi 5');
    expect(htmodeLabel('HT20'), '20 MHz, Wi-Fi 4');
    expect(htmodeLabel('HE160'), '160 MHz, Wi-Fi 6');
    expect(htmodeLabel('EHT320'), '320 MHz, Wi-Fi 7');
    expect(htmodeLabel('odd'), 'odd');
    expect(countryNames.length, 46);
  });
}
