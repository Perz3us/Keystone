import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';

final RouteObserver<PageRoute<dynamic>> coreRouteObserver =
    RouteObserver<PageRoute<dynamic>>();

const Set<AppLifecycleState> _awayStates = <AppLifecycleState>{
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
  AppLifecycleState.detached,
};

class ForegroundNotifier extends Notifier<bool> {
  @override
  bool build() {
    final watcher = AppLifecycleListener(
      onStateChange: (phase) {
        if (phase == AppLifecycleState.resumed) set(true);
        if (_awayStates.contains(phase)) set(false);
      },
    );
    ref.onDispose(watcher.dispose);
    final phase = WidgetsBinding.instance.lifecycleState;
    return phase == null || !_awayStates.contains(phase);
  }

  void set(bool foreground) {
    if (state == foreground) return;
    state = foreground;
    if (!foreground) unawaited(ref.read(replyCacheProvider).flush());
  }
}

final foregroundProvider = NotifierProvider<ForegroundNotifier, bool>(
  ForegroundNotifier.new,
);

class VisibleNotifier extends Notifier<Set<String>> {
  final Map<String, int> _holders = <String, int>{};

  @override
  Set<String> build() => const <String>{};

  void show(String screen) {
    _holders.update(screen, (n) => n + 1, ifAbsent: () => 1);
    if (!state.contains(screen)) state = {...state, screen};
  }

  void hide(String screen) {
    final left = (_holders[screen] ?? 0) - 1;
    if (left > 0) {
      _holders[screen] = left;
      return;
    }
    if (_holders.remove(screen) == null) return;
    state = state.where((key) => key != screen).toSet();
  }
}

final visibleProvider = NotifierProvider<VisibleNotifier, Set<String>>(
  VisibleNotifier.new,
);

class ActiveTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void set(int tab) => state = tab;
}

final activeTabProvider = NotifierProvider<ActiveTabNotifier, int>(
  ActiveTabNotifier.new,
);

class VisibleWhile extends ConsumerStatefulWidget {
  const VisibleWhile({
    super.key,
    required this.screen,
    this.tab,
    required this.child,
  });

  final String screen;
  final int? tab;
  final Widget child;

  @override
  ConsumerState<VisibleWhile> createState() => _Tracker();
}

class _Tracker extends ConsumerState<VisibleWhile> with RouteAware {
  late final VisibleNotifier _registry = ref.read(visibleProvider.notifier);
  PageRoute<dynamic>? _page;
  bool _topmost = true;
  String? _held;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.of(context);
    final page = current is PageRoute<dynamic> ? current : null;
    if (identical(page, _page)) return;
    if (_page != null) coreRouteObserver.unsubscribe(this);
    _page = page;
    _topmost = page == null || page.isCurrent;
    if (page != null) coreRouteObserver.subscribe(this, page);
  }

  @override
  void didPush() => _onTop(_page?.isCurrent ?? true);

  @override
  void didPopNext() => _onTop(true);

  @override
  void didPushNext() => _onTop(false);

  @override
  void didPop() => _onTop(false);

  void _onTop(bool value) {
    _topmost = value;
    scheduleMicrotask(_reconcile);
  }

  void _reconcile() {
    if (!mounted) return;
    final tab = widget.tab;
    final onTab = tab == null || ref.read(activeTabProvider) == tab;
    final wanted = _topmost && onTab ? widget.screen : null;
    if (wanted == _held) return;
    final dropped = _held;
    _held = wanted;
    if (dropped != null) _registry.hide(dropped);
    if (wanted != null) _registry.show(wanted);
  }

  @override
  void dispose() {
    if (_page != null) coreRouteObserver.unsubscribe(this);
    final dropped = _held;
    _held = null;
    if (dropped != null) scheduleMicrotask(() => _registry.hide(dropped));
    super.dispose();
  }

  @override
  Widget build(BuildContext ctx) {
    ref.listen<int>(activeTabProvider, (_, _) => _onTop(_topmost));
    scheduleMicrotask(_reconcile);
    return widget.child;
  }
}
