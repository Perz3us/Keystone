import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/wifi/share_wifi_sheet.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:keystone/screens/wifi/wifi_info.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class WifiView extends StatefulWidget {
  const WifiView({
    super.key,
    required this.routerName,
    this.home,
    this.bands = const [],
    this.guest,
    this.loading = false,
    this.failed = false,
    this.canEdit = true,
    this.note,
    this.pending = const {},
    this.onRouterMenu,
    this.onSettings,
    this.onEditName,
    this.onEditPassword,
    this.onBand,
    this.onSetUpGuest,
    this.onShare,
    this.onMoreOptions,
    this.onRefresh,
    this.onTryAgain,
  });

  final String routerName;
  final WifiNet? home;
  final List<WifiBand> bands;
  final WifiNet? guest;
  final bool loading;
  final bool failed;
  final bool canEdit;
  final String? note;
  final Set<String> pending;
  final VoidCallback? onRouterMenu;
  final VoidCallback? onSettings;
  final VoidCallback? onEditName;
  final VoidCallback? onEditPassword;
  final void Function(WifiBand band, bool on)? onBand;
  final VoidCallback? onSetUpGuest;
  final VoidCallback? onShare;
  final VoidCallback? onMoreOptions;
  final Future<void> Function()? onRefresh;
  final VoidCallback? onTryAgain;

  @override
  State<WifiView> createState() => _WifiViewState();
}

class _WifiViewState extends State<WifiView> {
  bool _reveal = false;

  @override
  Widget build(final BuildContext context) {
    final ks = context.ks;
    final w = widget;
    final side = math.max(20.0, (MediaQuery.sizeOf(context).width - 600) / 2);
    final home = w.home;
    final guest = w.guest;
    final list = ListView(
      physics: alwaysScroll,
      padding: EdgeInsets.fromLTRB(side, 8, side, 24),
      children: [
        _topBar(ks),
        gap(8),
        Text('Wi-Fi', style: KeystoneType.headline(ks.tx)),
        if (w.note != null) ...[
          gap(4),
          Text(w.note!, style: KeystoneType.caption(ks.mu)),
        ],
        gap(16),
        if (home == null)
          ..._empty(ks)
        else ...[
          _homeCard(ks, home),
          if (w.bands.isNotEmpty) ...[
            _label(ks, 'Bands'),
            _card(ks, [
              for (final band in w.bands)
                _switchRow(
                  ks,
                  band.label,
                  bandLine(band.label, band.devices),
                  band.on,
                  busy: w.pending.contains(band.radio),
                  onChanged: w.canEdit && w.onBand != null
                      ? (on) => w.onBand!(band, on)
                      : null,
                ),
            ]),
          ],
          gap(12),
          _card(ks, [
            if (guest != null)
              _linkRow(
                ks,
                'Guest Wi-Fi',
                "Internet only, can't see your devices",
                w.onSetUpGuest,
                value: guest.enabled ? 'On' : 'Off',
              )
            else
              _linkRow(
                ks,
                'Set up guest Wi-Fi',
                "Internet only, can't see your devices",
                w.onSetUpGuest,
              ),
            _linkRow(
              ks,
              'More options',
              'Channels, every network, who can join',
              w.onMoreOptions,
            ),
          ]),
        ],
        if (home == null) ...[
          gap(8),
          _card(ks, [
            _linkRow(
              ks,
              'More options',
              'Channels, every network, who can join',
              w.onMoreOptions,
            ),
          ]),
        ],
      ],
    );
    return SafeArea(
      bottom: false,
      child: w.onRefresh == null
          ? list
          : RefreshIndicator(onRefresh: w.onRefresh!, child: list),
    );
  }

  Widget _label(KeystoneColors ks, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
    child: Text(
      text,
      style: KeystoneType.caption(
        ks.mu,
      ).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
    ),
  );

  Widget _card(KeystoneColors ks, List<Widget> rows, {EdgeInsets? padding}) =>
      Container(
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: ks.node,
          border: Border.all(color: ks.line),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (n, r) in rows.indexed) ...[
              if (n > 0) Divider(height: 1, color: ks.line),
              r,
            ],
          ],
        ),
      );

  Widget _lines(KeystoneColors ks, String title, String line) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: KeystoneType.body(ks.tx)),
      Text(line, style: KeystoneType.caption(ks.mu)),
    ],
  );

  Widget _switchRow(
    KeystoneColors ks,
    String title,
    String line,
    bool value, {
    bool busy = false,
    ValueChanged<bool>? onChanged,
  }) => MergeSemantics(
    child: InkWell(
      onTap: busy || onChanged == null ? null : () => onChanged(!value),
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(child: _lines(ks, title, line)),
            if (busy)
              const Padding(padding: EdgeInsets.all(12), child: Busy())
            else
              Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    ),
  );

  Widget _linkRow(
    KeystoneColors ks,
    String title,
    String line,
    VoidCallback? onTap, {
    String? value,
  }) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: _lines(ks, title, line)),
          if (value != null) Text(value, style: KeystoneType.secondary(ks.mu)),
          Icon(LucideIcons.chevronRight, size: 20, color: ks.mu),
        ],
      ),
    ),
  );

  Widget _homeCard(KeystoneColors ks, WifiNet home) {
    final w = widget;
    final key = home.key;
    final qr = Semantics(
      button: true,
      label: _reveal ? 'QR code to join ${home.ssid}' : 'Show the QR code',
      child: GestureDetector(
        onTap: _reveal ? w.onShare : () => setState(() => _reveal = true),
        child: Container(
          width: 84,
          height: 84,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: ks.line),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ImageFiltered(
                enabled: !_reveal,
                imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: QrImageView(
                  data: wifiQrPayload(home),
                  padding: EdgeInsets.zero,
                ),
              ),
              if (!_reveal)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.eye,
                      size: 18,
                      color: Color(0xFF151B24),
                    ),
                    Text(
                      'Show',
                      style: KeystoneType.caption(const Color(0xFF151B24)),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    return _card(ks, padding: const EdgeInsets.all(12), [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (home.open || key != null) ...[qr, const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Home network',
                            style: KeystoneType.caption(ks.mu),
                          ),
                        ),
                        if (w.canEdit && w.onEditName != null)
                          TextButton(
                            onPressed: w.onEditName,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              'Edit',
                              style: KeystoneType.secondary(ks.ac),
                            ),
                          ),
                      ],
                    ),
                    Text(
                      home.ssid,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KeystoneType.sheetTitle(ks.tx),
                    ),
                    if (!home.open) ...[
                      gap(8),
                      WifiKeyField(
                        key,
                        reveal: _reveal,
                        onReveal: () => setState(() => _reveal = !_reveal),
                        onTap: w.canEdit ? w.onEditPassword : null,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          gap(12),
          FilledButton.icon(
            onPressed: w.onShare,
            style: FilledButton.styleFrom(
              backgroundColor: ks.tx,
              foregroundColor: ks.bg,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(LucideIcons.share, size: 20),
            label: const Text('Send Wi-Fi details'),
          ),
        ],
      ),
    ]);
  }

  List<Widget> _empty(KeystoneColors ks) {
    if (widget.loading) {
      return [
        gap(24),
        Text('Reading the Wi-Fi settings…', style: KeystoneType.body(ks.mu)),
      ];
    }
    if (widget.failed) {
      return [
        KsNote(
          "Couldn't read the Wi-Fi settings.",
          action: 'Try again',
          onAction: widget.onTryAgain,
        ),
      ];
    }
    return const [KsNote("This router doesn't have a Wi-Fi network set up.")];
  }

  Widget _topBar(KeystoneColors ks) => Row(
    children: [
      Expanded(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: widget.onRouterMenu,
            iconAlignment: IconAlignment.end,
            icon: Icon(LucideIcons.chevronDown, size: 20, color: ks.mu),
            label: Text(
              widget.routerName,
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: KeystoneType.bodyStrong(ks.tx).copyWith(fontSize: 17),
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: 'Settings',
        onPressed: widget.onSettings,
        icon: Icon(LucideIcons.settings, color: ks.mu, size: 22),
      ),
    ],
  );
}

Future<bool> askTurnOff(
  BuildContext context, {
  required String title,
  required String body,
}) async {
  final ks = context.ks;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: ks.sheet,
      title: Text(title, style: KeystoneType.sheetTitle(ks.tx)),
      content: Text(body, style: KeystoneType.body(ks.tx2)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: Text('Keep on', style: KeystoneType.body(ks.tx)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text('Turn off', style: KeystoneType.body(ks.bad)),
        ),
      ],
    ),
  );
  return ok == true;
}
