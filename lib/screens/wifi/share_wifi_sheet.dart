import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/wifi/wifi_info.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _app = MethodChannel('com.perz3us.keystone/app_lifecycle');

String wifiText(WifiNet n) =>
    n.open ? 'Wi-Fi: ${n.ssid}' : 'Wi-Fi: ${n.ssid}\nPassword: ${n.key ?? ''}';

Future<void> sendWifi(BuildContext context, WifiNet n) async {
  try {
    await _app.invokeMethod<void>('shareText', wifiText(n));
  } on Object {
    await Clipboard.setData(ClipboardData(text: wifiText(n)));
    if (context.mounted) ksSay(context, 'Copied the Wi-Fi details.');
  }
}

Future<void> showShareWifi(
  BuildContext context, {
  required WifiNet home,
  WifiNet? guest,
}) {
  final on = [
    for (final n in [home, ?guest])
      if (n.enabled) n,
  ];
  return ksSheet<void>(
    context,
    (_) => _ShareSheet(nets: on.isEmpty ? [home] : on),
  );
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({required this.nets});

  final List<WifiNet> nets;

  @override
  State<_ShareSheet> createState() => _ShareState();
}

class _ShareState extends State<_ShareSheet> {
  var _at = 0;

  @override
  Widget build(final BuildContext context) {
    final ks = context.ks;
    final nets = widget.nets;
    final net = nets[_at];
    return ListView(
      shrinkWrap: true,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Share Wi-Fi', style: KeystoneType.sheetTitle(ks.tx)),
            ),
            IconButton.filledTonal(
              tooltip: 'Close',
              onPressed: Navigator.of(context).maybePop,
              style: IconButton.styleFrom(backgroundColor: ks.tint),
              icon: Icon(LucideIcons.x, size: 20, color: ks.tx),
            ),
          ],
        ),
        if (nets.length > 1) ...[
          gap(12),
          KsSegmented<int>(
            label: 'Network',
            showLabel: false,
            value: _at,
            options: [for (final (i, n) in nets.indexed) (i, n.ssid)],
            onChanged: (i) => setState(() => _at = i),
          ),
        ],
        gap(16),
        Semantics(
          label: 'QR code to join ${net.ssid}',
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: ks.line),
                borderRadius: BorderRadius.circular(16),
              ),
              child: QrImageView(data: wifiQrPayload(net), size: 168),
            ),
          ),
        ),
        gap(12),
        Text.rich(
          TextSpan(
            text: 'Point a phone camera at the code to join ',
            children: [
              TextSpan(
                text: net.ssid,
                style: KeystoneType.secondary(
                  ks.tx,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          textAlign: TextAlign.center,
          style: KeystoneType.secondary(ks.mu),
        ),
        if (!net.open) ...[gap(16), WifiKeyField(net.key ?? '', reveal: true)],
        gap(16),
        FilledButton.icon(
          onPressed: () => sendWifi(context, net),
          style: FilledButton.styleFrom(
            backgroundColor: ks.tx,
            foregroundColor: ks.bg,
            minimumSize: const Size(double.infinity, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: const Icon(LucideIcons.share, size: 20),
          label: const Text('Send to someone'),
        ),
      ],
    );
  }
}

class WifiKeyField extends StatelessWidget {
  const WifiKeyField(
    this.secret, {
    super.key,
    required this.reveal,
    this.onReveal,
    this.onTap,
  });

  final String? secret;
  final bool reveal;
  final VoidCallback? onReveal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Material(
      color: ks.tint,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  reveal && secret != null ? secret! : '••••••••••',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  semanticsLabel: reveal && secret != null
                      ? null
                      : 'Password hidden',
                  style: KeystoneType.address(ks.tx2).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (onReveal != null && secret != null)
                IconButton(
                  tooltip: reveal ? 'Hide password' : 'Show password',
                  onPressed: onReveal,
                  icon: Icon(eye(reveal), size: 20, color: ks.tx2),
                ),
              if (secret case final s?)
                IconButton(
                  tooltip: 'Copy password',
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: s));
                    if (context.mounted) ksSay(context, 'Password copied.');
                  },
                  icon: Icon(LucideIcons.copy, size: 18, color: ks.tx2),
                )
              else
                const SizedBox(height: 48),
            ],
          ),
        ),
      ),
    );
  }
}
