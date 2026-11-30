// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/modules/sqm/sqm_models.dart';

SqmQueue? parse(Map<String, Object?> raw) =>
    SqmQueue.fromSection(UciSection.fromJson(raw));

SqmQueue queueOf({
  String qdisc = 'cake',
  String script = 'piece_of_cake.qos',
  String linklayer = 'none',
  int overhead = 0,
}) => SqmQueue('a', {
  'qdisc': qdisc,
  'script': script,
  'linklayer': linklayer,
  'overhead': '$overhead',
});

void main() {
  test('every default applies to a bare queue section', () {
    final q = parse({'.type': 'queue', '.name': 'q'})!;
    expect(q.enabled, isFalse);
    expect(q.device, 'wan');
    expect(q.download, 0);
    expect(q.upload, 0);
    expect(q.qdisc, 'cake');
    expect(q.script, 'piece_of_cake.qos');
    expect(q.linklayer, 'none');
    expect(q.overhead, 0);
  });

  test('booleans accept every spelling', () {
    for (final on in ['1', 'true', 'yes', 'on', ' ON ']) {
      final q = parse({'.type': 'queue', '.name': 'q', 'enabled': on})!;
      expect(q.enabled, isTrue);
    }
    for (final off in ['0', 'false', 'no', 'off', '', 'x']) {
      final q = parse({'.type': 'queue', '.name': 'q', 'enabled': off})!;
      expect(q.enabled, isFalse);
    }
  });

  test('the AW1000 queue reads as one off queue on the modem', () {
    final file = File('test/fixtures/router/aw1000/uci__get__sqm.json');
    final values =
        (jsonDecode(file.readAsStringSync()) as Map)['values'] as Map;
    final q = parse((values['eth1'] as Map).cast<String, Object?>())!;
    expect(q.name, 'eth1');
    expect(q.device, 'wwan0');
    expect(q.enabled, isFalse);
    expect(q.download, 85000);
    expect(q.upload, 10000);
    expect(q.qdisc, 'cake');
  });

  test('sections that are not queues are ignored', () {
    expect(parse({'.type': 'other', '.name': 'x', 'foo': '1'}), isNull);
    expect(parse({'.type': 'other', '.name': 'x', 'download': '5'}), isNotNull);
    expect(parse({'.type': 'queue'}), isNull);
  });

  test('a plain preset writes its fields and the advanced flag off', () {
    final values = sqmValues(
      enabled: true,
      device: 'wan',
      download: 85000,
      upload: 10000,
      preset: SqmPreset.byId('vdsl_pppoe'),
    );
    expect(values, {
      'enabled': '1',
      'interface': 'wan',
      'download': '85000',
      'upload': '10000',
      'qdisc': 'cake',
      'script': 'piece_of_cake.qos',
      'linklayer': 'ethernet',
      'overhead': '44',
      'qdisc_advanced': '0',
    });
  });

  test('an advanced preset also writes the four advanced options', () {
    final values = SqmPreset.byId('layer_cake')!.values;
    expect(values['qdisc_advanced'], '1');
    expect(values['squash_dscp'], '1');
    expect(values['squash_ingress'], '1');
    expect(values['ingress_ecn'], 'ECN');
    expect(values['egress_ecn'], 'NOECN');
  });

  test('without a preset only speeds, device and switch are written', () {
    expect(
      sqmValues(enabled: false, device: 'eth1', download: 1, upload: 2).keys,
      ['enabled', 'interface', 'download', 'upload'],
    );
  });

  test('a queue matches the exact preset first', () {
    expect(
      SqmPreset.forQueue(queueOf(linklayer: 'atm', overhead: 40))!.id,
      'adsl_atm',
    );
    expect(SqmPreset.forQueue(queueOf())!.id, 'cake_fiber');
    expect(
      SqmPreset.forQueue(
        queueOf(qdisc: 'fq_codel', script: 'simplest.qos'),
      )!.id,
      'low_cpu',
    );
  });

  test('a hand tuned queue falls back to qdisc and script', () {
    expect(
      SqmPreset.forQueue(queueOf(linklayer: 'ethernet', overhead: 18))!.id,
      'cake_fiber',
    );
  });

  test('an unknown script matches nothing', () {
    expect(SqmPreset.forQueue(queueOf(script: 'custom.qos')), isNull);
  });

  test('the free name skips queue names and device names', () {
    expect(sqmFreeName(['sqm1', 'SQM2'], ['eth0']), 'sqm3');
    expect(sqmFreeName(['a'], ['Sqm1', 'wan']), 'sqm2');
    expect(sqmFreeName([], []), 'sqm1');
  });

  test('apply changes only the keys given', () {
    final next = queueOf().apply({'download': '5000', 'enabled': '1'});
    expect(next.download, 5000);
    expect(next.enabled, isTrue);
    expect(next.qdisc, 'cake');
  });

  test('idle qdiscs are not shaping', () {
    for (final kind in ['none', 'noqueue', 'pfifo_fast', 'mq']) {
      expect(SqmReading(kind, 0, 0).shaping, isFalse);
    }
    expect(const SqmReading('fq_codel', 0, 0).shaping, isTrue);
  });
}
