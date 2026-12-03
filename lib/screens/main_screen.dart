// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/theme_prefs.dart';
import 'package:keystone/background/notifier.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/link.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reboot.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/design/breakpoints.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/l10n/app_localizations.dart';
import 'package:keystone/modules/noobwrt/addons/addons.dart';
import 'package:keystone/modules/noobwrt/alerts/alerts_screen.dart';
import 'package:keystone/modules/noobwrt/history/helper_installer.dart';
import 'package:keystone/modules/noobwrt/history/helper_sheet.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';
import 'package:keystone/screens/devices/devices_tab.dart';
import 'package:keystone/screens/home/home_tab.dart';
import 'package:keystone/screens/more/more_tab.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/screens/wifi/wifi_tab.dart';
import 'package:keystone/utils/app_update.dart';
import 'package:keystone/utils/os_platform_integration.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Curve _ease = Cubic(0.25, 1, 0.5, 1);

const List<int> _tabs = <int>[0, 2, 3, 4];

int _clean(int tab) {
  final bounded = tab.clamp(0, 4);
  return bounded == 1 ? 0 : bounded;
}

class MainScreen extends ConsumerStatefulWidget {
  const MainScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends ConsumerState<MainScreen> {
  late int _tab = _clean(widget.initialTab);
  late final List<int> _trail = <int>[_tab];
  late final PageController _pages = PageController(
    initialPage: _tabs.indexOf(_tab),
  );
  bool _leaving = false;
  String? _shownRouter;
  String? _addonsFor;
  final Set<String> _agentAsked = {};
  int _lastRetry = 0;
  StreamSubscription<bool>? _backNews;

  @override
  void initState() {
    super.initState();
    _backNews = ref
        .read(rebootProvider.notifier)
        .backOnline
        .listen(_backOnline);
    alertTaps.addListener(_alertTapped);
    WidgetsBinding.instance.addPostFrameCallback((_) => _started());
  }

  @override
  void didUpdateWidget(MainScreen old) {
    super.didUpdateWidget(old);
    if (old.initialTab == widget.initialTab) return;
    final next = _clean(widget.initialTab);
    _trail
      ..remove(next)
      ..add(next);
    _tab = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(activeTabProvider.notifier).set(next);
      _syncPage();
    });
  }

  @override
  void dispose() {
    alertTaps.removeListener(_alertTapped);
    unawaited(_backNews?.cancel());
    _pages.dispose();
    super.dispose();
  }

  void _started() {
    if (!mounted) return;
    ref.read(activeTabProvider.notifier).set(_tab);
    unawaited(AppUpdateChecker.instance.checkDaily());
    if (ref.read(reviewerProvider)) {
      final reviewer = ref.read(reviewerProvider.notifier);
      if (!reviewer.noticeShown) {
        ksSay(context, 'This is the demo. Leave it from More.');
        reviewer.noticeShown = true;
      }
    } else {
      if (alertTaps.value > 0) _alertTapped();
      _onSession(ref.read(sessionProvider).valueOrNull);
    }
  }

  Future<void> _askAgent() async {
    final id = ref.read(activeRouterIdProvider);
    if (id == null || ref.read(reviewerProvider) || !_agentAsked.add(id)) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(agentPromptOffKey) ?? false) return;
    if (!mounted) return;
    final pick = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Install ${agentText.name}?'),
        content: const Text(
          "This router doesn't have keystone-agent. With it, each screen "
          'loads in one request instead of many. Everything still works '
          'without it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop('never'),
            child: const Text("Don't ask again"),
          ),
          TextButton(
            onPressed: () => Navigator.of(c).pop(),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(c).pop('install'),
            child: const Text('Install'),
          ),
        ],
      ),
    );
    if (pick == 'never') await prefs.setBool(agentPromptOffKey, true);
    if (pick != 'install' || !mounted) return;
    await showHelperSheet(
      context,
      HelperInstaller(
        noobBus(ref),
        package: 'keystone-agent',
        write: ref.read(writeQueueProvider).run,
      ),
      text: agentText,
    );
    if (mounted) ref.invalidate(sourceProvider);
  }

  void _backOnline(bool success) {
    if (!mounted) return;
    ksSay(
      context,
      success
          ? 'The router is back. Reconnecting…'
          : "The router hasn't come back yet. Check it has power.",
    );
  }

  void _alertTapped() {
    if (alertTaps.value == 0 || !mounted) return;
    if (ref.read(reviewerProvider)) return;
    alertTaps.value = 0;
    unawaited(openAlerts(context, null));
  }

  void _onSession(SessionState? now) {
    if (ref.read(reviewerProvider) || now == null) return;
    if (now is SessionSignedIn) {
      _shownRouter = now.routerId;
      if (_addonsFor != now.routerId) {
        _addonsFor = now.routerId;
        unawaited(checkAddons(now.routerId, noobBusFrom(now.session)));
      }
      return;
    }
    if (now is SessionSigningIn) return;
    _addonsFor = null;
    final lost = now is SessionSignedOut || _needsSignIn(now);
    final elsewhere =
        _shownRouter != null &&
        now.routerId != null &&
        now.routerId != _shownRouter;
    if (!lost || elsewhere || _leaving) return;
    _leaving = true;
    final saved = ref.read(routersProvider).valueOrNull?.selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => SignInScreen(
            address: saved?.host,
            username: saved?.username,
            password: saved?.password,
          ),
        ),
        (_) => false,
      );
    });
  }

  bool _needsSignIn(SessionState state) {
    if (state is! SessionFailed) return false;
    return const {
      CoreErrorKind.wrongPassword,
      CoreErrorKind.certUntrusted,
      CoreErrorKind.certChanged,
    }.contains(state.error.kind);
  }

  void _show(int tab) {
    if (tab != _tab) setState(() => _tab = tab);
    ref.read(activeTabProvider.notifier).set(tab);
    _syncPage();
  }

  void _syncPage() {
    if (!_pages.hasClients) return;
    final target = _tabs.indexOf(_tab);
    final from = _pages.page ?? target.toDouble();
    if ((from - target).abs() < 0.01) return;
    if ((from - target).abs() > 1 || MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(target);
    } else {
      unawaited(
        _pages.animateToPage(
          target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _select(int wanted, {bool remember = true}) {
    FocusManager.instance.primaryFocus?.unfocus();
    final tab = _clean(wanted);
    if (tab == _tab) return;
    HapticFeedback.selectionClick();
    if (remember) {
      _trail
        ..remove(tab)
        ..add(tab);
    }
    _show(tab);
  }

  void _swiped(int page) => _select(_tabs[page]);

  Future<void> _back() async {
    if (_trail.length > 1) {
      _trail.removeLast();
      _select(_trail.last, remember: false);
      return;
    }
    if (_tab != 0) {
      _trail
        ..clear()
        ..add(0);
      _select(0, remember: false);
      return;
    }
    final l10n = AppLocalizations.of(context);
    final leave = await ksConfirm(
      context,
      title: l10n?.leaveTitle ?? 'Exit Keystone?',
      body: l10n?.leaveBody ?? 'Close Keystone now?',
      action: l10n?.exit ?? 'Exit',
    );
    if (leave && mounted) {
      await closeApp();
    }
  }

  void _retry() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastRetry < 1000) return;
    _lastRetry = now;
    final failed = ref.read(sessionProvider).valueOrNull is SessionFailed;
    if (failed) {
      unawaited(
        ref
            .read(sessionProvider.notifier)
            .signIn()
            .then((_) {}, onError: (Object _) {}),
      );
      return;
    }
    final id = ref.read(activeRouterIdProvider);
    unawaited(ref.read(homeProvider(id).notifier).refresh());
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<SessionState>>(
      sessionProvider,
      (_, next) => _onSession(next.valueOrNull),
    );
    ref.listen<AsyncValue<Caps>>(capsProvider, (_, next) {
      if (next.valueOrNull?.agentHint == 'missing') unawaited(_askAgent());
    });
    ref.listen<int>(activeTabProvider, (_, next) {
      if (next != _tab) _select(next);
    });
    final ks = context.ks;
    final tablet = KsBreakpoints.isTablet(context);
    final rebooting = ref.watch(rebootProvider);
    final routerId = ref.watch(activeRouterIdProvider);
    final online = ref.watch(
      homeProvider(
        routerId,
      ).select((r) => r.valueOrNull?.data?.devices?.online),
    );
    final labels = _labels(AppLocalizations.of(context));
    final content = PageView(
      controller: _pages,
      onPageChanged: _swiped,
      children: const [
        _Keep(child: HomeTab()),
        _Keep(child: DevicesTab()),
        _Keep(child: WifiTab()),
        _Keep(child: MoreTab()),
      ],
    );
    final top = MediaQuery.paddingOf(context).top + kToolbarHeight;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: ks.bg,
        body: Stack(
          children: [
            tablet
                ? _tabletBody(content, labels, online, rebooting, routerId)
                : Column(
                    children: [
                      Expanded(child: content),
                      _dock(ks, labels, online, rebooting, routerId),
                    ],
                  ),
            Positioned(
              top: top,
              left: 0,
              right: 0,
              child: _Banner(visible: !rebooting, onRetry: _retry),
            ),
          ],
        ),
      ),
    );
  }

  List<String> _labels(AppLocalizations? l10n) => <String>[
    l10n?.tabHome ?? 'Home',
    l10n?.tabDevices ?? 'Devices',
    l10n?.tabWifi ?? 'Wi-Fi',
    l10n?.tabMore ?? 'More',
  ];

  Widget _countBadge(int? online, Widget icon) => Badge(
    isLabelVisible: online != null && online > 0,
    label: Text(online != null && online > 99 ? '99+' : '$online'),
    child: icon,
  );

  Widget _updateDot(Widget icon, String? routerId) {
    final ks = context.ks;
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppUpdateChecker.instance.available,
        addonUpdates,
      ]),
      builder: (context, _) => Badge(
        smallSize: 7,
        backgroundColor: ks.ac,
        isLabelVisible:
            AppUpdateChecker.instance.available.value != null ||
            addonUpdatesFor(routerId) > 0,
        child: icon,
      ),
    );
  }

  Widget _tabletBody(
    Widget content,
    List<String> labels,
    int? online,
    bool rebooting,
    String? routerId,
  ) {
    final scheme = Theme.of(context).colorScheme;
    const icons = <(IconData, IconData)>[
      (LucideIcons.layoutDashboard, LucideIcons.layoutDashboard),
      (LucideIcons.monitorSmartphone, LucideIcons.monitorSmartphone),
      (LucideIcons.wifi, LucideIcons.wifi),
      (LucideIcons.layoutGrid, LucideIcons.layoutGrid),
    ];
    Widget icon(int i, bool selected) {
      final glyph = Icon(selected ? icons[i].$2 : icons[i].$1);
      if (i == 1) return _countBadge(online, glyph);
      if (i == 3) return _updateDot(glyph, routerId);
      return glyph;
    }

    return Row(
      children: [
        LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(
                child: NavigationRail(
                  selectedIndex: _tabs.indexOf(_tab),
                  labelType: NavigationRailLabelType.all,
                  indicatorColor: scheme.primaryContainer,
                  backgroundColor: scheme.surfaceContainer,
                  selectedLabelTextStyle: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: scheme.primary,
                  ),
                  unselectedLabelTextStyle: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                  onDestinationSelected: rebooting
                      ? null
                      : (i) => _select(_tabs[i]),
                  destinations: [
                    for (var i = 0; i < 4; i++)
                      NavigationRailDestination(
                        icon: icon(i, false),
                        selectedIcon: icon(i, true),
                        label: Text(labels[i]),
                        disabled: rebooting && i != 3,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(child: content),
      ],
    );
  }

  Widget _dock(
    KeystoneColors ks,
    List<String> labels,
    int? online,
    bool rebooting,
    String? routerId,
  ) {
    const icons = <(IconData, IconData)>[
      (LucideIcons.house, LucideIcons.house),
      (LucideIcons.monitorSmartphone, LucideIcons.monitorSmartphone),
      (LucideIcons.wifi, LucideIcons.wifi),
      (LucideIcons.layoutGrid, LucideIcons.layoutGrid),
    ];
    final still = MediaQuery.disableAnimationsOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ks.bg,
        border: Border(top: BorderSide(color: ks.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
          child: Row(
            children: [
              for (var i = 0; i < 4; i++)
                Expanded(
                  child: _DockItem(
                    label: labels[i],
                    position: i + 1,
                    selected: _tabs[i] == _tab,
                    enabled: !rebooting || i == 3,
                    still: still,
                    onTap: () => _select(_tabs[i]),
                    icon: () {
                      final glyph = Icon(
                        _tabs[i] == _tab ? icons[i].$2 : icons[i].$1,
                        size: 20,
                      );
                      if (i == 1) return _countBadge(online, glyph);
                      if (i == 3) return _updateDot(glyph, routerId);
                      return glyph;
                    }(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.label,
    required this.position,
    required this.selected,
    required this.enabled,
    required this.still,
    required this.onTap,
    required this.icon,
  });

  final String label;
  final int position;
  final bool selected;
  final bool enabled;
  final bool still;
  final VoidCallback onTap;
  final Widget icon;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final colour = selected
        ? ks.tx
        : ks.mu.withValues(alpha: enabled ? 1 : 0.5);
    return Semantics(
      label: '$label, tab $position of 4',
      selected: selected,
      button: true,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: InkResponse(
        onTap: enabled ? onTap : null,
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: still
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: _ease,
                width: 52,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? ks.acSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: IconTheme.merge(
                  data: IconThemeData(color: colour, size: 20),
                  child: icon,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KeystoneType.caption(colour).copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Keep extends StatefulWidget {
  const _Keep({required this.child});

  final Widget child;

  @override
  State<_Keep> createState() => _KeepState();
}

class _KeepState extends State<_Keep> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _Banner extends ConsumerWidget {
  const _Banner({required this.visible, required this.onRetry});

  final bool visible;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(linkProvider);
    final show = visible && link != LinkState.connected;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 250),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.4),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: show
          ? Center(
              key: ValueKey<LinkState>(link),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: _pill(context, ref, link),
              ),
            )
          : const SizedBox.shrink(key: ValueKey<String>('hidden')),
    );
  }

  Widget _pill(BuildContext context, WidgetRef ref, LinkState link) {
    final scheme = Theme.of(context).colorScheme;
    final dynamic = ref.watch(themePrefsProvider.select((t) => t.wallpaper));
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reconnecting = link == LinkState.reconnecting;
    final Color fill;
    final Color ink;
    if (reconnecting) {
      fill = dynamic ? scheme.primaryContainer : scheme.tertiaryContainer;
      ink = dynamic ? scheme.onPrimaryContainer : scheme.onTertiaryContainer;
    } else if (dynamic && dark) {
      fill = Color.alphaBlend(
        scheme.error.withValues(alpha: 0.28),
        scheme.surface,
      );
      ink = scheme.onSurface;
    } else {
      fill = scheme.errorContainer;
      ink = scheme.onErrorContainer;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: fill.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: ink.withValues(alpha: 0.18)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    reconnecting ? LucideIcons.refreshCw : LucideIcons.wifiOff,
                    size: 18,
                    color: ink,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      reconnecting
                          ? 'Reconnecting to the router…'
                          : 'Router disconnected',
                      style: TextStyle(
                        color: ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!reconnecting) ...[
                    const SizedBox(width: 8),
                    ActionChip(
                      avatar: Icon(LucideIcons.refreshCw, size: 16, color: ink),
                      label: Text(
                        'Try again',
                        style: TextStyle(
                          color: ink,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: onRetry,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
