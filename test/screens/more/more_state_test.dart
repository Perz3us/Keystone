import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/screens/more/more_state.dart';

void main() {
  test('proxy state names the node when on', () {
    expect(proxyState([]), isNull);
    expect(
      proxyState([
        {'.type': 'global', 'enabled': '0', 'node': 'a'},
      ]),
      'Off',
    );
    expect(
      proxyState([
        {'.type': 'global', 'enabled': '1', 'node': 'a'},
        {'.type': 'nodes', '.name': 'a', 'remarks': 'HK-01'},
      ]),
      'On · HK-01',
    );
    expect(
      proxyState([
        {'.type': 'global', 'enabled': '1', 'node': 'x'},
      ]),
      'On',
    );
  });

  test('smooth connection is on when any queue is', () {
    expect(sqmState([]), isNull);
    expect(
      sqmState([
        {'.type': 'queue', 'enabled': '0'},
      ]),
      'Off',
    );
    expect(
      sqmState([
        {'.type': 'queue', 'enabled': '0'},
        {'.type': 'queue', 'enabled': '1'},
      ]),
      'On',
    );
  });
}
