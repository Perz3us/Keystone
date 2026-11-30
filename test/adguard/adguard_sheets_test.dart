// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/agh_providers.dart';
import 'package:keystone/modules/adguard_home/data/agh_api.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';
import 'package:keystone/modules/adguard_home/data/router_side.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_pause_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/adguard_top_lists_bottom_sheet.dart';
import 'package:keystone/modules/adguard_home/widgets/configure_router_dns_dialog.dart';
import 'package:keystone/modules/adguard_home/widgets/revert_router_dns_dialog.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import 'adguard_screen_test.dart';

Widget launcher(Future<Object?> Function(BuildContext) show) => Consumer(
  builder: (context, ref, _) {
    ref.watch(aghActionsProvider('r1'));
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => show(context),
          child: const Text('open'),
        ),
      ),
    );
  },
);

Future<void> openLauncher(
  WidgetTester t,
  Rig rig,
  Future<Object?> Function(BuildContext) show,
) async {
  await openRig(t, rig, home: launcher(show));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

Future<void> enter(WidgetTester t, String field, String text) =>
    t.enterText(key(field), text);

Future<void> tapKey(WidgetTester t, String name) async {
  await t.ensureVisible(key(name));
  await t.tap(key(name));
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pause sheet', () {
    testWidgets('the presets return their length', (t) async {
      for (final (name, length) in [
        ('agh_pause_15m_option', const Duration(minutes: 15)),
        ('agh_pause_30m_option', const Duration(minutes: 30)),
        ('agh_pause_1h_option', const Duration(hours: 1)),
        ('agh_pause_24h_option', const Duration(hours: 24)),
        ('agh_pause_off_option', Duration.zero),
      ]) {
        Duration? picked;
        await openLauncher(t, Rig(), (c) async {
          picked = await AdGuardPauseDialog.show(c);
          return picked;
        });
        expect(find.text('Pause ad blocking'), findsOneWidget);
        await t.tap(key(name));
        await t.pumpAndSettle();
        expect(picked, length, reason: name);
      }
    });

    testWidgets('the options read as the screen says', (t) async {
      await openLauncher(t, Rig(), AdGuardPauseDialog.show);
      for (final label in [
        '15 minutes',
        '30 minutes',
        '1 hour',
        'A day',
        'Until…',
        'Until I turn it back on',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('Until… returns the gap to the picked moment', (t) async {
      Duration? picked;
      await openLauncher(t, Rig(), (c) async {
        picked = await AdGuardPauseDialog.show(c);
        return picked;
      });
      await t.tap(key('agh_pause_custom_option'));
      await t.pumpAndSettle();
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(picked, isNotNull);
      expect(picked!.inMinutes, inInclusiveRange(58, 60));
    });

    testWidgets('a moment that is not later than now stays on the sheet', (
      t,
    ) async {
      final now = DateTime.now();
      Duration? picked;
      await openLauncher(t, Rig(), (c) async {
        picked = await AdGuardPauseDialog.show(c);
        return picked;
      });
      await t.tap(key('agh_pause_custom_option'));
      await t.pumpAndSettle();
      await t.tap(find.text('${now.day}').last);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Switch to text input mode'));
      await t.pumpAndSettle();
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), '12');
      await t.enterText(fields.at(1), '00');
      await t.tap(find.text('AM'));
      await t.pumpAndSettle();
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(find.text('Pick a time later than now.'), findsOneWidget);
      expect(find.text('Pause ad blocking'), findsOneWidget);
      expect(picked, isNull);
    });
  });

  group('credentials sheet', () {
    Future<Rig> open(WidgetTester t) async {
      final rig = Rig();
      rig.local.statusError = AghError.auth();
      rig.local.accepts = const AghCreds('me', 'pw');
      await openRig(t, rig);
      await t.tap(find.text('Sign in'));
      await t.pumpAndSettle();
      return rig;
    }

    testWidgets('texts and the empty name error', (t) async {
      await open(t);
      expect(find.text('Sign in to AdGuard Home'), findsOneWidget);
      expect(
        find.text(
          "The name and password you set in AdGuard Home, not the router's.",
        ),
        findsOneWidget,
      );
      await t.tap(key('agh_credentials_submit_button'));
      await t.pumpAndSettle();
      expect(find.text('Enter the name.'), findsOneWidget);
    });

    testWidgets('the password can be shown and hidden', (t) async {
      await open(t);
      expect(find.byTooltip('Show password'), findsOneWidget);
      await t.tap(find.byTooltip('Show password'));
      await t.pump();
      expect(find.byTooltip('Hide password'), findsOneWidget);
    });

    testWidgets('a wrong sign-in keeps the sheet and shows the banner', (
      t,
    ) async {
      final rig = await open(t);
      await enter(t, 'agh_credentials_username_field', 'me');
      await enter(t, 'agh_credentials_password_field', 'nope');
      await t.tap(key('agh_credentials_submit_button'));
      await t.pumpAndSettle();
      expect(
        find.text('The sign-in was refused. Check the username and password.'),
        findsOneWidget,
      );
      expect(find.text('Sign in to AdGuard Home'), findsOneWidget);
      expect(rig.kv.values.containsKey('agh_creds_local_r1'), isFalse);
    });

    testWidgets('submitting shows the busy label and disables the fields', (
      t,
    ) async {
      final rig = await open(t);
      rig.local.signInGate = Completer<void>();
      await enter(t, 'agh_credentials_username_field', 'me');
      await enter(t, 'agh_credentials_password_field', 'pw');
      await t.tap(key('agh_credentials_submit_button'));
      await t.pump();
      expect(find.text('Signing in…'), findsOneWidget);
      expect(
        t.widget<FilledButton>(key('agh_credentials_submit_button')).onPressed,
        isNull,
      );
      expect(
        t
            .widget<TextField>(
              find.descendant(
                of: key('agh_credentials_username_field'),
                matching: find.byType(TextField),
              ),
            )
            .enabled,
        isFalse,
      );
      rig.local.signInGate!.complete();
      await t.pumpAndSettle();
    });

    testWidgets('a good sign-in closes the sheet, saves and reads again', (
      t,
    ) async {
      final rig = await open(t);
      await enter(t, 'agh_credentials_username_field', 'me');
      await enter(t, 'agh_credentials_password_field', 'pw');
      await t.tap(key('agh_credentials_submit_button'));
      await t.pumpAndSettle();
      expect(find.text('Sign in to AdGuard Home'), findsNothing);
      expect(jsonDecode(rig.kv.values['agh_creds_local_r1']!), {
        'username': 'me',
        'password': 'pw',
      });
      expect(key('agh_auth_required_banner'), findsNothing);
      expect(key('agh_protection_toggle_switch'), findsOneWidget);
    });
  });

  group('your own rules', () {
    Future<Rig> open(WidgetTester t) async {
      final rig = Rig();
      await openRig(t, rig);
      await tapKey(t, 'agh_manage_user_rules_button');
      return rig;
    }

    testWidgets('prefilled, counted live, with the help text', (t) async {
      await open(t);
      expect(key('agh_custom_rules_dialog'), findsOneWidget);
      expect(find.text('1 rules. One per line.'), findsOneWidget);
      expect(
        t
            .widget<TextField>(key('agh_custom_rules_text_field'))
            .controller!
            .text,
        '||x.example^',
      );
      await enter(
        t,
        'agh_custom_rules_text_field',
        '||a.example^\n! a note\n\n@@||b.example^  \n',
      );
      await t.pump();
      expect(find.text('2 rules. One per line.'), findsOneWidget);
      expect(
        find.textContaining(
          '||site.com^ blocks a site and everything under it.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('save sends the lines, says so and closes', (t) async {
      final rig = await open(t);
      final before = rig.local.count('filtering');
      await enter(
        t,
        'agh_custom_rules_text_field',
        '||a.example^\n! a note\n\n@@||b.example^  \n',
      );
      await tapKey(t, 'agh_custom_rules_save_button');
      expect(
        rig.local.calls,
        contains('rules ||a.example^|! a note|@@||b.example^'),
      );
      expect(find.text('Your rules are saved.'), findsOneWidget);
      expect(key('agh_custom_rules_dialog'), findsNothing);
      expect(rig.local.count('filtering'), before + 1);
      expect(find.text('3 rules'), findsOneWidget);
    });

    testWidgets('a refusal shows the server text and stays', (t) async {
      final rig = await open(t);
      rig.local.writeError = const AghError(AghErrorKind.http, 'bad rule', 400);
      await tapKey(t, 'agh_custom_rules_save_button');
      expect(key('agh_custom_rules_error_banner'), findsOneWidget);
      expect(find.text('bad rule'), findsOneWidget);
      expect(key('agh_custom_rules_dialog'), findsOneWidget);
    });

    testWidgets('an unexplained failure uses the plain text', (t) async {
      final rig = await open(t);
      rig.local.writeError = StateError('x');
      await tapKey(t, 'agh_custom_rules_save_button');
      expect(
        find.text("AdGuard Home didn't save them. Try again."),
        findsOneWidget,
      );
    });

    testWidgets('the field is disabled while saving', (t) async {
      final rig = await open(t);
      rig.local.writeGate = Completer<void>();
      await t.tap(key('agh_custom_rules_save_button'));
      await t.pump();
      expect(
        t.widget<TextField>(key('agh_custom_rules_text_field')).enabled,
        isFalse,
      );
      rig.local.writeGate!.complete();
      await t.pumpAndSettle();
    });
  });

  group('top lists', () {
    const stats = AghStats(
      queries: 10,
      blocked: 3,
      avgMs: 1,
      topQueried: [AghTop('Google.com', 900), AghTop('apple.com', 300)],
      topBlocked: [
        AghTop('ads.google.com', 200),
        AghTop('tracker.example', 100),
        AghTop('metrics.example', 50),
      ],
      topClients: [],
    );

    Future<void> open(WidgetTester t, {int tab = 0}) => openLauncher(
      t,
      Rig(),
      (c) => AdGuardTopListsBottomSheet.show(c, stats, tab: tab),
    );

    testWidgets('tabs with their counts and rows', (t) async {
      await open(t);
      expect(find.text('Top activity'), findsOneWidget);
      expect(find.text('Blocked · 3'), findsOneWidget);
      expect(find.text('Looked up · 2'), findsOneWidget);
      expect(find.text('Devices · 0'), findsOneWidget);
      expect(find.text('ads.google.com'), findsOneWidget);
      expect(find.text('200'), findsOneWidget);
      await t.tap(find.text('Looked up · 2'));
      await t.pump();
      expect(find.text('Google.com'), findsOneWidget);
      expect(find.text('ads.google.com'), findsNothing);
    });

    testWidgets('opens on the asked tab', (t) async {
      await open(t, tab: 1);
      expect(find.text('Google.com'), findsOneWidget);
    });

    testWidgets('an empty tab says nothing yet', (t) async {
      await open(t);
      await t.tap(find.text('Devices · 0'));
      await t.pump();
      expect(find.text('Nothing yet.'), findsOneWidget);
    });

    testWidgets('search ignores case and survives a tab change', (t) async {
      await open(t);
      await enter(t, 'agh_top_lists_sheet_search_field', 'EXAMPLE');
      await t.pump();
      expect(find.text('ads.google.com'), findsNothing);
      expect(find.text('tracker.example'), findsOneWidget);
      expect(find.text('metrics.example'), findsOneWidget);
      await t.tap(find.text('Looked up · 2'));
      await t.pump();
      expect(find.text('Nothing matches.'), findsOneWidget);
      await t.tap(find.byTooltip('Clear'));
      await t.pump();
      expect(find.text('Google.com'), findsOneWidget);
    });

    testWidgets('the bars follow the largest count and the tab colour', (
      t,
    ) async {
      await open(t);
      final ks = t.element(find.byType(AdGuardTopListsBottomSheet)).ks;
      LinearProgressIndicator bar(int at) => t
          .widgetList<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          )
          .elementAt(at);
      expect(bar(0).value, 1.0);
      expect(bar(1).value, 0.5);
      expect((bar(0).valueColor! as AlwaysStoppedAnimation).value, ks.bad);
      expect(bar(0).backgroundColor, ks.line);
      await t.tap(find.text('Looked up · 2'));
      await t.pump();
      expect((bar(0).valueColor! as AlwaysStoppedAnimation).value, ks.ac);
    });

    testWidgets('tapping a row copies it and says so', (t) async {
      final copied = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(t);
      await t.tap(find.text('ads.google.com'));
      await t.pump();
      expect(copied, ['ads.google.com']);
      expect(find.text('Copied ads.google.com.'), findsOneWidget);
    });

    testWidgets('the close button closes', (t) async {
      await open(t);
      await t.tap(key('agh_top_lists_sheet_close_button'));
      await t.pumpAndSettle();
      expect(key('agh_top_lists_bottom_sheet'), findsNothing);
    });
  });

  group('block lists page', () {
    Future<Rig> open(
      WidgetTester t, {
      List<AghFilterList>? block,
      List<AghFilterList> allow = const [],
    }) async {
      final rig = Rig();
      rig.local.filteringValue = AghFiltering(
        blocklists:
            block ??
            [
              aghList(
                1,
                'First list',
                rules: 65000,
                updated: '2026-10-07T12:00:00Z',
              ),
              aghList(2, 'Second list', enabled: false, rules: 12),
            ],
        allowlists: allow,
        customRules: const [],
      );
      await openRig(t, rig);
      await t.tap(key('agh_filtering_card'));
      await t.pumpAndSettle();
      return rig;
    }

    testWidgets('tabs, summaries and the add and update rows', (t) async {
      await open(t);
      expect(
        find.text('Lists of sites AdGuard Home blocks, or always lets through'),
        findsOneWidget,
      );
      expect(find.text('Block · 2'), findsOneWidget);
      expect(find.text('Allow · 0'), findsOneWidget);
      final stamp = DateFormat(
        'd MMM, HH:mm',
      ).format(DateTime.parse('2026-10-07T12:00:00Z').toLocal());
      expect(find.text('65,000 rules, updated $stamp'), findsOneWidget);
      expect(find.text('12 rules, never updated'), findsOneWidget);
      expect(find.text('Add a block list'), findsOneWidget);
      expect(find.text('Check every list for updates'), findsOneWidget);
      expect(t.widget<Switch>(key('agh_filter_list_toggle_2')).value, isFalse);
    });

    testWidgets('a date that does not parse is shown as it came', (t) async {
      await open(t, block: [aghList(1, 'Odd', updated: 'yesterday')]);
      expect(find.text('5 rules, updated yesterday'), findsOneWidget);
    });

    testWidgets('search by name or address, and the empty texts', (t) async {
      await open(t);
      await enter(t, 'agh_filter_lists_search_field', 'SECOND');
      await t.pump();
      expect(find.text('First list'), findsNothing);
      expect(find.text('Second list'), findsOneWidget);
      await enter(t, 'agh_filter_lists_search_field', 'example.com/1.txt');
      await t.pump();
      expect(find.text('First list'), findsOneWidget);
      await enter(t, 'agh_filter_lists_search_field', 'zzz');
      await t.pump();
      expect(find.text('Nothing matches.'), findsOneWidget);
      await enter(t, 'agh_filter_lists_search_field', '');
      await t.tap(key('agh_filter_lists_tab_allowlists'));
      await t.pump();
      expect(find.text('No allow lists yet.'), findsOneWidget);
      expect(find.text('Add an allow list'), findsOneWidget);
    });

    testWidgets('no block lists yet', (t) async {
      await open(t, block: const []);
      expect(find.text('No block lists yet.'), findsOneWidget);
    });

    testWidgets('the switch turns a list off or on', (t) async {
      final rig = await open(t);
      await t.tap(key('agh_filter_list_toggle_1'));
      await t.pumpAndSettle();
      expect(
        rig.local.calls,
        contains(
          'update https://example.com/1.txt First list https://example.com/1.txt false false',
        ),
      );
    });

    testWidgets('busy shows progress and locks the switches', (t) async {
      final rig = await open(t);
      rig.local.writeGate = Completer<void>();
      await t.tap(key('agh_filter_list_toggle_1'));
      await t.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        t.widget<Switch>(key('agh_filter_list_toggle_2')).onChanged,
        isNull,
      );
      expect(
        t.widget<KsRow>(key('agh_filter_lists_update_button')).onTap,
        isNull,
      );
      rig.local.writeGate!.complete();
      await t.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('a refused write shows its text in the page banner', (t) async {
      final rig = await open(t);
      rig.local.writeError = const AghError(AghErrorKind.http, 'nope', 400);
      await t.tap(key('agh_filter_list_toggle_1'));
      await t.pumpAndSettle();
      expect(key('agh_filter_list_error_banner'), findsOneWidget);
      expect(find.text('nope'), findsOneWidget);
    });

    testWidgets('check every list for updates says when done', (t) async {
      final rig = await open(t);
      await t.tap(key('agh_filter_lists_update_button'));
      await t.pumpAndSettle();
      expect(rig.local.calls, contains('refresh'));
      expect(find.text('The lists are up to date.'), findsOneWidget);
    });

    testWidgets('a failed update check stays quiet and shows the banner', (
      t,
    ) async {
      final rig = await open(t);
      rig.local.writeError = const AghError(
        AghErrorKind.http,
        'fetch failed',
        500,
      );
      await t.tap(key('agh_filter_lists_update_button'));
      await t.pumpAndSettle();
      expect(find.text('The lists are up to date.'), findsNothing);
      expect(find.text('fetch failed'), findsOneWidget);
    });

    group('add form', () {
      Future<Rig> openAdd(WidgetTester t, {bool allowTab = false}) async {
        final rig = await open(t);
        if (allowTab) {
          await t.tap(key('agh_filter_lists_tab_allowlists'));
          await t.pump();
        }
        await tapKey(t, 'agh_add_filter_list_button');
        return rig;
      }

      testWidgets('presets fill the name and the address', (t) async {
        await openAdd(t);
        expect(key('agh_add_filter_list_dialog'), findsOneWidget);
        expect(find.text('Popular lists'), findsOneWidget);
        expect(find.text('Or your own'), findsOneWidget);
        await tapKey(t, 'agh_filter_list_preset_OISD Basic');
        expect(
          t
              .widget<TextField>(
                find.descendant(
                  of: key('agh_add_filter_name_input'),
                  matching: find.byType(TextField),
                ),
              )
              .controller!
              .text,
          'OISD Basic',
        );
        expect(
          t
              .widget<TextField>(
                find.descendant(
                  of: key('agh_add_filter_url_input'),
                  matching: find.byType(TextField),
                ),
              )
              .controller!
              .text,
          'https://small.oisd.nl',
        );
        for (final name in [
          'AdGuard DNS filter',
          'AdAway Default Blocklist',
          'Steven Black Unified',
          "Peter Lowe's List",
        ]) {
          expect(key('agh_filter_list_preset_$name'), findsOneWidget);
        }
      });

      testWidgets('the validators speak plainly', (t) async {
        await openAdd(t);
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(find.text('Give it a name.'), findsOneWidget);
        expect(find.text("Paste the list's web address."), findsOneWidget);
        await enter(t, 'agh_add_filter_name_input', 'Mine');
        await enter(t, 'agh_add_filter_url_input', 'ftp://x/list');
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(
          find.text('It should start with http:// or https://'),
          findsOneWidget,
        );
      });

      testWidgets('submitting adds the list, says so and closes', (t) async {
        final rig = await openAdd(t);
        await tapKey(t, 'agh_filter_list_preset_AdAway Default Blocklist');
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(
          rig.local.calls,
          contains(
            'add AdAway Default Blocklist https://adaway.org/hosts.txt false',
          ),
        );
        expect(find.text('AdAway Default Blocklist is added.'), findsOneWidget);
        expect(key('agh_add_filter_list_dialog'), findsNothing);
      });

      testWidgets('the allow switch changes the title and hides presets', (
        t,
      ) async {
        final rig = await openAdd(t);
        await t.tap(find.text('Allow list'));
        await t.pumpAndSettle();
        expect(find.text('Add an allow list'), findsWidgets);
        expect(find.text('Popular lists'), findsNothing);
        await enter(t, 'agh_add_filter_name_input', 'Mine');
        await enter(t, 'agh_add_filter_url_input', 'https://mine.example/list');
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(
          rig.local.calls,
          contains('add Mine https://mine.example/list true'),
        );
      });

      testWidgets('the allow tab opens the form on allow', (t) async {
        await openAdd(t, allowTab: true);
        expect(find.text('Popular lists'), findsNothing);
        expect(find.text('Sites on it are always let through'), findsOneWidget);
      });

      testWidgets('a duplicate address is refused before any call', (t) async {
        final rig = await openAdd(t);
        await enter(t, 'agh_add_filter_name_input', 'Again');
        await enter(t, 'agh_add_filter_url_input', 'https://example.com/1.txt');
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(
          find.text('A filter list with this URL already exists.'),
          findsOneWidget,
        );
        expect(rig.local.calls.where((c) => c.startsWith('add')), isEmpty);
      });

      testWidgets('an address without a host is refused', (t) async {
        final rig = await openAdd(t);
        await enter(t, 'agh_add_filter_name_input', 'Nowhere');
        await enter(t, 'agh_add_filter_url_input', 'http://');
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(
          find.text(
            'Enter a web address that starts with http:// or https://.',
          ),
          findsOneWidget,
        );
        expect(rig.local.calls.where((c) => c.startsWith('add')), isEmpty);
      });

      testWidgets('a refusal shows the server text', (t) async {
        final rig = await openAdd(t);
        rig.local.writeError = const AghError(
          AghErrorKind.http,
          'unreachable list',
          400,
        );
        await enter(t, 'agh_add_filter_name_input', 'Mine');
        await enter(t, 'agh_add_filter_url_input', 'https://mine.example/list');
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(find.text('unreachable list'), findsWidgets);
        expect(key('agh_add_filter_list_dialog'), findsOneWidget);
      });

      testWidgets('an unexplained failure uses the plain text', (t) async {
        final rig = await openAdd(t);
        rig.local.writeError = StateError('x');
        await enter(t, 'agh_add_filter_name_input', 'Mine');
        await enter(t, 'agh_add_filter_url_input', 'https://mine.example/list');
        await tapKey(t, 'agh_add_filter_submit_button');
        expect(
          find.text("AdGuard Home didn't add it. Check the address."),
          findsOneWidget,
        );
      });
    });

    group('edit form', () {
      Future<Rig> openEdit(WidgetTester t) async {
        final rig = await open(t);
        await tapKey(t, 'agh_filter_list_tile_1');
        return rig;
      }

      testWidgets('shows the list and saves the changes', (t) async {
        final rig = await openEdit(t);
        expect(key('agh_edit_filter_list_dialog'), findsOneWidget);
        expect(find.text('Use this list'), findsOneWidget);
        await enter(t, 'agh_edit_filter_name_input', 'Renamed');
        await t.tap(find.text('Use this list'));
        await t.pump();
        await tapKey(t, 'agh_edit_filter_submit_button');
        expect(
          rig.local.calls,
          contains(
            'update https://example.com/1.txt Renamed https://example.com/1.txt false false',
          ),
        );
        expect(key('agh_edit_filter_list_dialog'), findsNothing);
      });

      testWidgets('the same validators apply', (t) async {
        await openEdit(t);
        await enter(t, 'agh_edit_filter_name_input', '');
        await enter(t, 'agh_edit_filter_url_input', 'nope');
        await tapKey(t, 'agh_edit_filter_submit_button');
        expect(find.text('Give it a name.'), findsOneWidget);
        expect(
          find.text('It should start with http:// or https://'),
          findsOneWidget,
        );
      });

      testWidgets('a failed save uses the plain text', (t) async {
        final rig = await openEdit(t);
        rig.local.writeError = StateError('x');
        await tapKey(t, 'agh_edit_filter_submit_button');
        expect(find.text("AdGuard Home didn't save that."), findsOneWidget);
      });

      testWidgets('remove asks first, then removes and says so', (t) async {
        final rig = await openEdit(t);
        await tapKey(t, 'agh_filter_list_delete_button');
        expect(find.text('Remove First list?'), findsOneWidget);
        expect(
          find.text('AdGuard Home stops using this list.'),
          findsOneWidget,
        );
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(rig.local.calls.where((c) => c.startsWith('remove')), isEmpty);
        await tapKey(t, 'agh_filter_list_delete_button');
        await t.tap(find.text('Remove'));
        await t.pumpAndSettle();
        expect(
          rig.local.calls,
          contains('remove https://example.com/1.txt false'),
        );
        expect(find.text('First list is removed.'), findsOneWidget);
        expect(key('agh_edit_filter_list_dialog'), findsNothing);
      });

      testWidgets('a failed remove says so', (t) async {
        final rig = await openEdit(t);
        rig.local.writeError = StateError('x');
        await tapKey(t, 'agh_filter_list_delete_button');
        await t.tap(find.text('Remove'));
        await t.pumpAndSettle();
        expect(find.text("AdGuard Home didn't remove it."), findsOneWidget);
        expect(key('agh_edit_filter_list_dialog'), findsOneWidget);
      });
    });
  });

  group('profile form', () {
    Future<Rig> open(WidgetTester t, {Rig? rig}) async {
      rig ??= Rig();
      await openRig(t, rig);
      await tapKey(t, 'agh_add_external_profile_button');
      return rig;
    }

    String text(WidgetTester t, String field) => t
        .widget<TextField>(
          find.descendant(of: key(field), matching: find.byType(TextField)),
        )
        .controller!
        .text;

    testWidgets('titles, hints and the empty validators', (t) async {
      await open(t);
      expect(find.text('AdGuard Home on another device'), findsOneWidget);
      expect(
        find.text('For one that runs on a Raspberry Pi, a NAS or a computer'),
        findsOneWidget,
      );
      expect(text(t, 'agh_profile_port_field'), '3000');
      await tapKey(t, 'agh_save_profile_button');
      expect(find.text('Please enter a name'), findsOneWidget);
      expect(find.text('Host is required'), findsOneWidget);
      await enter(t, 'agh_profile_host_field', 'not a host!');
      await enter(t, 'agh_profile_port_field', '70000');
      await tapKey(t, 'agh_save_profile_button');
      expect(find.text('Enter a valid IP address or hostname'), findsOneWidget);
      expect(find.text('A number from 1 to 65535'), findsOneWidget);
    });

    testWidgets('the address is cleaned before the check', (t) async {
      for (final (typed, host, port, https) in [
        ('https://pi.local:8443/admin', 'pi.local', '8443', true),
        ('http://10.0.0.5/x/y', '10.0.0.5', '3000', false),
        ('[fe80::1]:3001', 'fe80::1', '3001', false),
        ('10.0.0.7:81', '10.0.0.7', '81', false),
        ('  nas.lan  ', 'nas.lan', '3000', false),
      ]) {
        await open(t);
        await enter(t, 'agh_profile_name_field', 'Pi');
        await enter(t, 'agh_profile_host_field', typed);
        await tapKey(t, 'agh_test_connection_button');
        expect(text(t, 'agh_profile_host_field'), host, reason: typed);
        expect(text(t, 'agh_profile_port_field'), port, reason: typed);
        expect(
          t.widget<Switch>(switchOf('agh_profile_https_switch')).value,
          https,
          reason: typed,
        );
      }
    });

    testWidgets('a bad port or a name with colons stays invalid', (t) async {
      await open(t);
      await enter(t, 'agh_profile_name_field', 'Pi');
      await enter(t, 'agh_profile_host_field', 'host:abc');
      await tapKey(t, 'agh_test_connection_button');
      expect(find.text('Enter a valid IP address or hostname'), findsOneWidget);
      await enter(t, 'agh_profile_host_field', '10.0.0.999');
      await tapKey(t, 'agh_test_connection_button');
      expect(find.text('Enter a valid IP address or hostname'), findsOneWidget);
    });

    Future<void> check(
      WidgetTester t,
      Rig rig,
      AghCheck result, {
      bool typed = false,
    }) async {
      rig.checkResult = result;
      await enter(t, 'agh_profile_name_field', 'Pi');
      await enter(t, 'agh_profile_host_field', '10.0.0.5');
      await enter(t, 'agh_profile_username_field', typed ? 'me' : '');
      await enter(t, 'agh_profile_password_field', typed ? 'pw' : '');
      await tapKey(t, 'agh_test_connection_button');
    }

    Color dot(WidgetTester t) => t
        .widget<KsDot>(
          find.descendant(
            of: key('agh_test_status_indicator'),
            matching: find.byType(KsDot),
          ),
        )
        .color;

    testWidgets('each check result has its text and dot', (t) async {
      for (final (result, typed, message, tone)
          in <(AghCheck, bool, String, String)>[
            (AghCheck.works, false, 'It answers, and the sign-in works.', 'ok'),
            (
              AghCheck.auth,
              true,
              'The sign-in was refused. Check the username and password.',
              'bad',
            ),
            (AghCheck.auth, false, 'It needs a name and password.', 'warn'),
            (
              AghCheck.unreachable,
              false,
              'No answer. Check the address, the port and that the device is on.',
              'warn',
            ),
            (
              AghCheck.notAdGuard,
              true,
              "Something answers there, but it isn't AdGuard Home.",
              'bad',
            ),
            (
              AghCheck.failed,
              false,
              "The check didn't work. Try again.",
              'warn',
            ),
          ]) {
        final rig = await open(t);
        await check(t, rig, result, typed: typed);
        expect(find.text(message), findsOneWidget, reason: '$result $typed');
        final ks = t
            .element(find.byKey(const Key('agh_test_status_indicator')))
            .ks;
        expect(dot(t), switch (tone) {
          'ok' => ks.ok,
          'bad' => ks.bad,
          _ => ks.warn,
        }, reason: '$result $typed');
      }
    });

    testWidgets('the check sends the typed sign-in and shows its busy label', (
      t,
    ) async {
      final rig = await open(t);
      await check(t, rig, AghCheck.works, typed: true);
      expect(rig.checks.single.$1.address, '10.0.0.5');
      expect(rig.checks.single.$2?.username, 'me');
      expect(rig.checks.single.$2?.password, 'pw');
      expect(find.text('Check it works'), findsOneWidget);
    });

    testWidgets('save adds the profile, its sign-in and switches to it', (
      t,
    ) async {
      final rig = await open(t);
      await enter(t, 'agh_profile_name_field', 'Pi');
      await enter(t, 'agh_profile_host_field', 'https://10.0.0.5:3443');
      await enter(t, 'agh_profile_username_field', 'me');
      await enter(t, 'agh_profile_password_field', 'pw');
      await tapKey(t, 'agh_save_profile_button');
      final saved =
          (jsonDecode(rig.kv.values['agh_instance_profiles']!) as List).single
              as Map;
      expect(saved['name'], 'Pi');
      expect(saved['host'], '10.0.0.5');
      expect(saved['port'], 3443);
      expect(saved['use_https'], true);
      expect(saved['id'], startsWith('ext_'));
      expect(rig.kv.values['agh_active_profile_r1'], saved['id']);
      expect(jsonDecode(rig.kv.values['agh_creds_${saved['id']}']!), {
        'username': 'me',
        'password': 'pw',
      });
      expect(find.text('AdGuard Home on another device'), findsNothing);
      expect(key('agh_profile_selector_button'), findsOneWidget);
      expect(find.text('Pi'), findsOneWidget);
    });

    testWidgets('editing keeps the stored sign-in when the fields are empty', (
      t,
    ) async {
      final rig = Rig()..addExternal(host: '10.0.0.9', port: 3100);
      rig.kv.values['agh_creds_ext_1'] = '{"username":"u","password":"p"}';
      await openRig(t, rig);
      await t.tap(key('agh_profile_selector_button'));
      await t.pumpAndSettle();
      await tapKey(t, 'agh_edit_active_profile_button');
      expect(find.text('Edit this AdGuard Home'), findsOneWidget);
      expect(text(t, 'agh_profile_name_field'), 'Pi');
      expect(text(t, 'agh_profile_host_field'), '10.0.0.9');
      expect(text(t, 'agh_profile_port_field'), '3100');
      await enter(t, 'agh_profile_name_field', 'Pi 2');
      await tapKey(t, 'agh_save_profile_button');
      expect(
        (jsonDecode(rig.kv.values['agh_instance_profiles']!) as List)
            .single['name'],
        'Pi 2',
      );
      expect(
        rig.kv.values['agh_creds_ext_1'],
        '{"username":"u","password":"p"}',
      );
      expect(find.text('Pi 2'), findsOneWidget);
    });

    testWidgets('a failed save says so and stays', (t) async {
      final rig = await open(t);
      await enter(t, 'agh_profile_name_field', 'Pi');
      await enter(t, 'agh_profile_host_field', '10.0.0.5');
      rig.kv.failing = true;
      await tapKey(t, 'agh_save_profile_button');
      expect(find.text("Couldn't save it. Try again."), findsOneWidget);
      expect(find.text('AdGuard Home on another device'), findsOneWidget);
    });

    testWidgets('the password can be shown', (t) async {
      await open(t);
      await t.tap(find.byTooltip('Show password'));
      await t.pump();
      expect(find.byTooltip('Hide password'), findsOneWidget);
    });
  });

  group('configure sheet', () {
    Future<Rig> open(
      WidgetTester t, {
      void Function(Rig rig)? setup,
      bool settle = true,
    }) async {
      final rig = Rig();
      setup?.call(rig);
      await openRig(t, rig);
      await t.ensureVisible(key('agh_configure_router_dns_btn'));
      await t.tap(key('agh_configure_router_dns_btn'));
      if (settle) await t.pumpAndSettle();
      return rig;
    }

    testWidgets('checking first, then the summary with the target', (t) async {
      final gate = Completer<void>();
      final rig = await open(
        t,
        setup: (r) => r.side.dnsmasqGate = gate,
        settle: false,
      );
      await t.pump();
      await t.pump();
      expect(find.text('Point the router at AdGuard Home'), findsOneWidget);
      expect(find.text('Checking the router…'), findsOneWidget);
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNull,
      );
      gate.complete();
      await t.pumpAndSettle();
      expect(find.text('Checking the router…'), findsNothing);
      expect(
        t.widget<Text>(key('agh_dns_target_forwarder_text')).data,
        '127.0.0.1',
      );
      expect(find.text('AdGuard Home on this router'), findsOneWidget);
      expect(
        find.text(
          'The router sends every lookup to AdGuard Home, so ads are blocked on every device without setting each one up.',
        ),
        findsOneWidget,
      );
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNotNull,
      );
      expect(key('agh_dns_advisory_warning_card'), findsNothing);
      expect(rig.side.calls, ['dnsmasq']);
    });

    testWidgets('the fallback choice has its two texts and help', (t) async {
      await open(t);
      expect(find.text('If AdGuard Home stops'), findsOneWidget);
      expect(
        find.text('Every lookup goes through AdGuard Home.'),
        findsOneWidget,
      );
      expect(find.text("Nothing works until it's back"), findsOneWidget);
      await t.tap(find.text("Nothing works until it's back"));
      await t.pumpAndSettle();
      await t.tap(find.text('Use the old servers instead').last);
      await t.pumpAndSettle();
      expect(find.text('Some lookups may skip AdGuard Home.'), findsOneWidget);
    });

    testWidgets('a loop blocks it and hides the advisory card', (t) async {
      await open(
        t,
        setup: (r) {
          r.local.upstreamList = ['127.0.0.1:5353', '127.0.0.1:5300'];
          r.side.dnsmasqPortValue = 5353;
        },
      );
      expect(key('agh_dns_loop_error_text'), findsOneWidget);
      expect(
        find.textContaining(
          'forwards queries back to router resolver on port 5353',
        ),
        findsOneWidget,
      );
      expect(key('agh_dns_advisory_warning_card'), findsNothing);
      expect(find.text('If AdGuard Home stops'), findsNothing);
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNull,
      );
    });

    testWidgets('a port conflict blocks it', (t) async {
      await open(t, setup: (r) => r.side.dnsmasqPortValue = 53);
      expect(key('agh_dns_conflict_error_text'), findsOneWidget);
      expect(
        find.textContaining(
          'Port conflict: AdGuard Home is configured on port 53',
        ),
        findsOneWidget,
      );
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNull,
      );
    });

    testWidgets('an advisory shows in its own card and does not block', (
      t,
    ) async {
      await open(t, setup: (r) => r.local.upstreamList = ['127.0.0.1:5300']);
      expect(key('agh_dns_advisory_warning_card'), findsOneWidget);
      expect(
        t.widget<Text>(key('agh_dns_advisory_warning_text')).data,
        contains('targets a local service on port 5300'),
      );
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNotNull,
      );
    });

    testWidgets('a failed loop check is only a note', (t) async {
      await open(
        t,
        setup: (r) => r.local.upstreamError = const AghError(
          AghErrorKind.timeout,
          'slow',
        ),
      );
      expect(
        t.widget<Text>(key('agh_dns_advisory_warning_text')).data,
        'Couldn\'t check for a DNS loop (slow). Check AdGuard\'s upstream servers before applying.',
      );
    });

    testWidgets('no router session cannot proceed', (t) async {
      await open(t, setup: (r) => r.sideAvailable = false);
      expect(find.text('No router session active.'), findsOneWidget);
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNull,
      );
    });

    testWidgets('a router that cannot be read says so', (t) async {
      await open(t, setup: (r) => r.side.dnsmasqError = StateError('x'));
      expect(find.text("Keystone couldn't check the router."), findsOneWidget);
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNull,
      );
    });

    testWidgets('a hostname target gets its neutral banner', (t) async {
      final rig = Rig()..addExternal(host: 'pi.local');
      await openLauncher(t, rig, ConfigureRouterDnsDialog.show);
      expect(
        find.text(
          'The address is a name, not a number. A fixed IP address is more reliable here.',
        ),
        findsOneWidget,
      );
      expect(
        t.widget<Text>(key('agh_dns_target_forwarder_text')).data,
        'pi.local',
      );
      expect(
        t.widget<FilledButton>(key('agh_apply_dns_btn')).onPressed,
        isNotNull,
      );
    });

    testWidgets('cancel closes without writing', (t) async {
      final rig = await open(t);
      await t.tap(key('agh_cancel_dns_btn'));
      await t.pumpAndSettle();
      expect(find.text('Point the router at AdGuard Home'), findsNothing);
      expect(rig.side.calls.where((c) => c.startsWith('configure')), isEmpty);
    });

    testWidgets('apply shows the working text, then the result', (t) async {
      final gate = Completer<void>();
      final rig = await open(t);
      rig.side.configureGate = gate;
      await t.tap(key('agh_apply_dns_btn'));
      await t.pump();
      expect(find.text('Changing the router…'), findsOneWidget);
      expect(
        find.text(
          'If the router stops answering, it puts the old settings back by itself within 30 seconds.',
        ),
        findsOneWidget,
      );
      expect(key('agh_apply_dns_btn'), findsNothing);
      expect(key('agh_cancel_dns_btn'), findsNothing);
      gate.complete();
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(key('agh_dns_config_result_title')).data,
        'Done. Every device now uses AdGuard Home.',
      );
      expect(find.text('Lookups go to 127.0.0.1, 1.1.1.1'), findsOneWidget);
      expect(rig.side.calls, contains('configure 127.0.0.1 false'));
      await t.tap(key('agh_dns_config_done_btn'));
      await t.pumpAndSettle();
      expect(find.text('Point the router at AdGuard Home'), findsNothing);
    });

    testWidgets('the old-servers choice is what gets applied', (t) async {
      final rig = await open(t);
      await t.tap(find.text("Nothing works until it's back"));
      await t.pumpAndSettle();
      await t.tap(find.text('Use the old servers instead').last);
      await t.pumpAndSettle();
      await t.tap(key('agh_apply_dns_btn'));
      await t.pumpAndSettle();
      expect(rig.side.calls, contains('configure 127.0.0.1 true'));
    });

    testWidgets('a success with advisories keeps them in a result card', (
      t,
    ) async {
      await open(t, setup: (r) => r.local.upstreamList = ['127.0.0.1:5300']);
      await t.tap(key('agh_apply_dns_btn'));
      await t.pumpAndSettle();
      expect(key('agh_dns_result_advisory_card'), findsOneWidget);
      expect(key('agh_dns_result_advisory_warning_text'), findsOneWidget);
    });

    testWidgets('no safety net is told under the title', (t) async {
      await open(
        t,
        setup: (r) => r.side.configureResult = const DnsResult(
          DnsOutcome.success,
          'Router DNS forwarding configured.',
          servers: ['127.0.0.1'],
          unprotected: true,
        ),
      );
      await t.tap(key('agh_apply_dns_btn'));
      await t.pumpAndSettle();
      expect(
        find.text(
          "Saved. This router can't undo changes by itself, so there was no safety net.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('rolled back, ambiguous and failed have their titles', (
      t,
    ) async {
      for (final (result, title) in [
        (
          const DnsResult(DnsOutcome.rolledBack, 'x'),
          'The router stopped answering, so it put the old settings back.',
        ),
        (
          const DnsResult(DnsOutcome.ambiguous, 'x'),
          "Keystone can't tell if it worked. Check the router.",
        ),
        (
          const DnsResult(
            DnsOutcome.failed,
            'The router refused the change, so the pending edits were dropped.',
          ),
          'The router refused the change, so the pending edits were dropped.',
        ),
      ]) {
        final rig = await open(
          t,
          setup: (r) => r.side.configureResult = result,
        );
        await t.tap(key('agh_apply_dns_btn'));
        await t.pumpAndSettle();
        expect(t.widget<Text>(key('agh_dns_config_result_title')).data, title);
        expect(find.text('Try again'), findsOneWidget);
        final before = rig.side.calls.where((c) => c == 'dnsmasq').length;
        await t.tap(find.text('Try again'));
        await t.pumpAndSettle();
        expect(rig.side.calls.where((c) => c == 'dnsmasq').length, before + 1);
        expect(key('agh_apply_dns_btn'), findsOneWidget);
        await t.tap(key('agh_cancel_dns_btn'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('the demo applies without a router', (t) async {
      final rig = Rig(demo: true);
      await openRig(t, rig);
      await tapKey(t, 'agh_configure_router_dns_btn');
      await t.tap(key('agh_apply_dns_btn'));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(key('agh_dns_config_result_title')).data,
        'Done. Every device now uses AdGuard Home.',
      );
      expect(find.text('Lookups go to 127.0.0.1'), findsOneWidget);
    });
  });

  group('revert sheet', () {
    Future<Rig> open(
      WidgetTester t, {
      List<String> servers = const ['127.0.0.1', '1.1.1.1'],
      void Function(Rig rig)? setup,
    }) async {
      final rig = Rig()
        ..detect = const AghDetect(
          installed: true,
          running: true,
          dhcp: [
            {
              '.type': 'dnsmasq',
              '.name': 'cfg01',
              'port': '5353',
              'server': ['127.0.0.1'],
            },
          ],
        );
      rig.side.servers = servers;
      setup?.call(rig);
      await openRig(t, rig);
      await tapKey(t, 'agh_revert_router_dns_btn');
      return rig;
    }

    testWidgets('summary with the rule and what remains', (t) async {
      await open(t);
      expect(key('agh_revert_dns_dialog'), findsOneWidget);
      expect(find.text('Stop sending lookups to AdGuard Home'), findsOneWidget);
      expect(
        find.text(
          'The router goes back to its own DNS, so ads are no longer blocked for devices that use the router.',
        ),
        findsOneWidget,
      );
      expect(find.text('Taken off'), findsOneWidget);
      expect(
        t.widget<Text>(key('agh_revert_dns_target_text')).data,
        '127.0.0.1',
      );
      expect(find.text('Lookups go to'), findsOneWidget);
      expect(
        t.widget<Text>(key('agh_revert_dns_remaining_text')).data,
        '1.1.1.1',
      );
      expect(key('agh_revert_dns_no_remaining_warning'), findsNothing);
      expect(
        t.widget<FilledButton>(key('agh_confirm_revert_dns_btn')).onPressed,
        isNotNull,
      );
    });

    testWidgets('nothing left says the provider takes over', (t) async {
      await open(t, servers: const ['127.0.0.1']);
      expect(
        t.widget<Text>(key('agh_revert_dns_remaining_text')).data,
        "The router's internet provider",
      );
      expect(
        find.text(
          'No other DNS servers are set, so the router uses the ones its internet provider gives it.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('no matching rule: banner, servers and Close', (t) async {
      await open(t, servers: const ['1.1.1.1']);
      expect(
        find.text("The router isn't sending lookups to this AdGuard Home."),
        findsOneWidget,
      );
      expect(key('agh_revert_dns_missing_error'), findsOneWidget);
      expect(find.text('Lookups go to 1.1.1.1'), findsOneWidget);
      expect(key('agh_confirm_revert_dns_btn'), findsNothing);
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
      expect(key('agh_revert_dns_dialog'), findsNothing);
    });

    testWidgets('two matching rules need LuCI', (t) async {
      await open(t, servers: const ['127.0.0.1', 'localhost']);
      expect(
        find.text(
          'The router has more than one rule for AdGuard Home. Check it in LuCI.',
        ),
        findsOneWidget,
      );
      expect(key('agh_revert_dns_ambiguous_error'), findsOneWidget);
    });

    testWidgets('cancel makes no router change', (t) async {
      final rig = await open(t);
      await t.tap(key('agh_cancel_revert_dns_btn'));
      await t.pumpAndSettle();
      expect(rig.side.calls.where((c) => c.startsWith('revert')), isEmpty);
    });

    testWidgets('confirm removes the rule and shows the result', (t) async {
      final rig = await open(t);
      await t.tap(key('agh_confirm_revert_dns_btn'));
      await t.pumpAndSettle();
      expect(rig.side.calls, contains('revert 127.0.0.1'));
      expect(
        t.widget<Text>(key('agh_revert_dns_result_title')).data,
        'Done. The router no longer sends lookups to AdGuard Home.',
      );
      expect(find.text('Lookups now go to 1.1.1.1'), findsOneWidget);
      expect(key('agh_revert_dns_retry_btn'), findsNothing);
      await t.tap(key('agh_revert_dns_done_btn'));
      await t.pumpAndSettle();
      expect(key('agh_revert_dns_dialog'), findsNothing);
    });

    testWidgets('a failure shows its message and Try again checks again', (
      t,
    ) async {
      final rig = await open(
        t,
        setup: (r) => r.side.revertResult = const DnsResult(
          DnsOutcome.failed,
          'The forwarding rule is already gone from the router, so there was nothing to undo.',
        ),
      );
      await t.tap(key('agh_confirm_revert_dns_btn'));
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(key('agh_revert_dns_result_title')).data,
        'The forwarding rule is already gone from the router, so there was nothing to undo.',
      );
      final before = rig.side.calls.where((c) => c == 'dnsmasq').length;
      await t.tap(key('agh_revert_dns_retry_btn'));
      await t.pumpAndSettle();
      expect(rig.side.calls.where((c) => c == 'dnsmasq').length, before + 1);
      expect(key('agh_confirm_revert_dns_btn'), findsOneWidget);
    });

    testWidgets('an empty failure message says it did not change', (t) async {
      await open(
        t,
        setup: (r) =>
            r.side.revertResult = const DnsResult(DnsOutcome.failed, ''),
      );
      await t.tap(key('agh_confirm_revert_dns_btn'));
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(key('agh_revert_dns_result_title')).data,
        "The router didn't change.",
      );
    });

    testWidgets('rolled back and ambiguous have the same titles as configure', (
      t,
    ) async {
      for (final (outcome, title) in [
        (
          DnsOutcome.rolledBack,
          'The router stopped answering, so it put the old settings back.',
        ),
        (
          DnsOutcome.ambiguous,
          "Keystone can't tell if it worked. Check the router.",
        ),
      ]) {
        await open(
          t,
          setup: (r) => r.side.revertResult = DnsResult(outcome, 'x'),
        );
        await t.tap(key('agh_confirm_revert_dns_btn'));
        await t.pumpAndSettle();
        expect(t.widget<Text>(key('agh_revert_dns_result_title')).data, title);
        await t.tap(key('agh_revert_dns_done_btn'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('the demo reverts and shows the remaining server', (t) async {
      await openLauncher(t, Rig(demo: true), RevertRouterDnsDialog.show);
      await t.tap(key('agh_confirm_revert_dns_btn'));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(key('agh_revert_dns_result_title')).data,
        'Done. The router no longer sends lookups to AdGuard Home.',
      );
      expect(find.text('Lookups now go to 1.1.1.1'), findsOneWidget);
    });
  });
}
