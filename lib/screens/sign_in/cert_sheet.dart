// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const List<String> _months = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _day(DateTime when) =>
    '${when.day} ${_months[when.month - 1]} ${when.year}';

String _grouped(String fingerprint) {
  final upper = fingerprint.toUpperCase();
  final pairs = <String>[
    for (var i = 0; i < upper.length; i += 2)
      upper.substring(i, i + 2 > upper.length ? upper.length : i + 2),
  ];
  return pairs.join(':');
}

Future<bool> showCertSheet(BuildContext context, CoreError error) async {
  final info = error.certInfo;
  if (info == null) return false;
  final changed = error.kind == CoreErrorKind.certChanged;
  final place = '${info.host}:${info.port}';
  final answer = await ksSheet<bool>(context, (sheet) {
    final ks = sheet.ks;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: KeystoneType.caption(ks.mu)),
          const SizedBox(height: 2),
          SelectableText(value, style: KeystoneType.secondary(ks.tx)),
        ],
      ),
    );
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            changed ? "The router's certificate changed" : 'Trust this router?',
            style: KeystoneType.sheetTitle(ks.tx),
          ),
          const SizedBox(height: 8),
          Text(
            changed
                ? '$place shows a different certificate than last time. '
                      "That's expected after a reset, a firmware upgrade or a "
                      'new certificate. It can also mean someone is listening '
                      'in. Only trust it if you changed something on the '
                      'router.'
                : "$place uses a certificate your phone doesn't know. "
                      'Routers often make their own, which is normal. Only '
                      'trust it if this is your router.',
            style: KeystoneType.body(ks.tx2),
          ),
          row('Made for', info.subject),
          row('Made by', info.issuer),
          row('Good from', '${_day(info.validFrom)} to ${_day(info.validTo)}'),
          row('Fingerprint', _grouped(info.fingerprint)),
          if (changed && error.oldFingerprint != null)
            row('Before', _grouped(error.oldFingerprint!)),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(sheet, false),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: ks.bad,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(sheet, true),
                  child: const Text('Trust it'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  });
  return answer == true;
}
