import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/theme_prefs.dart';
import 'package:keystone/modules/noobwrt/alerts/alerts_screen.dart';
import 'package:keystone/screens/network/network_screen.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/modules/features.dart';
import 'package:keystone/modules/noobwrt/addons/addons.dart';
import 'package:keystone/modules/noobwrt/addons/addons_screen.dart';
import 'package:keystone/screens/routers/routers_sheet.dart';
import 'package:keystone/screens/more/about_screen.dart';
import 'package:keystone/screens/more/appearance_view.dart';
import 'package:keystone/screens/more/customise_home_screen.dart';
import 'package:keystone/utils/app_update.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/screens/more/more_state.dart';
import 'package:keystone/screens/more/more_view.dart';
import 'package:keystone/modules/noobwrt/modem/signal_overview.dart';
import 'package:keystone/screens/home/home_signal.dart';
import 'package:keystone/screens/router/router_screen.dart';
import 'package:keystone/screens/sign_in/sign_in_help_screen.dart';
import 'package:keystone/screens/sign_in/sign_in_screen.dart';
import 'package:keystone/screens/speed/speed_screen.dart';
import 'package:keystone/screens/splash_screen.dart';
import 'package:keystone/widgets/change_router_password_dialog.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _groups = ['Internet', 'Privacy & blocking', 'Speed & usage'];

const _groupOf = {
  'noobwrt_cellular': 'Internet',
  'noobwrt_modem': 'Internet',
  'noobwrt_phone': 'Internet',
  'interfaces': 'Internet',
  'vpn_connectivity': 'Internet',
  'adguard_home': 'Privacy & blocking',
  'noobwrt_passwall2': 'Privacy & blocking',
  'noobwrt_passwall': 'Privacy & blocking',
  'parental_controls': 'Privacy & blocking',
  'firewall_security': 'Privacy & blocking',
  'sqm': 'Speed & usage',
  'noobwrt_bandix': 'Speed & usage',
  'diagnostics': 'Speed & usage',
};

class MoreTab extends ConsumerWidget {
  const MoreTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ValueListenableBuilder<AppUpdate?>(
        valueListenable: AppUpdateChecker.instance.available,
        builder: (context, update, _) => ValueListenableBuilder(
          valueListenable: addonUpdates,
          builder: (context, _, _) => ValueListenableBuilder(
            valueListenable: homeSignal,
            builder: (context, signal, _) =>
                _build(context, ref, update, signal),
          ),
        ),
      );

  Widget _build(
    BuildContext context,
    WidgetRef ref,
    AppUpdate? update,
    SignalOverview? signal,
  ) {
    final modules = [
      for (final f in featuresFor(ref.watch(capsProvider).valueOrNull?.info))
        if (!f.tab) f,
    ];
    void open(Widget Function(BuildContext) b) =>
        Navigator.of(context).push(MaterialPageRoute(builder: b));
    final bars = signal?.bars;
    final live = ref.watch(reviewerProvider)
        ? const <String, String>{}
        : ref
                  .watch(
                    moreStateProvider(
                      [for (final m in modules) m.id].join(','),
                    ),
                  )
                  .valueOrNull ??
              const <String, String>{};
    MoreItem module(Feature f) => MoreItem(
      f.icon,
      f.name,
      f.description,
      () => open((_) => f.screen()),
      value: live[f.id],
      trailing: f.id == 'noobwrt_cellular' && bars != null
          ? SignalBars(bars, color: context.ks.tx2)
          : null,
    );
    final addons = addonUpdatesFor(ref.watch(activeRouterIdProvider));
    final shown = ref.watch(shownRouterProvider);
    final name = targetDisplayName(shown);
    final reviewer = ref.watch(reviewerProvider);
    final canChangePassword =
        ref.watch(accessProvider).valueOrNull?.canSetPassword ?? false;

    Future<void> signOut() async {
      final ks = context.ks;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: ks.sheet,
          title: Text(
            reviewer ? 'Leave the demo?' : 'Sign out?',
            style: KeystoneType.sheetTitle(ks.tx),
          ),
          content: Text(
            reviewer
                ? 'The demo data goes away and you sign in to a real router.'
                : 'Keystone forgets this session. The router keeps running.',
            style: KeystoneType.body(ks.tx2),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(
                reviewer ? 'Leave' : 'Sign out',
                style: TextStyle(color: ks.bad),
              ),
            ),
          ],
        ),
      );
      if (ok != true) return;
      if (reviewer) {
        await ref.read(reviewerProvider.notifier).set(false);
        final routers = await ref.read(routersProvider.future);
        if (!context.mounted) return;
        await Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
          MaterialPageRoute<void>(builder: (_) => savedSignIn(routers)),
          (_) => false,
        );
        return;
      } else {
        await ref.read(sessionProvider.notifier).signOut();
        await ref.read(routerStoreProvider).pins.clearAll();
      }
      if (context.mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).pushNamedAndRemoveUntil('/login', (_) => false);
      }
    }

    return MoreView(
      signOutLabel: reviewer ? 'Leave the demo' : 'Sign out',
      onSignOut: signOut,
      routerName: name,
      onRouterMenu: () => showRoutersSheet(context),
      sections: [
        for (final g in _groups)
          (
            g,
            [
              for (final m in modules)
                if (_groupOf[m.id] == g) module(m),
            ],
          ),
        (
          'Router',
          [
            for (final m in modules)
              if (_groupOf[m.id] == null) module(m),
            MoreItem(
              LucideIcons.router,
              'Your router',
              'Lights, health, storage, logs, restart',
              () => open((_) => const RouterScreen()),
            ),
            if (!reviewer)
              MoreItem(
                LucideIcons.bell,
                'Alerts',
                'Outages, new devices, data and signal',
                () => openAlerts(context, null),
              ),
            MoreItem(
              LucideIcons.gauge,
              'Speed test',
              'Test your internet from the router',
              () => open((_) => const SpeedScreen()),
            ),
            if (canChangePassword)
              MoreItem(
                LucideIcons.lock,
                'Router password',
                'The one you use to sign in',
                () => ChangeRouterPasswordDialog.show(context),
              ),
            MoreItem(
              LucideIcons.waypoints,
              'Network',
              'Internet and home network connections',
              () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const NetworkScreen())),
            ),
          ],
        ),
        (
          'Keystone',
          [
            MoreItem(
              LucideIcons.arrowLeftRight,
              'Routers',
              'Switch, add or edit routers',
              () => showRoutersSheet(context),
            ),
            MoreItem(
              LucideIcons.palette,
              'Customise',
              'Theme, font and Home',
              () => open((_) => const CustomiseScreen()),
            ),
            MoreItem(
              LucideIcons.puzzle,
              'Add-ons',
              addonsLine(addons),
              () => open((_) => const AddonsScreen()),
              highlight: addons > 0,
              value: addons > 0 ? addonsLine(addons) : null,
            ),
            MoreItem(
              LucideIcons.circleHelp,
              'Help',
              'Common fixes and what everything means',
              () => open(
                (_) => SignInHelpScreen(
                  routerLabel: name == 'Your router' ? 'router' : name,
                  address: shown?.host ?? '192.168.1.1',
                ),
              ),
            ),
            MoreItem(
              LucideIcons.info,
              'About and licences',
              'Version, credits, GPL-3.0',
              () => open((_) => const AboutScreen()),
            ),
            MoreItem(
              LucideIcons.download,
              'Check for updates',
              update == null
                  ? 'Looks for a newer Keystone on GitHub'
                  : 'Keystone ${update.version} is out',
              () => checkForUpdate(context),
              highlight: update != null,
              value: update == null ? null : '${update.version} is out',
            ),
          ],
        ),
      ],
    );
  }
}

class CustomiseScreen extends StatelessWidget {
  const CustomiseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    return KsPage(
      title: 'Customise',
      back: 'More',
      children: [
        KsRow(
          leading: const Icon(LucideIcons.contrast),
          title: 'Appearance',
          subtitle: 'Theme and font',
          onTap: () => open(const AppearanceScreen()),
        ),
        KsRow(
          leading: const Icon(LucideIcons.house),
          title: 'Home',
          subtitle: 'Layout, devices shown and sections',
          onTap: () => open(const CustomiseHomeScreen()),
        ),
      ],
    );
  }
}

class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ks = context.ks;
    final mode = ref.watch(themePrefsProvider.select((t) => t.mode));
    return Scaffold(
      backgroundColor: ks.bg,
      appBar: AppBar(
        backgroundColor: ks.bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: ks.tx,
        titleSpacing: 0,
        title: Text('Customise', style: KeystoneType.body(ks.mu)),
      ),
      body: AppearanceView(
        themeMode: mode,
        onTheme: ref.read(themePrefsProvider.notifier).setMode,
      ),
    );
  }
}

Future<void> checkForUpdate(BuildContext context) async {
  ksSay(context, 'Checking for updates…');
  AppUpdate? u;
  try {
    u = await AppUpdateChecker.instance.check();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ksSay(context, "Couldn't reach GitHub. Check this phone's internet.");
    }
    return;
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  if (u == null) {
    ksSay(context, 'You have the latest Keystone.');
    return;
  }
  final update = u;
  final apk = canSelfUpdate
      ? pickApk(update.apks, await deviceAbis().catchError((_) => <String>[]))
      : null;
  if (!context.mounted) return;
  final get = await ksConfirm(
    context,
    title: 'Keystone ${update.version} is out',
    body: [
      if (update.notes case final n? when n.isNotEmpty)
        n.length > 400 ? '${n.substring(0, 400)}…' : n,
      apk != null
          ? 'Keystone downloads it and Android asks you to install it. '
                'Your routers and settings stay.'
          : 'Download the APK from the release page and install it over this '
                'one. Your routers and settings stay.',
    ].join('\n\n'),
    action: apk != null ? 'Download and install' : 'Open the release',
  );
  if (!get || !context.mounted) return;
  if (apk == null || !await _downloadAndInstall(context, apk)) {
    await launchUrlString(update.url, mode: LaunchMode.externalApplication);
  }
}

Future<bool> _downloadAndInstall(BuildContext context, UpdateApk apk) async {
  final progress = ValueNotifier<double>(0);
  var cancelled = false;
  final ks = context.ks;
  final nav = Navigator.of(context);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        backgroundColor: ks.sheet,
        title: Text('Downloading', style: KeystoneType.sheetTitle(ks.tx)),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, p, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: p > 0 ? p : null),
              const SizedBox(height: 12),
              Text(
                '${(p * apk.size / 1048576).toStringAsFixed(1)} of '
                '${(apk.size / 1048576).toStringAsFixed(1)} MB',
                style: KeystoneType.body(ks.tx2),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              Navigator.pop(c);
            },
            child: Text('Cancel', style: KeystoneType.body(ks.tx)),
          ),
        ],
      ),
    ),
  );
  try {
    final file = await downloadApk(
      apk,
      (p) => progress.value = p,
      () => cancelled,
    );
    if (cancelled || file == null) return true;
    nav.pop();
    await installApk(file, apk.sha256);
    return true;
  } catch (e) {
    if (!cancelled) nav.pop();
    if (context.mounted) {
      ksSay(
        context,
        e is PlatformException && e.code == 'BAD_HASH'
            ? 'The download was damaged. Opening the release page instead.'
            : "Couldn't download the update. Opening the release page instead.",
      );
    }
    return false;
  } finally {
    progress.dispose();
  }
}
