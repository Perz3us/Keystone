// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/info.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/modules/features.dart';
import 'package:keystone/modules/noobwrt/passwall/passwall_module.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Reply<Info> _info({
  List<String> ubus = const [],
  List<String> configs = const [],
  String modem = 'none',
  Map<String, SectionError> errors = const {},
  Origin origin = Origin.rpcd,
}) => Reply(
  data: Info.fromJson({'ubus': ubus, 'configs': configs, 'modem': modem}),
  same: false,
  rev: null,
  up: null,
  errors: errors,
  origin: origin,
  at: DateTime(2026),
);

Feature _fake({Set<String> ubus = const {}, Set<String> configs = const {}}) =>
    Feature(
      'fake',
      'Fake',
      '',
      LucideIcons.puzzle,
      1,
      () => const SizedBox(),
      ubus: ubus,
      configs: configs,
    );

Set<String> _ids(Reply<Info> info) => {for (final f in featuresFor(info)) f.id};

void main() {
  test('registry hides add-on modules on plain OpenWrt', () {
    final ids = _ids(_info(ubus: ['luci', 'luci-rpc'], configs: ['dhcp']));
    for (final hidden in [
      'noobwrt_phone',
      'noobwrt_bandix',
      'noobwrt_passwall2',
      'noobwrt_modem',
      'adguard_home',
      'sqm',
    ]) {
      expect(ids, isNot(contains(hidden)), reason: hidden);
    }
    expect(ids, containsAll(['interfaces', 'noobwrt_tools']));
  });

  test('a router with none of the watched objects still hides them', () {
    final ids = _ids(_info());
    expect(ids, isNot(contains('noobwrt_phone')));
    expect(ids, isNot(contains('noobwrt_bandix')));
  });

  test('Passwall 1 shows on its own config, Passwall 2 stays hidden', () {
    final ids = _ids(_info(configs: ['passwall']));
    expect(ids, contains('noobwrt_passwall'));
    expect(ids, isNot(contains('noobwrt_passwall2')));
  });

  test('Modem shows on the 5gmodem config or a live 5G Modem stack', () {
    expect(_ids(_info(configs: ['5gmodem'])), contains('noobwrt_modem'));
    expect(_ids(_info(modem: '5gmodem')), contains('noobwrt_modem'));
    expect(_ids(_info(modem: 'qmodem')), isNot(contains('noobwrt_modem')));
  });

  test('features are listed by priority, Passwall 2 before Passwall 1', () {
    final p = [for (final f in features) f.priority];
    expect(p, [...p]..sort());
    final ids = [for (final f in features) f.id];
    expect(
      ids.indexOf('noobwrt_passwall2'),
      lessThan(ids.indexOf('noobwrt_passwall')),
    );
    expect(ids.toSet().length, ids.length);
  });

  test('only Wi-Fi settings and Network are tabs', () {
    expect(
      {
        for (final f in features)
          if (f.tab) f.id,
      },
      {'wireless_management', 'interfaces'},
    );
  });

  test('reviewer mode shows every module', () {
    final all = features.length;
    expect(_ids(_info(origin: Origin.demo)).length, all);
  });

  test('older Passwall keeps the node in tcp_node', () {
    const info = PasswallInfo(
      {'enabled': '1', 'tcp_node': 'b'},
      [
        {'.name': 'a', 'remarks': 'A'},
        {'.name': 'b', 'remarks': 'B'},
      ],
      true,
    );
    expect(info.nodeKey, 'tcp_node');
    expect(PasswallInfo.nodeName(info.currentNode!), 'B');
    expect(const PasswallInfo({'node': 'a'}, [], null).nodeKey, 'node');
  });

  group('Feature.shownOn', () {
    test('shows everything before the info reply arrives', () {
      expect(_fake(ubus: {'luci.bandix'}).shownOn(null), isTrue);
    });

    test('skips the ubus check when that section failed', () {
      final info = _info(errors: {'ubus': SectionError.denied});
      expect(_fake(ubus: {'luci.bandix'}).shownOn(info), isTrue);
    });

    test('hides module whose ubus object is missing', () {
      final info = _info(ubus: ['fxs']);
      expect(_fake(ubus: {'luci.bandix'}).shownOn(info), isFalse);
    });

    test('shows module whose ubus object is present', () {
      final info = _info(ubus: ['fxs']);
      expect(_fake(ubus: {'fxs'}).shownOn(info), isTrue);
    });

    test('hides module whose config is missing', () {
      final info = _info(configs: ['dhcp']);
      expect(_fake(configs: {'passwall2'}).shownOn(info), isFalse);
    });

    test('skips the config check when that section failed', () {
      final info = _info(errors: {'configs': SectionError.timeout});
      expect(_fake(configs: {'passwall2'}).shownOn(info), isTrue);
    });
  });
}
