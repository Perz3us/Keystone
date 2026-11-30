import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/envelope.dart';

Map<String, Object?> load(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  return (jsonDecode(text) as Map).cast<String, Object?>();
}

void main() {
  test('success', () {
    final e = Envelope.fromJson(load('info'));
    expect(e.v, 1);
    expect(e.agent, '1.0.0');
    expect(e.up, 12.34);
    expect(e.rev, 'a1b2c3d4');
    expect(e.same, false);
    expect(e.data, isNotNull);
    expect(e.errors, isEmpty);
    expect(e.error, isNull);
    expect(e.failed, false);
  });

  test('same', () {
    final e = Envelope.fromJson(load('same'));
    expect(e.same, true);
    expect(e.data, isNull);
    expect(e.failed, false);
    expect(e.rev, 'a1b2c3d4');
  });

  test('failure', () {
    final e = Envelope.fromJson(load('failure'));
    expect(e.failed, true);
    expect(e.data, isNull);
    expect(e.error!.code, AgentErrorCode.notFound);
    expect(e.error!.message, 'No such device');
    expect(e.error!.raw['code'], 'not_found');
  });

  test('section errors', () {
    final e = Envelope.fromJson(load('success_errors'));
    expect(e.errors.length, 2);
    expect(e.errors['modem'], SectionError.timeout);
    expect(e.errors['plan'], SectionError.badData);
    expect(e.failed, false);
  });

  test('tolerant', () {
    expect(
      Envelope.fromJson({
        'errors': {'x': 'weird', 'y': 5},
      }).errors,
      {'x': SectionError.unknown, 'y': SectionError.unknown},
    );
    expect(Envelope.fromJson({'errors': []}).errors, isEmpty);
    expect(Envelope.fromJson({'v': '1'}).v, 1);
    expect(Envelope.fromJson({'error': 'boom'}).error, isNull);
    expect(Envelope.fromJson({'error': 'boom'}).failed, false);
    expect(Envelope.fromJson({'data': 'x'}).data, isNull);
    expect(Envelope.fromJson({'same': 1}).same, true);
    expect(Envelope.fromJson({'same': 'x'}).same, false);
    final empty = Envelope.fromJson({});
    expect(empty.v, isNull);
    expect(empty.agent, isNull);
    expect(empty.up, isNull);
    expect(empty.rev, isNull);
    expect(empty.same, false);
    expect(empty.data, isNull);
    expect(empty.errors, isEmpty);
    expect(empty.error, isNull);
    final bad = Envelope.fromJson({
      'error': {'code': 'weird', 'message': 5},
    });
    expect(bad.error!.code, AgentErrorCode.unknown);
    expect(bad.error!.message, '5');
  });
}
