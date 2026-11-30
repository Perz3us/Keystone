// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/devices/device_access.dart';
import 'package:keystone/modules/parental_controls/parental_provider.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const _forHours = <(int, String)>[
  (0, 'Always'),
  (1, '1 hour'),
  (2, '2 hours'),
  (8, '8 hours'),
  (24, 'A day'),
  (-1, 'Until…'),
];

String _timeLeft(DateTime until) {
  final d = until.difference(DateTime.now());
  if (d.isNegative) return 'now';
  if (d.inHours >= 24) return '${d.inDays}d ${d.inHours % 24}h';
  if (d.inHours >= 1) return '${d.inHours}h ${d.inMinutes % 60}m';
  return '${d.inMinutes}m';
}

String _describe(DeviceAccess p, bool off) {
  if (off) {
    final end = p.endsAt;
    if (end == null) return 'Off the internet until you turn it back on.';
    if (p.lapsed) return 'The block has ended.';
    return 'Off the internet. Back on in ${_timeLeft(end)}.';
  }
  return switch (p.level) {
    CutLevel.v4Only => 'IPv4 internet is off. IPv6 still works.',
    CutLevel.v6Only => 'IPv6 internet is off. IPv4 still works.',
    _ => 'On the internet. It can still reach devices at home either way.',
  };
}

class DeviceNetworkAccessCard extends ConsumerStatefulWidget {
  const DeviceNetworkAccessCard({super.key, required this.device, this.ap});

  final Device device;
  final String? ap;

  static Future<void> present(
    BuildContext context, {
    required Device device,
    String? ap,
  }) => ksSheet<void>(
    context,
    (_) => DeviceNetworkAccessCard(device: device, ap: ap),
  );

  @override
  ConsumerState<DeviceNetworkAccessCard> createState() => _AccessSheetState();
}

class _AccessSheetState extends ConsumerState<DeviceNetworkAccessCard> {
  var _busy = false;

  Device get _c => widget.device;

  late final String? _router = ref.read(activeRouterIdProvider);

  DeviceControlsNotifier get _controls =>
      ref.read(deviceControlsProvider(_router).notifier);

  @override
  void initState() {
    super.initState();
    unawaited(_controls.loadPolicy(_c.macText));
  }

  Future<bool> _okToCut(String what) => confirmNotThisPhone(
    context,
    mac: _c.macText,
    ip: _c.ipText,
    hostname: _c.shownName,
  );

  Future<void> _set(DeviceAccess policy) async {
    if (_busy) return;
    final cutting = policy.blocked;
    if (!cutting && parentalHolds(ref, _c.macText)) {
      ksSay(context, heldText);
      return;
    }
    final controls = _controls;
    setState(() => _busy = true);
    try {
      final ok = await controls.setPolicy(policy);
      if (!mounted) return;
      ksSay(
        context,
        !ok
            ? 'The router didn\'t change that. Nothing was changed.'
            : '${_c.shownName} is ${cutting ? 'off' : 'back on'} the internet.',
      );
    } catch (_) {
      if (mounted) ksSay(context, 'Couldn\'t reach the router. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setUntil(DeviceAccess policy) async {
    final now = DateTime.now();
    final from = now.add(const Duration(hours: 1));
    final day = await showDatePicker(
      context: context,
      initialDate: from,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(from),
    );
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (at.isBefore(now)) {
      ksSay(context, 'Pick a time later than now.');
      return;
    }
    await _set(policy.endingAt(at));
  }

  Future<void> _forHoursOf(DeviceAccess p, int h) => h == -1
      ? _setUntil(p)
      : _set(p.endingAt(DateTime.now().add(Duration(hours: h))));

  ValueChanged<bool>? _toggle(
    String what,
    bool Function(bool on) asksFirst,
    DeviceAccess Function(bool on) next,
  ) {
    if (_busy) return null;
    return (on) async {
      if (asksFirst(on) && !await _okToCut(what)) return;
      await _set(next(on));
    };
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final mac = _c.macText;
    final p = ref
        .watch(deviceControlsProvider(_router))
        .policyFor(mac, listedPaused: _c.paused == true);
    final ipv6 = ref.watch(reviewerProvider);
    final held = ref.watch(parentalHeldProvider(_router));
    final off = p.blocked || held.contains(checkedMac(mac));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Internet for ${_c.shownName}',
          style: KeystoneType.sheetTitle(ks.tx),
        ),
        const SizedBox(height: 4),
        Text(
          _describe(p, off),
          style: KeystoneType.secondary(off ? ks.warnTx : ks.mu),
        ),
        if (widget.ap case final ap?)
          KsNote(
            'It joins through $ap, so '
            'this router does the blocking.',
          ),
        const SizedBox(height: 8),
        KsSwitchRow(
          title: 'Internet',
          value: p.effective.net,
          busy: _busy,
          onChanged: _toggle(
            'Block Internet Access',
            (on) => !on,
            (on) => on ? DeviceAccess.open(mac) : DeviceAccess.denied(mac),
          ),
        ),
        if (ipv6 && p.effective.net) ...[
          KsSwitchRow(
            title: 'IPv4 internet',
            value: p.effective.v4,
            onChanged: _toggle(
              'Block IPv4 Internet',
              (on) => !on && !p.v6On,
              (on) => p.setting(v4: on),
            ),
          ),
          KsSwitchRow(
            title: 'IPv6 internet',
            value: p.effective.v6,
            onChanged: _toggle(
              'Block IPv6 Internet',
              (on) => !on && !p.v4On,
              (on) => p.setting(v6: on),
            ),
          ),
        ],
        if (off) ...[
          const KsSection('Keep it off for'),
          KsChips<int>(
            options: _forHours,
            selected: p.endsAt == null ? 0 : -2,
            onSelected: (h) =>
                h == 0 ? _set(p.endingAt(null)) : _forHoursOf(p, h),
          ),
        ] else ...[
          const KsSection('Pause it for'),
          KsChips<int>(
            options: _forHours.skip(1).toList(),
            selected: -2,
            onSelected: (h) async {
              if (!await _okToCut('Block Internet Access')) return;
              await _forHoursOf(DeviceAccess.denied(mac), h);
            },
          ),
        ],
      ],
    );
  }
}
