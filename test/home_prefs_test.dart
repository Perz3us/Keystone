// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/utils/app_update.dart';

void main() {
  test('settings survive a save and load, bad values fall back', () {
    const p = HomePrefs(
      layout: HomeLayout.topDown,
      deviceCount: 3,
      pick: HomePick.pinned,
      pinned: ['aa:bb'],
      flow: false,
      unit: SpeedUnit.mbs,
    );
    final back = HomePrefs.fromJson(p.toJson());
    expect(back.layout, HomeLayout.topDown);
    expect(back.deviceCount, 3);
    expect(back.pinned, ['aa:bb']);
    expect(back.unit, SpeedUnit.mbs);
    final bad = HomePrefs.fromJson({'layout': 'diagonal', 'deviceCount': 9});
    expect(bad.layout, HomeLayout.side);
    expect(bad.deviceCount, 4);
    expect(HomePrefs.fromJson({'deviceCount': 5}).deviceCount, 5);
  });

  test('version compare', () {
    expect(isNewerVersion('v1.0.1', '1.0.0'), isTrue);
    expect(isNewerVersion('1.0.0', '1.0.0'), isFalse);
    expect(isNewerVersion('v1.2', '1.10.0'), isFalse);
    expect(isNewerVersion('2.0.0+5', '1.9.9'), isTrue);
  });
}
