import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/read.dart';

void check<T extends Enum>(
  List<T> values,
  String Function(T) wire,
  T Function(Object?) from,
) {
  for (final value in values) {
    expect(from(wire(value)), value);
  }
  final unknown = values.last;
  expect(unknown.name, 'unknown');
  expect(wire(unknown), '');
  expect(from(null), unknown);
  expect(from(3), unknown);
  expect(from('nope'), unknown);
  expect(from(''), unknown);
}

void main() {
  test('readInt', () {
    final cases = <Object?, int?>{
      5: 5,
      -3: -3,
      1.9: 1,
      -1.9: -1,
      '42': 42,
      ' 7 ': 7,
      '1.9': 1,
      '-1.9': -1,
      '': null,
      'n/a': null,
      true: null,
      false: null,
      double.nan: null,
      double.infinity: null,
      double.negativeInfinity: null,
      'NaN': null,
      'Infinity': null,
      null: null,
      <Object?>[]: null,
      <String, Object?>{}: null,
    };
    cases.forEach((input, expected) {
      expect(readInt(input), expected, reason: 'input $input');
    });
  });

  test('readDouble', () {
    final cases = <Object?, double?>{
      5: 5.0,
      -1.5: -1.5,
      '-67.5': -67.5,
      ' 2.5 ': 2.5,
      '3': 3.0,
      'n/a': null,
      '': null,
      double.nan: null,
      double.infinity: null,
      'Infinity': null,
      true: null,
      null: null,
      <Object?>[]: null,
    };
    cases.forEach((input, expected) {
      expect(readDouble(input), expected, reason: 'input $input');
    });
  });

  test('readBool', () {
    final cases = <Object?, bool?>{
      true: true,
      false: false,
      0: false,
      1: true,
      0.0: false,
      1.0: true,
      2: null,
      -1: null,
      0.5: null,
      '0': false,
      '1': true,
      'true': true,
      'false': false,
      'yes': null,
      '': null,
      'TRUE': null,
      null: null,
      <Object?>[]: null,
    };
    cases.forEach((input, expected) {
      expect(readBool(input), expected, reason: 'input $input');
    });
  });

  test('readString', () {
    final cases = <Object?, String?>{
      'abc': 'abc',
      '': '',
      12: '12',
      -4: '-4',
      1.5: '1.5',
      double.nan: null,
      double.infinity: null,
      true: null,
      null: null,
      <String, Object?>{}: null,
      <Object?>[]: null,
    };
    cases.forEach((input, expected) {
      expect(readString(input), expected, reason: 'input $input');
    });
  });

  test('readMap', () {
    expect(readMap(<String, Object?>{'a': 1}), {'a': 1});
    expect(readMap(<Object?, Object?>{1: 'x', 'b': null}), {
      '1': 'x',
      'b': null,
    });
    expect(readMap(null), isNull);
    expect(readMap('x'), isNull);
    expect(readMap(<Object?>[]), isNull);
    expect(readMap(5), isNull);
  });

  test('readList', () {
    String keyOf(Map<String, Object?> m) => m['k'] as String;
    expect(
      readList<String>([
        {'k': 'a'},
        1,
        'x',
        null,
        {'k': 'b'},
      ], keyOf),
      ['a', 'b'],
    );
    expect(readList<String>('x', keyOf), isEmpty);
    expect(readList<String>({'k': 'a'}, keyOf), isEmpty);
    expect(readList<String>(null, keyOf), isEmpty);
  });

  test('readStrings, readInts, readDoubles', () {
    expect(readStrings(['a', 1, 1.5, true, null, {}, double.nan]), [
      'a',
      '1',
      '1.5',
    ]);
    expect(readStrings('x'), isEmpty);
    expect(readStrings({'a': 'b'}), isEmpty);
    expect(readInts([1, '2', 3.9, 'n/a', true, null]), [1, 2, 3]);
    expect(readInts('x'), isEmpty);
    expect(readDoubles([1, '2.5', 'n/a', true, null, double.nan]), [1.0, 2.5]);
    expect(readDoubles({'a': 1}), isEmpty);
  });

  test('rate', () {
    expect(rate(100, 300, 10.0, 12.0), 100.0);
    expect(rate(null, 300, 10.0, 12.0), isNull);
    expect(rate(100, null, 10.0, 12.0), isNull);
    expect(rate(100, 300, null, 12.0), isNull);
    expect(rate(100, 300, 10.0, null), isNull);
    expect(rate(100, 300, 10.0, 10.0), isNull);
    expect(rate(100, 300, 10.0, 9.0), isNull);
    expect(rate(300, 100, 10.0, 12.0), isNull);
    expect(rate(300, 300, 10.0, 12.0), 0.0);
  });

  test('every enum', () {
    check(SectionError.values, (e) => e.wire, SectionError.from);
    check(AgentErrorCode.values, (e) => e.wire, AgentErrorCode.from);
    check(ModemSource.values, (e) => e.wire, ModemSource.from);
    check(PkgEngine.values, (e) => e.wire, PkgEngine.from);
    check(FirewallKind.values, (e) => e.wire, FirewallKind.from);
    check(PlanKind.values, (e) => e.wire, PlanKind.from);
    check(ConnKind.values, (e) => e.wire, ConnKind.from);
    check(Band.values, (e) => e.wire, Band.from);
    check(MacFilter.values, (e) => e.wire, MacFilter.from);
    check(ModemMode.values, (e) => e.wire, ModemMode.from);
    check(CellRole.values, (e) => e.wire, CellRole.from);
    check(Rat.values, (e) => e.wire, Rat.from);
    check(TempSource.values, (e) => e.wire, TempSource.from);
    check(IfaceKind.values, (e) => e.wire, IfaceKind.from);
    check(Duplex.values, (e) => e.wire, Duplex.from);
    check(TrafficSource.values, (e) => e.wire, TrafficSource.from);
    check(ModuleId.values, (e) => e.wire, ModuleId.from);
  });

  test('enum wire strings', () {
    expect(SectionError.badData.wire, 'bad_data');
    expect(AgentErrorCode.notFound.wire, 'not_found');
    expect(ModemSource.fiveGModem.wire, '5gmodem');
    expect(ModemSource.modemManager.wire, 'modemmanager');
    expect(PlanKind.fairUse.wire, 'fairuse');
    expect(Band.g60.wire, '60g');
    expect(ModemMode.fiveGNsa.wire, '5g_nsa');
    expect(TrafficSource.keystoneDevices.wire, 'keystone.devices');
    expect(ConnKind.from('unknown'), ConnKind.unknown);
  });
}
