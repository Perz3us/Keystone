// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/model/module.dart';

bool _isOn(Object? value) {
  return value is String &&
      const {'1', 'true', 'yes', 'on'}.contains(value.trim().toLowerCase());
}

int _number(Object? value) {
  return value is String ? (num.tryParse(value.trim()) ?? 0).round() : 0;
}

String _text(Object? value, String fallback) {
  return value is String && value.trim().isNotEmpty ? value.trim() : fallback;
}

class SqmQueue {
  const SqmQueue(this.name, this.options);

  static SqmQueue? fromSection(UciSection section) {
    final name = section.name;
    final options = section.options;
    final isQueue =
        section.type == 'queue' ||
        const ['interface', 'download', 'qdisc'].any(options.containsKey);
    return name == null || !isQueue ? null : SqmQueue(name, options);
  }

  final String name;
  final Map<String, Object?> options;

  bool get enabled => _isOn(options['enabled']);
  String get device => _text(options['interface'], 'wan');
  int get download => _number(options['download']);
  int get upload => _number(options['upload']);
  String get qdisc => _text(options['qdisc'], 'cake');
  String get script => _text(options['script'], 'piece_of_cake.qos');
  String get linklayer => _text(options['linklayer'], 'none');
  int get overhead => _number(options['overhead']);

  SqmQueue apply(Map<String, Object?> values) {
    return SqmQueue(name, {...options, ...values});
  }
}

class SqmPreset {
  const SqmPreset(
    this.id,
    this.qdisc,
    this.script,
    this.linklayer,
    this.overhead, {
    this.advanced = false,
  });

  static const presets = <SqmPreset>[
    SqmPreset('cake_fiber', 'cake', 'piece_of_cake.qos', 'none', 0),
    SqmPreset('vdsl_pppoe', 'cake', 'piece_of_cake.qos', 'ethernet', 44),
    SqmPreset(
      'layer_cake',
      'cake',
      'layer_cake.qos',
      'none',
      0,
      advanced: true,
    ),
    SqmPreset('docsis_cable', 'cake', 'piece_of_cake.qos', 'ethernet', 34),
    SqmPreset('low_cpu', 'fq_codel', 'simplest.qos', 'none', 0),
    SqmPreset('adsl_atm', 'cake', 'piece_of_cake.qos', 'atm', 40),
  ];

  static SqmPreset? byId(String? id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  static SqmPreset? forQueue(SqmQueue queue) {
    for (final preset in presets) {
      if (preset.qdisc == queue.qdisc &&
          preset.script == queue.script &&
          preset.linklayer == queue.linklayer &&
          preset.overhead == queue.overhead) {
        return preset;
      }
    }
    for (final preset in presets) {
      if (preset.qdisc == queue.qdisc && preset.script == queue.script) {
        return preset;
      }
    }
    return null;
  }

  final String id;
  final String qdisc;
  final String script;
  final String linklayer;
  final int overhead;
  final bool advanced;

  Map<String, Object?> get values => {
    'qdisc': qdisc,
    'script': script,
    'linklayer': linklayer,
    'overhead': '$overhead',
    'qdisc_advanced': advanced ? '1' : '0',
    if (advanced) ...{
      'squash_dscp': '1',
      'squash_ingress': '1',
      'ingress_ecn': 'ECN',
      'egress_ecn': 'NOECN',
    },
  };
}

Map<String, Object?> sqmValues({
  required bool enabled,
  required String device,
  required int download,
  required int upload,
  SqmPreset? preset,
}) {
  return {
    'enabled': enabled ? '1' : '0',
    'interface': device,
    'download': '$download',
    'upload': '$upload',
    ...?preset?.values,
  };
}

String sqmFreeName(Iterable<String> queues, Iterable<String> devices) {
  final taken = {
    for (final name in [...queues, ...devices]) name.toLowerCase(),
  };
  var n = 1;
  while (taken.contains('sqm$n')) {
    n++;
  }
  return 'sqm$n';
}

class SqmReading {
  const SqmReading(this.kind, this.waiting, this.dropped);

  static const _idle = {'none', 'noqueue', 'pfifo_fast', 'mq'};

  final String kind;
  final int waiting;
  final int dropped;

  static bool isShaping(String kind) => !_idle.contains(kind);

  bool get shaping => isShaping(kind);
}
