import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

export 'package:keystone/screens/wifi/wifi_source.dart'
    show radioLine, securityWord;

enum WifiNetworkAction { share, remove }

class WifiNetworkRow {
  const WifiNetworkRow({
    required this.id,
    required this.name,
    required this.line,
    required this.enabled,
    this.devices = 0,
  });

  final String id;
  final String name;
  final String line;
  final bool enabled;
  final int devices;
}

class WifiRadioRow {
  const WifiRadioRow({
    required this.id,
    required this.label,
    required this.line,
  });

  final String id;
  final String label;
  final String line;
}

class WifiSettingsView extends StatelessWidget {
  const WifiSettingsView({
    super.key,
    this.networks = const [],
    this.radios = const [],
    this.canEdit = true,
    this.loading = false,
    this.failed = false,
    this.note,
    this.banner,
    this.pending = const {},
    this.onNetwork,
    this.onToggle,
    this.onAction,
    this.onAddNetwork,
    this.onRadio,
    this.onAccess,
    this.onGuest,
    this.onRefresh,
    this.onTryAgain,
  });

  final List<WifiNetworkRow> networks;
  final List<WifiRadioRow> radios;
  final bool canEdit;
  final bool loading;
  final bool failed;
  final String? note;
  final Widget? banner;
  final Set<String> pending;
  final ValueChanged<WifiNetworkRow>? onNetwork;
  final void Function(WifiNetworkRow row, bool on)? onToggle;
  final void Function(WifiNetworkRow row, WifiNetworkAction action)? onAction;
  final VoidCallback? onAddNetwork;
  final ValueChanged<WifiRadioRow>? onRadio;
  final VoidCallback? onAccess;
  final VoidCallback? onGuest;
  final Future<void> Function()? onRefresh;
  final VoidCallback? onTryAgain;

  @override
  Widget build(final BuildContext context) {
    final ks = context.ks;
    return KsPage(
      title: 'Wi-Fi settings',
      back: 'Wi-Fi',
      subtitle: 'Each network, the radios behind them, and who may join.',
      onRefresh: onRefresh,
      children: [
        if (note != null) Text(note!, style: KeystoneType.caption(ks.mu)),
        if (!canEdit)
          const KsNote(
            'This sign-in can only look. Sign in as root to change things.',
          ),
        ?banner,
        if (loading && networks.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              'Reading the Wi-Fi settings…',
              style: KeystoneType.body(ks.mu),
            ),
          ),
        if (failed && networks.isEmpty)
          KsNote(
            "Couldn't read the Wi-Fi settings.",
            action: 'Try again',
            onAction: onTryAgain,
          ),
        const KsSection('Networks'),
        for (final row in networks)
          KsRow(
            title: row.name,
            subtitle: row.line,
            chevron: false,
            onTap: onNetwork == null ? null : () => onNetwork!(row),
            trailing: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (pending.contains(row.id))
                  const Busy()
                else
                  Switch(
                    value: row.enabled,
                    onChanged: canEdit && onToggle != null
                        ? (on) => onToggle!(row, on)
                        : null,
                  ),
                PopupMenuButton<WifiNetworkAction>(
                  tooltip: 'Options for ${row.name}',
                  onSelected: (a) => onAction?.call(row, a),
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: WifiNetworkAction.share,
                      child: Text('Share'),
                    ),
                    if (canEdit)
                      PopupMenuItem(
                        value: WifiNetworkAction.remove,
                        child: Text('Remove', style: TextStyle(color: ks.bad)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (radios.isNotEmpty)
          KsRow(
            title: 'Add a network',
            subtitle: 'Another name, for example for smart-home devices',
            onTap: onAddNetwork,
          ),
        const KsSection('Radios'),
        for (final row in radios)
          KsRow(
            title: row.label,
            subtitle: row.line,
            onTap: onRadio == null ? null : () => onRadio!(row),
          ),
        const KsSection('Who can join'),
        KsRow(
          title: 'Allow or block devices',
          subtitle: 'A list of devices that may, or may not, join',
          onTap: onAccess,
        ),
        KsRow(
          title: 'Guest network settings',
          subtitle: 'Its name, password, and what guests can reach',
          onTap: onGuest,
        ),
      ],
    );
  }
}
