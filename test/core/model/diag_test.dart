import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/envelope.dart';
import 'package:keystone/core/model/diag.dart';

Map<String, Object?> data(String name) {
  final text = File('test/fixtures/agent/$name.json').readAsStringSync();
  final map = (jsonDecode(text) as Map).cast<String, Object?>();
  return Envelope.fromJson(map).data!;
}

void main() {
  test('good', () {
    final d = DiagResult.fromJson(data('diag'));
    expect(
      d.output,
      'Test diagnostic output line one\nTest diagnostic output line two',
    );
    expect(d.code, 0);
  });

  test('junk', () {
    final d = DiagResult.fromJson(data('diag_junk'));
    expect(d.output, '12345');
    expect(d.code, 7);
  });

  test('empty', () {
    final d = DiagResult.fromJson({});
    expect(d.output, isNull);
    expect(d.code, isNull);
  });
}
