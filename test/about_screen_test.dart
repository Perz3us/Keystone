import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/screens/more/about_screen.dart';

void main() {
  testWidgets('About shows our notice and links, no old credits', (t) async {
    await t.pumpWidget(
      MaterialApp(theme: keystoneDark(), home: const AboutScreen()),
    );
    await t.pump();
    expect(find.textContaining('© 2026 Perz3us'), findsOneWidget);
    expect(find.textContaining('cogwheel0'), findsNothing);
    expect(find.textContaining('luci-mobile'), findsNothing);
    expect(find.text('Original project'), findsNothing);
    expect(find.text('Sponsor Keystone'), findsOneWidget);
    expect(find.text('Licences'), findsOneWidget);
    expect(find.text('Perz3us on GitHub'), findsOneWidget);
  });
}
