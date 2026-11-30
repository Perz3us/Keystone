// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';

enum PasswordGrade { weak, fair, strong, veryStrong }

final _rules = <bool Function(String)>[
  (p) => p.length >= 8,
  (p) => p.length >= 12,
  (p) => p.contains(RegExp('[A-Z]')) && p.contains(RegExp('[a-z]')),
  (p) => p.contains(RegExp('[0-9]')),
  (p) => p.contains(RegExp(r'[@$!%*?&#^()_+\-=\[\]{};:"\\|,.<>/\~`]')),
];

PasswordGrade? gradeOf(String password) {
  if (password.length < 8) return null;
  final met = _rules.where((rule) => rule(password)).length;
  return switch (met) {
    <= 1 => PasswordGrade.weak,
    2 => PasswordGrade.fair,
    3 || 4 => PasswordGrade.strong,
    _ => PasswordGrade.veryStrong,
  };
}

class StrengthBar extends StatelessWidget {
  const StrengthBar({super.key, required this.password});

  final String password;

  @override
  Widget build(BuildContext context) {
    final grade = gradeOf(password);
    if (grade == null) return const SizedBox.shrink();
    final ks = context.ks;
    final (filled, tint, caption) = switch (grade) {
      PasswordGrade.weak => (1, ks.bad, 'Weak, easy to guess'),
      PasswordGrade.fair => (2, ks.warnTx, 'Fair, add length or symbols'),
      PasswordGrade.strong => (3, ks.ok, 'Strong'),
      PasswordGrade.veryStrong => (4, ks.ok, 'Very strong'),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Row(
            spacing: 4,
            children: [
              for (var i = 0; i < 4; i++)
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: i < filled ? tint : ks.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: const SizedBox(height: 4),
                  ),
                ),
            ],
          ),
          Text(caption, style: KeystoneType.caption(tint)),
        ],
      ),
    );
  }
}
