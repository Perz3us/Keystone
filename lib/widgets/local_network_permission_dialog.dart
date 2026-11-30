// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

Future<bool?> showLocalNetworkSheet(
  BuildContext context, {
  bool blocked = false,
}) => ksSheet<bool>(context, (sheet) => _ask(sheet, blocked));

Widget _ask(BuildContext sheet, bool blocked) {
  final ks = sheet.ks;
  final title = blocked
      ? 'Keystone can\'t reach your router'
      : 'Find your router';
  final why = blocked
      ? 'Local network access is off for Keystone. Turn it on in '
            'Settings, under Permissions.'
      : 'Android asks before an app talks to devices on your Wi-Fi. '
            'Keystone only talks to your router, and nothing leaves your '
            'home network.';
  void go() {
    Navigator.of(sheet).pop(!blocked);
    if (blocked) openAppSettings();
  }

  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: KeystoneType.sheetTitle(ks.tx)),
      const SizedBox(height: 8),
      Text(why, style: KeystoneType.body(ks.tx2)),
      const SizedBox(height: 24),
      FilledButton(
        onPressed: go,
        child: Text(blocked ? 'Open Settings' : 'Continue'),
      ),
      const SizedBox(height: 4),
      TextButton(
        onPressed: () => Navigator.of(sheet).pop(false),
        child: const Text('Not now'),
      ),
    ],
  );
}

const _channel = MethodChannel('com.perz3us.keystone/local_network_permission');

bool get _android => !kIsWeb && Platform.isAndroid;

Future<bool> _invoke(String method, {bool otherwise = true}) async {
  try {
    return await _channel.invokeMethod<bool>(method) ?? otherwise;
  } on PlatformException {
    return otherwise;
  } on MissingPluginException {
    return otherwise;
  }
}

Future<bool> openAppSettings() async {
  if (_android) return _invoke('openAppSettings', otherwise: false);
  if (kIsWeb || !Platform.isIOS) return false;
  try {
    final uri = Uri.parse('app-settings:');
    return await canLaunchUrl(uri) && await launchUrl(uri);
  } catch (_) {
    return false;
  }
}

Future<bool> askLocalNetwork(BuildContext context) async {
  if (!_android) return true;
  if (await _invoke('checkLocalNetworkPermission')) return true;
  if (!context.mounted) return false;
  if (await showLocalNetworkSheet(context) != true) return false;
  if (await _invoke('requestLocalNetworkPermission')) return true;
  if (context.mounted) {
    await showLocalNetworkSheet(context, blocked: true);
  }
  return false;
}
