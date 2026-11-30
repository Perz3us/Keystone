// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/modules/advanced_reboot/boot_facts.dart';

enum Mechanism { bootPartReady, bootPart, dualImageFlag, ubi }

class Profile {
  const Profile(
    this.id,
    this.boards,
    this.models, {
    this.mechanism,
    this.powerOff = false,
  });

  final String id;
  final List<String> boards;
  final List<String> models;
  final Mechanism? mechanism;
  final bool powerOff;
}

const profiles = <Profile>[
  Profile(
    'linksys_ea8300',
    ['linksys,ea8300', 'linksys_ea8300', 'ea8300'],
    ['Linksys EA8300', 'EA8300'],
    mechanism: Mechanism.bootPartReady,
  ),
  Profile(
    'linksys_wrt3200acm',
    ['linksys,wrt3200acm', 'linksys_wrt3200acm', 'wrt3200acm'],
    ['Linksys WRT3200ACM', 'WRT3200ACM'],
    mechanism: Mechanism.bootPart,
  ),
  Profile(
    'linksys_wrt1900acs',
    ['linksys,wrt1900acs', 'linksys_wrt1900acs', 'linksys,wrt1900ac-v2'],
    ['Linksys WRT1900ACS'],
    mechanism: Mechanism.bootPart,
  ),
  Profile(
    'generic_x86_64',
    ['x86/64', 'x86_64', 'generic,x86-64'],
    ['x86/64', 'PC Engines', 'QEMU', 'Generic x86/64'],
    powerOff: true,
  ),
];

List<Profile> matchProfiles(String board, String model) {
  final b = board.toLowerCase();
  final m = model.toLowerCase();
  return <Profile>[
    for (final p in profiles)
      if (p.boards.any((id) => id.toLowerCase() == b) &&
          (p.models.isEmpty ||
              m.isEmpty ||
              p.models.any((x) => m.contains(x.toLowerCase()))))
        p,
  ];
}

const _dualPairs = <(String, String)>[
  ('kernel', 'alt_kernel'),
  ('kernel1', 'kernel2'),
  ('kernel', 'kernel2'),
  ('kernel_0', 'kernel_1'),
  ('pri_kernel', 'alt_kernel'),
  ('rootfs', 'alt_rootfs'),
  ('rootfs1', 'rootfs2'),
  ('rootfs', 'rootfs2'),
  ('rootfs_0', 'rootfs_1'),
  ('pri_rootfs', 'alt_rootfs'),
  ('image0', 'image1'),
  ('firmware', 'firmware2'),
  ('firmware1', 'firmware2'),
  ('linux', 'linux2'),
];

bool dualLayout(Iterable<String> names) {
  final set = names.map((n) => n.toLowerCase()).toSet();
  return _dualPairs.any((p) => set.contains(p.$1) && set.contains(p.$2));
}

bool ubiLayout(Iterable<String> names) {
  final lower = names.map((n) => n.toLowerCase()).toList();
  if (lower.any((n) => n.contains('ubi'))) return true;
  return lower.any((n) => n.contains('rootfs_0') || n.contains('kernel_0')) &&
      lower.any((n) => n.contains('rootfs_1') || n.contains('kernel_1'));
}

String? _flip(String? value, String a, String b) =>
    value == a ? b : (value == b ? a : null);

class BootOptions {
  const BootOptions({
    this.mechanism,
    this.target,
    this.commands = const <List<String>>[],
    this.undo = const <List<String>>[],
    this.setenv,
    this.powerOff = false,
    this.why = 'Switching firmware is not supported on this router',
  });

  factory BootOptions.decide(BootFacts facts) {
    if (facts.failed) {
      return const BootOptions(why: "Couldn't read the router's boot setup");
    }
    final matches = matchProfiles(facts.board, facts.model);
    final profile = matches.length == 1 ? matches.first : null;
    final powerOff =
        profile?.powerOff ??
        [
          facts.target,
          facts.board,
          facts.model,
        ].any((t) => t.toLowerCase().contains('x86'));
    BootOptions none(String why) => BootOptions(powerOff: powerOff, why: why);

    if (matches.length > 1) return none('More than one device profile matches');
    if (profile != null && profile.mechanism == null) {
      return none('This device does not switch firmware');
    }
    final names = facts.parts.map((p) => p.name);
    if (!dualLayout(names)) return none('No second firmware partition found');
    if (!facts.printenv || facts.setenv == null) {
      return none('Bootloader tools are missing');
    }
    final env = facts.env;
    for (final mechanism in Mechanism.values) {
      if (profile != null && profile.mechanism != mechanism) continue;
      final commands = _commands(mechanism, env, names);
      if (commands == null) continue;
      return BootOptions(
        mechanism: mechanism,
        target: commands.first[1],
        commands: commands,
        undo: [
          for (final c in commands) [c[0], env[c[0]]!],
        ],
        setenv: facts.setenv,
        powerOff: powerOff,
        why: '',
      );
    }
    return none('No known boot switch on this router');
  }

  final Mechanism? mechanism;
  final String? target;
  final List<List<String>> commands;
  final List<List<String>> undo;
  final String? setenv;
  final bool powerOff;
  final String why;

  bool get canSwitch => mechanism != null;

  static List<List<String>>? _commands(
    Mechanism mechanism,
    Map<String, String> env,
    Iterable<String> names,
  ) {
    switch (mechanism) {
      case Mechanism.bootPartReady:
        final t = _flip(env['boot_part'], '1', '2');
        final ready = env['boot_part_ready'];
        if (t == null || ready == null) return null;
        return [
          ['boot_part', t],
          ['boot_part_ready', ready == '3' ? '3' : t],
        ];
      case Mechanism.bootPart:
        final t = _flip(env['boot_part'], '1', '2');
        if (t == null) return null;
        return [
          ['boot_part', t],
        ];
      case Mechanism.dualImageFlag:
        final t = _flip(env['DualImageFlag'], '0', '1');
        if (t == null) return null;
        return [
          ['DualImageFlag', t],
        ];
      case Mechanism.ubi:
        if (!ubiLayout(names) && !dualLayout(names)) return null;
        final key = env.containsKey('active') ? 'active' : 'boot_bank';
        final t = _flip(env[key], '0', '1');
        if (t == null) return null;
        return [
          [key, t],
        ];
    }
  }
}
