// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const List<String> _resetSteps = <String>[
  'Keep the router switched on.',
  'Press and hold the reset button on the back for about 10 seconds, '
      'until the lights flash.',
  'Wait 2 to 3 minutes for it to restart, then Connect with no password.',
];

class SignInHelpScreen extends StatefulWidget {
  const SignInHelpScreen({
    super.key,
    required this.routerLabel,
    required this.address,
    this.openReset = false,
  });

  final String routerLabel;
  final String address;
  final bool openReset;

  @override
  State<SignInHelpScreen> createState() => _SignInHelpScreenState();
}

class _SignInHelpScreenState extends State<SignInHelpScreen> {
  late int? _open = widget.openReset ? 1 : null;

  bool _usesHttps() {
    try {
      final routers = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(routersProvider).valueOrNull?.routers;
      for (final router in routers ?? const []) {
        if (router.host == widget.address) return router.https;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _openLuci() {
    final scheme = _usesHttps() ? 'https' : 'http';
    return launchUrl(
      Uri.parse('$scheme://${widget.address}/cgi-bin/luci'),
      mode: LaunchMode.externalApplication,
    );
  }

  List<Widget> _answer(int index, KeystoneColors ks) {
    final body = KeystoneType.body(ks.tx2);
    switch (index) {
      case 0:
        return [
          Text(
            "Check this phone is on the router's Wi-Fi, not mobile data, "
            "and that the router's lights are on.",
            style: body,
          ),
        ];
      case 1:
        return [
          Text(
            'If you never set one, leave it empty and tap Sign in.',
            style: body,
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < _resetSteps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 22, child: Text('${i + 1}.', style: body)),
                  Expanded(child: Text(_resetSteps[i], style: body)),
                ],
              ),
            ),
          const KsBanner(
            'This erases all its settings, including your Wi-Fi name and '
            'password.',
          ),
        ];
      case 2:
        return [
          Text(
            'Usually 192.168.1.1. If yours is different, use Other router to '
            'enter it.',
            style: body,
          ),
        ];
      default:
        return [
          Text(
            'It signs in the same way LuCI does. Nothing changes until you '
            'choose it.',
            style: body,
          ),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    const questions = <String>[
      "Keystone can't find my router",
      "I don't know the password",
      'Which address should I use?',
      'What can Keystone change?',
    ];
    return Scaffold(
      backgroundColor: ks.bg,
      appBar: AppBar(
        backgroundColor: ks.bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: ks.tx,
        titleSpacing: 0,
        title: Text('Back', style: KeystoneType.body(ks.mu)),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                children: [
                  KsTitle(
                    'Help connecting',
                    subtitle:
                        'For an ${widget.routerLabel} at ${widget.address}',
                  ),
                  for (var i = 0; i < questions.length; i++)
                    _Question(
                      title: questions[i],
                      open: _open == i,
                      onTap: () =>
                          setState(() => _open = _open == i ? null : i),
                      children: _answer(i, ks),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  onPressed: _openLuci,
                  child: const Text('Open LuCI in a browser'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Question extends StatelessWidget {
  const _Question({
    required this.title,
    required this.open,
    required this.onTap,
    required this.children,
  });

  final String title;
  final bool open;
  final VoidCallback onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        color: ks.node,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ks.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title, style: KeystoneType.bodyStrong(ks.tx)),
                    ),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(LucideIcons.chevronDown, color: ks.mu),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
        ],
      ),
    );
  }
}
