// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/screens/devices/rate_cap.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/utils/self_device_guard.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

class _Speed {
  _Speed(double value, this.unit)
    : box = TextEditingController(text: value > 0 ? _plain(value) : '');

  _Speed.fresh(String text)
    : box = TextEditingController(text: text),
      unit = 'Mbps';

  final TextEditingController box;
  String unit;

  double get value => double.tryParse(box.text.trim()) ?? 0;

  void flip() => unit = unit == 'Mbps' ? 'Kbps' : 'Mbps';

  static String _plain(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

class RateCapSheet extends ConsumerStatefulWidget {
  const RateCapSheet({
    super.key,
    required this.device,
    this.current,
    this.routerId,
  });

  final Device device;
  final RateCap? current;
  final String? routerId;

  static Future<bool?> show(
    BuildContext context, {
    required Device device,
    RateCap? current,
    String? routerId,
  }) => ksSheet<bool>(
    context,
    (_) => RateCapSheet(device: device, current: current, routerId: routerId),
  );

  @override
  ConsumerState<RateCapSheet> createState() => _LimitSheetState();
}

class _LimitSheetState extends ConsumerState<RateCapSheet> {
  late final _Speed _down;
  late final _Speed _up;
  late final bool _limited;
  var _saving = false;
  String? _error;

  String get _name => widget.device.shownName;

  DeviceControlsNotifier get _controls => ref.read(
    deviceControlsProvider(
      widget.routerId ?? ref.read(activeRouterIdProvider),
    ).notifier,
  );

  @override
  void initState() {
    super.initState();
    final now =
        widget.current ??
        ref
            .read(
              deviceControlsProvider(
                widget.routerId ?? ref.read(activeRouterIdProvider),
              ),
            )
            .limitOf(widget.device.macText);
    _limited = now != null && now.throttles;
    if (_limited) {
      _down = _Speed(now!.downAmount, now.downUnit);
      _up = _Speed(now.upAmount, now.upUnit);
    } else {
      _down = _Speed.fresh('10');
      _up = _Speed.fresh('2');
    }
  }

  @override
  void dispose() {
    _down.box.dispose();
    _up.box.dispose();
    super.dispose();
  }

  Future<void> _finish(Future<bool> job, String done, String failed) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await job;
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      setState(() => _error = failed);
      return;
    }
    ksSay(context, done);
    Navigator.of(context).pop(true);
  }

  Future<void> _save() async {
    if (_down.value <= 0 && _up.value <= 0) {
      setState(() => _error = 'Set a download or upload speed.');
      return;
    }
    final c = widget.device;
    final mac = c.macText;
    if (await isThisPhone(mac: mac)) {
      if (!mounted) return;
      final go = await ksConfirm(
        context,
        title: 'This is your phone',
        body: 'Limiting it also slows Keystone\'s connection to the router.',
        action: 'Limit anyway',
      );
      if (!go) return;
    }
    if (!mounted) return;
    final limit = RateCap(
      mac: mac,
      ipAddress: c.ipText,
      v6Addresses: c.ipv6,
      downAmount: _down.value,
      downUnit: _down.unit,
      upAmount: _up.value,
      upUnit: _up.unit,
      enabled: true,
      hostname: _name,
      updatedAt: DateTime.now(),
    );
    await _finish(
      _controls.setLimit(limit),
      '$_name is limited now.',
      'The router didn\'t save that. Try again.',
    );
  }

  Future<void> _remove() => _finish(
    _controls.clearLimit(widget.device.macText),
    '$_name has full speed again.',
    'The router didn\'t remove it. Try again.',
  );

  Widget _field(String label, _Speed s) => KsField(
    label: label,
    controller: s.box,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    hint: 'No limit',
    onChanged: (_) => setState(() => _error = null),
    suffix: TextButton(onPressed: () => setState(s.flip), child: Text(s.unit)),
  );

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Limit $_name', style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 4),
        Text(
          'Keeps this device from slowing the others. Leave a box empty '
          'for no limit. Tap the unit to change it.',
          style: KeystoneType.secondary(ks.mu),
        ),
        _field('Download', _down),
        _field('Upload', _up),
        if (_error != null) KsBanner(_error!, bad: true),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Limit speed'),
        ),
        if (_limited)
          TextButton(
            onPressed: _saving ? null : _remove,
            child: Text('Remove the limit', style: KeystoneType.body(ks.bad)),
          ),
      ],
    );
  }
}
