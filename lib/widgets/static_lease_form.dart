// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_models.dart';
import 'package:keystone/modules/dhcp_dns/dhcp_provider.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/utils/error_words.dart';
import 'package:keystone/utils/os_platform_integration.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/widgets/lease_rules.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _presets = ['12h', '24h', '7d', 'infinite'];
const _notSaved = 'The router didn\'t save that. Nothing was changed.';
const _notRemoved = 'The router didn\'t remove it. Nothing was changed.';

void _buzz(Buzz t) => unawaited(buzz(t));

class StaticLeaseForm extends ConsumerStatefulWidget {
  const StaticLeaseForm({
    super.key,
    this.macAddress,
    this.presetIp,
    this.presetIp6,
    this.presetDuid,
    this.presetName,
    this.device,
    this.allDevices,
    this.editing,
    this.onSaved,
  });

  final String? macAddress;
  final String? presetIp;
  final String? presetIp6;
  final String? presetDuid;
  final String? presetName;
  final Device? device;
  final List<Device>? allDevices;
  final FixedAddress? editing;
  final VoidCallback? onSaved;

  @override
  ConsumerState<StaticLeaseForm> createState() => _LeaseFormState();
}

class _LeaseFormState extends ConsumerState<StaticLeaseForm> {
  final _text = {for (final f in LeaseField.values) f: TextEditingController()};
  final _touched = <LeaseField>{};
  var _problems = <LeaseField, String>{};
  var _submitted = false;
  var _preset = '12h';
  var _ipv6 = false;
  String? _copiedMac;
  FixedAddress? _mapping;
  late final (String, String, String, String, String) _start;

  TextEditingController _c(LeaseField f) => _text[f]!;
  String _v(LeaseField f) => _c(f).text.trim();

  String? get _givenMac {
    final options = [
      widget.macAddress,
      widget.editing?.mac,
      widget.device?.macText,
    ];
    for (final m in options) {
      if (m != null && m.trim().isNotEmpty) return m.trim();
    }
    return null;
  }

  String get _mac => _givenMac ?? _v(LeaseField.mac);

  bool get _editing =>
      _mapping != null ||
      widget.editing != null ||
      (widget.device?.isFixed ?? false);

  (String, String, String, String, String) get _now => (
    leaseMac(_mac),
    _v(LeaseField.name),
    _v(LeaseField.ip),
    _preset,
    _preset == 'custom' ? _v(LeaseField.lease) : _start.$5,
  );

  bool get _edited => _now != _start;

  DhcpNotifier get _leases =>
      ref.read(dhcpProvider(ref.read(activeRouterIdProvider)).notifier);

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      allDevicesProvider(ref.read(activeRouterIdProvider)),
      (_, _) {},
    );
    final device = widget.device;
    final mac = _givenMac ?? '';
    _mapping =
        widget.editing ??
        (mac.isEmpty
            ? null
            : ref
                  .read(dhcpProvider(ref.read(activeRouterIdProvider)))
                  .fixedFor(mac));
    final m = _mapping;

    String first(List<String?> options) =>
        options.firstWhere(
          (o) => o != null && o.isNotEmpty,
          orElse: () => '',
        ) ??
        '';

    final clientName = device == null
        ? null
        : (device.shownName != device.macText
              ? device.shownName
              : (device.hostname ?? device.name ?? device.macText));
    final name = leaseName(first([m?.name, widget.presetName, clientName]));
    final ip = first([
      m != null && m.ip.isNotEmpty && m.ip != 'N/A' ? m.ip : null,
      widget.presetIp != null && isIpv4(widget.presetIp!)
          ? widget.presetIp
          : null,
      device != null && isIpv4(device.ipText) ? device.ipText : null,
    ]);
    final ip6 = first([m?.ip6.trim(), widget.presetIp6?.trim()]);
    final duid = first([m?.duid.trim(), widget.presetDuid?.trim()]);

    var custom = '12h';
    final saved = m?.leasetime.trim() ?? '';
    if (saved.isNotEmpty) {
      final lower = saved.toLowerCase();
      if (_presets.contains(lower)) {
        _preset = lower;
      } else {
        _preset = 'custom';
        custom = saved;
      }
    }

    _c(LeaseField.mac).text = mac.toUpperCase();
    _c(LeaseField.name).text = name;
    _c(LeaseField.ip).text = ip;
    _c(LeaseField.ip6).text = ip6;
    _c(LeaseField.duid).text = duid.toUpperCase();
    _c(LeaseField.lease).text = custom;
    _ipv6 = ip6.isNotEmpty || duid.isNotEmpty;
    _start = (leaseMac(mac), name.trim(), ip.trim(), _preset, custom.trim());

    for (final MapEntry(key: field, value: c) in _text.entries) {
      c.addListener(() {
        if (c.text.isNotEmpty) _touched.add(field);
        _check();
      });
    }
    if (mac.isEmpty) unawaited(_lookAtClipboard());
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _lookAtClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final found = parseMac(data?.text ?? '');
      if (found != null && mounted) setState(() => _copiedMac = found);
    } catch (_) {}
  }

  List<Device> get _known => [
    ...?widget.allDevices,
    ...?ref
        .read(allDevicesProvider(ref.read(activeRouterIdProvider)))
        .valueOrNull
        ?.data
        ?.devices,
  ];

  List<Hint> get _hints => [
    for (final d in _known)
      if (d.macText.isNotEmpty)
        (
          mac: d.macText,
          fixedIp: d.isFixed ? d.ipv4 : null,
          ips: [?d.ipv4],
          name: d.name ?? d.lease?.staticName ?? d.macText,
        ),
  ];

  LeaseInput _input() => LeaseInput(
    mac: _mac,
    name: _v(LeaseField.name),
    ip: _v(LeaseField.ip),
    ip6: _v(LeaseField.ip6),
    duid: _v(LeaseField.duid),
    custom: _preset == 'custom',
    customLease: _v(LeaseField.lease),
    routerIp: ref.read(shownRouterProvider)?.host,
    neighbours: [
      for (final c in _known) (mac: c.macText, ip: c.ipText, name: c.shownName),
    ],
    hints: _hints,
  );

  void _check() {
    _problems = _input().problems();
    if (mounted) setState(() {});
  }

  String? _shown(LeaseField f) {
    final visible = _submitted || _touched.contains(f) || _v(f).isNotEmpty;
    return visible ? _problems[f] : null;
  }

  void _put(LeaseField f, String value) {
    setState(() {
      _touched.add(f);
      _c(f).text = value;
    });
    _check();
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final found = parseMac(data?.text ?? '');
      if (!mounted) return;
      if (found != null) {
        _put(LeaseField.mac, found);
        _buzz(Buzz.tick);
        ksSay(context, 'Pasted $found.');
      } else {
        _buzz(Buzz.heavy);
        ksSay(context, 'What you copied isn\'t a MAC address.');
      }
    } catch (_) {
      if (mounted) ksSay(context, 'Couldn\'t read what you copied.');
    }
  }

  Future<void> _afterPop(
    Future<bool> Function(DhcpNotifier leases) job, {
    required String done,
    required String failed,
    Future<void> Function(BuildContext context)? then,
  }) async {
    final outer = Navigator.of(context).context;
    final leases = _leases;
    final saved = widget.onSaved;
    Navigator.of(context).pop();
    var ok = false;
    try {
      ok = await job(leases);
    } catch (_) {}
    if (!outer.mounted) return;
    _buzz(ok ? Buzz.medium : Buzz.heavy);
    ksSay(outer, ok ? done : failed);
    if (!ok) return;
    saved?.call();
    if (then != null) unawaited(then(outer));
  }

  Future<void> _save() async {
    if (tapTooSoon(
      'lease_form_save',
      window: const Duration(milliseconds: 1200),
    )) {
      ksSay(context, 'Still saving…');
      return;
    }
    _submitted = true;
    _check();
    if (_problems.isNotEmpty) {
      ksSay(context, 'Fix the marked boxes first.');
      return;
    }
    final mac = _mac;
    final name = _v(LeaseField.name);
    final ip = _v(LeaseField.ip);
    final ip6 = _v(LeaseField.ip6);
    final duid = _v(LeaseField.duid);
    final lease = _preset == 'custom' ? _v(LeaseField.lease) : _preset;
    final live = widget.device?.ipText ?? widget.presetIp;
    final moved =
        live != null &&
        live.isNotEmpty &&
        live != 'N/A' &&
        live != ip &&
        (widget.device?.isOn ?? true);
    final controls = ref.read(
      deviceControlsProvider(ref.read(activeRouterIdProvider)).notifier,
    );
    _buzz(Buzz.medium);
    await _afterPop(
      (l) => l.saveLease(
        mac: mac,
        ip: ip,
        name: name,
        ip6: ip6,
        duid: duid,
        leasetime: lease,
      ),
      done: '$name now always gets $ip.',
      failed: _notSaved,
      then: moved
          ? (c) => _offerReconnect(c, controls, mac, name, live, ip)
          : null,
    );
  }

  Future<void> _remove() async {
    final name = _v(LeaseField.name);
    final ip = _v(LeaseField.ip);
    final mac = _mac;
    final sure = await ksConfirm(
      context,
      title: 'Remove the fixed address?',
      body:
          '$name keeps $ip until it next reconnects, then gets whatever '
          'address is free.',
      action: 'Remove',
      danger: true,
    );
    if (!sure || !mounted) return;
    _buzz(Buzz.medium);
    await _afterPop(
      (l) => l.removeLease(mac),
      done: '$name no longer has a fixed address.',
      failed: _notRemoved,
    );
  }

  static Future<void> _offerReconnect(
    BuildContext context,
    DeviceControlsNotifier controls,
    String mac,
    String name,
    String was,
    String now,
  ) async {
    final go = await ksConfirm(
      context,
      title: 'Move $name now?',
      body:
          'It still uses $was. Reconnecting it moves it to $now straight '
          'away. Only this device drops for a moment.',
      action: 'Reconnect',
    );
    if (!go || !context.mounted) return;
    final ok = await controls.refreshLease(mac);
    if (!context.mounted) return;
    ksSay(
      context,
      ok
          ? '$name is reconnecting.'
          : 'Couldn\'t reconnect $name. Turn its Wi-Fi off and on.',
    );
  }

  Future<void> _pickEnd() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 1)),
      firstDate: now.add(const Duration(minutes: 5)),
      lastDate: now.add(const Duration(days: 3650)),
      helpText: 'Pick the end date',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
      helpText: 'Pick the end time',
    );
    if (time == null || !mounted) return;
    final end = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    final lease = leaseFromGap(end.difference(now));
    if (lease == null) {
      ksSay(context, 'Pick a time at least 2 minutes from now.');
      return;
    }
    setState(() => _c(LeaseField.lease).text = lease);
    _check();
  }

  void _setIpv6(bool on) {
    setState(() {
      _ipv6 = on;
      if (!on) {
        _c(LeaseField.ip6).clear();
        _c(LeaseField.duid).clear();
        _touched
          ..remove(LeaseField.ip6)
          ..remove(LeaseField.duid);
      }
    });
    _check();
  }

  String _freeIp(DhcpState dhcp) => suggestFreeIp(
    subnets: dhcp.subnets,
    near:
        widget.presetIp ??
        widget.editing?.ip ??
        widget.device?.ipv4 ??
        _v(LeaseField.ip),
    taken: [
      for (final g in dhcp.given)
        if (g.ip.isNotEmpty) g.ip,
      for (final f in dhcp.fixed)
        if (f.ip.isNotEmpty) f.ip,
      for (final c in _known)
        if (c.ipText != 'N/A') c.ipText,
      for (final h in _hints) ...[
        if (h.fixedIp != null && h.fixedIp!.isNotEmpty) h.fixedIp!,
        ...h.ips,
      ],
    ],
  );

  Future<void> _maybeLeave() async {
    final leave = await ksConfirm(
      context,
      title: 'Leave without saving?',
      body: 'Your changes to this fixed address are lost.',
      action: 'Leave',
      danger: true,
    );
    if (leave && mounted) Navigator.pop(context);
  }

  Widget _icon(String tip, IconData icon, VoidCallback tap) => IconButton(
    tooltip: tip,
    icon: Icon(icon, color: context.ks.mu),
    onPressed: tap,
  );

  @override
  Widget build(BuildContext context) {
    final canSave =
        !_problems.containsKey(LeaseField.mac) &&
        !_problems.containsKey(LeaseField.name) &&
        !_problems.containsKey(LeaseField.ip) &&
        !_problems.containsKey(LeaseField.lease) &&
        (!_editing || _edited);
    final dhcp = ref.watch(dhcpProvider(ref.watch(activeRouterIdProvider)));
    final free = _freeIp(dhcp);
    final display = widget.device?.shownName.trim() ?? '';
    final shownName =
        const {
          '',
          'Unknown',
          'Anonymous Device',
          'Anonymous IPv6 Host',
        }.contains(display)
        ? ''
        : display.replaceAll(RegExp(r'\s+'), '-');
    final ip = _v(LeaseField.ip);
    final net = isIpv4(ip)
        ? dhcp.subnets.where((s) => s.contains(ip)).firstOrNull
        : null;
    final given = _givenMac;

    return PopScope(
      canPop: !_edited,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_maybeLeave());
      },
      child: KsFormPage(
        title: _editing ? 'Fixed address' : 'Give a fixed address',
        subtitle: 'The router always gives this device the same address',
        action: 'Save',
        onAction: canSave ? _save : null,
        children: [
          if (given != null)
            KsRow(title: 'Device', subtitle: given, chevron: false)
          else
            KsField(
              label: 'Device (MAC address)',
              controller: _c(LeaseField.mac),
              hint: 'AA:BB:CC:DD:EE:FF',
              keyboardType: TextInputType.visiblePassword,
              validator: (_) => _shown(LeaseField.mac),
              help: _copiedMac == null
                  ? null
                  : 'You copied $_copiedMac. Tap the paste button.',
              suffix: _icon('Paste', LucideIcons.clipboardPaste, _paste),
            ),
          KsField(
            label: 'Name',
            controller: _c(LeaseField.name),
            hint: shownName.isNotEmpty
                ? shownName
                : 'Host-${free.split('.').last}',
            keyboardType: TextInputType.url,
            validator: (_) => _shown(LeaseField.name),
            help: 'Letters, numbers and dashes',
          ),
          KsField(
            label: 'Address',
            controller: _c(LeaseField.ip),
            hint: free,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (_) => _shown(LeaseField.ip),
            help: net == null
                ? null
                : (net.name == 'lan'
                      ? 'On your home network'
                      : 'On the ${net.name} network'),
          ),
          if (free.isNotEmpty && ip != free)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _put(LeaseField.ip, free),
                child: Text('Use $free, it\'s free'),
              ),
            ),
          KsChoice<String>(
            label: 'Keep it for',
            value: _preset,
            options: const [
              ('12h', '12 hours'),
              ('24h', 'A day'),
              ('7d', 'A week'),
              ('infinite', 'Always'),
              ('custom', 'Something else'),
            ],
            onChanged: (v) {
              setState(() => _preset = v);
              _check();
            },
          ),
          if (_preset == 'custom')
            KsField(
              label: 'How long',
              controller: _c(LeaseField.lease),
              hint: '2h, 30m or 3d',
              validator: (_) => _shown(LeaseField.lease),
              suffix: _icon(
                'Pick a date and time',
                LucideIcons.calendar,
                _pickEnd,
              ),
            ),
          const SizedBox(height: 16),
          KsSwitchRow(
            title: 'Fix its IPv6 address too',
            subtitle: 'Only if the device uses IPv6 at home',
            value: _ipv6,
            onChanged: _setIpv6,
          ),
          if (_ipv6) ...[
            KsField(
              label: 'IPv6 address or host ID',
              controller: _c(LeaseField.ip6),
              hint: '::100',
              validator: (_) => _shown(LeaseField.ip6),
            ),
            KsField(
              label: 'DUID',
              controller: _c(LeaseField.duid),
              hint: '0001000129A1B2C3D4E5F67890AB',
              validator: (_) => _shown(LeaseField.duid),
              help: 'The device\'s DHCPv6 ID. Leave it empty if unsure.',
            ),
          ],
          if (_editing) ...[
            const SizedBox(height: 24),
            KsRow(
              title: 'Remove the fixed address',
              danger: true,
              chevron: false,
              onTap: _remove,
            ),
          ],
        ],
      ),
    );
  }
}
