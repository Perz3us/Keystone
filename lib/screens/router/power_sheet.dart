import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/advanced_reboot/boot_provider.dart';
import 'package:keystone/modules/advanced_reboot/boot_runner.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const _sheetTitle = 'Other firmware or power off';
const _checking = 'Checking what this router can do…';
const _restartOnly =
    'This router can only restart normally. Use Restart router in the menu.';
const _switchBody =
    'The router restarts into %s. It may be an older build with different '
    'Wi-Fi names, passwords or addresses, so you may need to reconnect by '
    'hand.';
const _offHint = 'Turn it back on with its power button or by unplugging it';
const _switchTitle = 'Start the other firmware';
const _start = CrossAxisAlignment.start;
const _tight = MainAxisSize.min;
const _checkPad = EdgeInsets.symmetric(vertical: 16);

Widget _gap(double h) => SizedBox(height: h);

Widget _gapW(double w) => SizedBox(width: w);

({String? label, String? slot}) _otherBoot(BootState state) {
  final target = state.options?.target;
  if (state.options?.canSwitch != true || target == null) {
    return (label: null, slot: null);
  }
  final system = state.facts?.otherOs;
  final words = [
    'Slot $target',
    if (system != null && system.isNotEmpty) system,
  ];
  return (label: words.join(' · '), slot: target);
}

const _offBody =
    'Everything loses the internet until someone turns it back on by hand.';

Future<void> showPowerSheet(BuildContext context) async {
  final hold = ValueNotifier(false);
  try {
    await ksSheet<void>(context, (_) => _PowerSheetBody(hold), hold: hold);
  } finally {
    hold.dispose();
  }
}

class _PowerSheetBody extends ConsumerWidget {
  const _PowerSheetBody(this.hold);

  final ValueNotifier<bool> hold;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final provider = bootOptionsProvider(ref.watch(activeRouterIdProvider));
    final state = ref.watch(provider);
    hold.value = state.run.dispatching;
    final control = ref.read(provider.notifier);
    final other = _otherBoot(state);
    final run = state.run;
    String? status;
    if (!run.idle) {
      status = run.failed
          ? "That didn't work: ${run.reason ?? run.message}"
          : run.message;
    }
    return PowerOptionsView(
      checking: state.detecting,
      otherFirmware: other.label,
      canPowerOff: state.options?.powerOff ?? false,
      busy: run.busy,
      status: status,
      onOtherFirmware: () =>
          control.run(BootAction.otherFirmware, target: other.slot),
      onPowerOff: () => control.run(BootAction.powerOff),
    );
  }
}

class PowerOptionsView extends StatelessWidget {
  const PowerOptionsView({
    super.key,
    required this.checking,
    this.otherFirmware,
    this.canPowerOff = false,
    this.busy = false,
    this.status,
    this.onOtherFirmware,
    this.onPowerOff,
  });

  final bool checking;
  final String? otherFirmware;
  final bool canPowerOff;
  final bool busy;
  final String? status;
  final void Function()? onOtherFirmware;
  final void Function()? onPowerOff;

  Widget _option(
    BuildContext c, {
    required String title,
    required String subtitle,
    required String askTitle,
    required String askBody,
    required String go,
    required void Function()? run,
    bool danger = false,
  }) {
    Future<void> ask() async {
      final yes = await ksConfirm(
        c,
        title: askTitle,
        body: askBody,
        action: go,
        danger: true,
      );
      if (yes) run?.call();
    }

    return KsRow(
      title: title,
      subtitle: subtitle,
      danger: danger,
      onTap: busy ? null : ask,
    );
  }

  Widget _spinner(double size) => SizedBox.square(
    dimension: size,
    child: const CircularProgressIndicator(strokeWidth: 2),
  );

  Widget _options(BuildContext c) {
    final other = otherFirmware;
    if (other == null && !canPowerOff) return const KsNote(_restartOnly);
    return Column(
      children: [
        if (other != null)
          _option(
            c,
            title: _switchTitle,
            subtitle: other,
            askTitle: '$_switchTitle?',
            askBody: _switchBody.replaceFirst('%s', other),
            go: 'Restart',
            run: onOtherFirmware,
          ),
        if (canPowerOff)
          _option(
            c,
            title: 'Power off',
            subtitle: _offHint,
            askTitle: 'Power off the router?',
            askBody: _offBody,
            go: 'Power off',
            run: onPowerOff,
            danger: true,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext c) {
    final ks = c.ks;
    final line = status;
    final head = checking
        ? Padding(
            padding: _checkPad,
            child: Row(
              children: [
                _spinner(18),
                _gapW(12),
                Text(_checking, style: KeystoneType.body(ks.mu)),
              ],
            ),
          )
        : _options(c);
    return Column(
      mainAxisSize: _tight,
      crossAxisAlignment: _start,
      children: [
        Text(_sheetTitle, style: KeystoneType.sheetTitle(ks.tx)),
        _gap(8),
        head,
        if (line != null) ...[
          _gap(12),
          Row(
            children: [
              if (busy) ...[_spinner(16), _gapW(10)],
              Expanded(
                child: Text(line, style: KeystoneType.secondary(ks.tx2)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
