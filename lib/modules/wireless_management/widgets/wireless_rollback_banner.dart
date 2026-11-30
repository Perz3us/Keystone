import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';

final class WirelessRollbackBanner extends ConsumerWidget {
  const WirelessRollbackBanner({super.key, this.canEdit = true});

  final bool canEdit;

  @override
  Widget build(final BuildContext context, final WidgetRef ref) {
    final router = ref.watch(activeRouterIdProvider);
    final apply = ref.watch(wifiApplyProvider(router));
    if (!apply.pending) return const SizedBox.shrink();
    final ks = context.ks;
    final control = ref.read(wifiApplyProvider(router).notifier);
    Widget line(String text, TextStyle style) => SizedBox(
      width: double.infinity,
      child: Text(text, style: style),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: ks.node,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(Radius.circular(18)),
            side: BorderSide(color: ks.line),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Wrap(
            runSpacing: 6,
            children: [
              line(
                'Keep the change to ${apply.what}?',
                KeystoneType.bodyStrong(ks.tx),
              ),
              line(
                'Check everything still works, then keep it. Undo puts the '
                'old settings back.',
                KeystoneType.secondary(ks.mu),
              ),
              line('${apply.secondsLeft} s left', KeystoneType.caption(ks.mu)),
              gap(8),
              TextButton(onPressed: control.undo, child: const Text('Undo')),
              if (apply.reachable && canEdit)
                FilledButton(
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final kept = await control.keep();
                    say(
                      messenger,
                      kept ? 'Kept.' : "The router didn't get that. Try again.",
                    );
                  },
                  child: const Text('Keep it'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
