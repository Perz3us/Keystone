import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/poll/visibility.dart';

void main() {
  testWidgets('hidden under a pushed route, visible again on pop', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [coreRouteObserver],
          home: const VisibleWhile(screen: 'home', child: Text('home')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), {'home'});

    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('other')),
    );
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), isEmpty);

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), {'home'});

    unawaited(
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (_) => const Text('dialog'),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), {'home'});
  });

  testWidgets('subscribing under a covering route is not visible', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final navigator = GlobalKey<NavigatorState>();
    final late0 = ValueNotifier<bool>(false);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [coreRouteObserver],
          home: ValueListenableBuilder<bool>(
            valueListenable: late0,
            builder: (_, on, _) => on
                ? const VisibleWhile(screen: 'home', child: Text('home'))
                : const Text('empty'),
          ),
        ),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('other')),
    );
    await tester.pumpAndSettle();
    late0.value = true;
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), isEmpty);
  });

  testWidgets('follows the active tab and clears on dispose', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Widget app(bool show) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorObservers: [coreRouteObserver],
        home: Column(
          children: [
            const VisibleWhile(screen: 'home', tab: 0, child: Text('a')),
            if (show)
              const VisibleWhile(screen: 'wifi', tab: 1, child: Text('b')),
          ],
        ),
      ),
    );
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), {'home'});

    container.read(activeTabProvider.notifier).set(1);
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), {'wifi'});

    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(container.read(visibleProvider), isEmpty);
  });

  test('same key from two widgets stays until both hide', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final visible = container.read(visibleProvider.notifier);
    visible.show('home');
    visible.show('home');
    visible.hide('home');
    expect(container.read(visibleProvider), {'home'});
    visible.hide('home');
    expect(container.read(visibleProvider), isEmpty);
  });
}
