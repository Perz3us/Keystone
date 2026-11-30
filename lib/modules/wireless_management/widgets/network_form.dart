import 'dart:convert';

import 'package:keystone/core/access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/write/safe_apply.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/wireless_management/screens/wifi_access_control_screen.dart';
import 'package:keystone/modules/wireless_management/widgets/wireless_rollback_banner.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

enum NetworkFormMode { edit, add, guest }

const _downgradeTitle = 'Security Downgrade Warning';
const _selfTitle = 'Self-Disconnection Warning';
const _failEdit = "Couldn't save the Wi-Fi network.";
const _failAdd = "Couldn't add the Wi-Fi network.";
const _failGuest = "Couldn't set up the guest network.";

const _secOptions = <(String, String)>[
  ('sae-mixed', 'WPA2 and WPA3 (recommended)'),
  ('sae', 'WPA3 only, the strongest'),
  ('psk2', 'WPA2 only, for older devices'),
  ('psk', 'WPA, very old devices only'),
  ('owe', 'Open, but encrypted (no password)'),
  ('none', 'Open, no password'),
];

const _cipherOptions = <(String, String)>[
  ('auto', 'Let the router choose'),
  ('ccmp', 'AES (recommended)'),
  ('gcmp256', 'GCMP-256, for Wi-Fi 6 devices'),
  ('tkip', 'TKIP, old and weak'),
];

const _pmfOptions = <(int, String)>[
  (0, 'Off, for very old devices'),
  (1, 'When the device can (recommended)'),
  (2, 'Always, needed for WPA3'),
];

const _v6Options = <(String, String)>[
  ('server', 'The router gives them out'),
  ('relay', 'Passed on from the provider'),
  ('disabled', 'Off'),
];

const _joinOptions = <(MacFilter, String)>[
  (MacFilter.disable, 'Anyone with the password'),
  (MacFilter.allow, 'Only the devices listed'),
  (MacFilter.deny, 'Everyone except the devices listed'),
];

int securityRank(Security s) => switch (s) {
  Security.wpa3 => 5,
  Security.wpa23 => 4,
  Security.wpa2 => 3,
  Security.wpa => 2,
  Security.owe => 1,
  Security.open => 0,
  _ => -1,
};

String networkLabel(String name, {bool guest = false}) {
  if (guest) {
    return switch (name) {
      'guest' => 'Its own guest network (recommended)',
      'lan' => 'Your home network',
      'wan' => 'The internet port',
      _ => name,
    };
  }
  return switch (name) {
    'lan' => 'Home network',
    'guest' => 'Guest network',
    'wan' => 'Internet port',
    _ => name,
  };
}

bool _validIp(String text) {
  final p = text.trim().split('.');
  if (p.length != 4) return false;
  return p.every((s) {
    final n = int.tryParse(s);
    return n != null && n >= 0 && n <= 255 && s == '$n';
  });
}

int _ipInt(String text) =>
    text.trim().split('.').fold(0, (a, s) => (a << 8) | int.parse(s));

class NetworkForm extends ConsumerStatefulWidget {
  const NetworkForm({
    super.key,
    required this.mode,
    this.networkId,
    this.radio,
  });

  final NetworkFormMode mode;
  final String? networkId;
  final String? radio;

  @override
  ConsumerState<NetworkForm> createState() => _NetworkFormState();
}

class _NetworkFormState extends ConsumerState<NetworkForm> {
  final _form = GlobalKey<FormState>();
  final _ssid = TextEditingController();
  final _key = TextEditingController();
  final _address = TextEditingController(text: '192.168.2.1');
  final _domain = TextEditingController();
  final _dtim = TextEditingController();
  final _gtk = TextEditingController();
  final _idle = TextEditingController();
  final _listen = TextEditingController();
  final _macs = TextEditingController();
  final _start = TextEditingController();
  final _limit = TextEditingController();
  final _lease = TextEditingController();
  final _dns = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  bool _show = false;
  bool _advanced = false;
  bool _understood = false;
  String? _radio;
  String _security = 'sae-mixed';
  String _cipher = 'auto';
  int _pmf = 1;
  String _network = 'lan';
  List<String> _networks = const ['lan', 'wan', 'guest'];
  bool _isolate = false;
  bool _hidden = false;
  bool _ft = false;
  bool _ftOverDs = false;
  bool _ftLocal = false;
  bool _rrm = false;
  bool _bss = false;
  bool _wmm = true;
  bool _lowAck = true;
  bool _m2u = false;
  bool _wds = false;
  MacFilter _filter = MacFilter.disable;
  String _ra = 'server';
  String _v6 = 'server';
  UciSection? _dhcp;
  DhcpSettings? _dhcpOriginal;
  bool _failed = false;
  (String, String)? _lan;
  String _origKey = '';
  String _origEncryption = '';
  String _origSsid = '';

  bool get _edit => widget.mode == NetworkFormMode.edit;
  bool get _guest => widget.mode == NetworkFormMode.guest;

  @override
  void initState() {
    super.initState();
    if (_guest) {
      _ssid.text = 'MyHome_Guest';
      _network = 'guest';
      _isolate = true;
    }
    Future<void>.microtask(_readAll);
  }

  @override
  void dispose() {
    for (final c in [
      _ssid,
      _key,
      _address,
      _domain,
      _dtim,
      _gtk,
      _idle,
      _listen,
      _macs,
      _start,
      _limit,
      _lease,
      _dns,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? get _routerId => ref.read(activeRouterIdProvider);

  WifiData? get _data => ref.read(wifiProvider(_routerId)).valueOrNull?.data;

  WifiNetwork? get _net {
    for (final n in _data?.networks ?? const <WifiNetwork>[]) {
      if (n.id == widget.networkId) return n;
    }
    return null;
  }

  List<WifiRadio> get _radios => [
    for (final r in _data?.radios ?? const <WifiRadio>[])
      if (r.id != null) r,
  ];

  bool _flag(Object? v, bool fallback) =>
      v == null ? fallback : (v == '1' || v == true || v == 'true');

  Future<void> _readAll() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final net = _net;
    _radio = widget.radio ?? net?.radio ?? _radios.firstOrNull?.id;
    var failed = false;
    try {
      final writer = WifiWriter.of(ref);
      final nets = await writer.networks();
      final lan = _guest ? await writer.lanAddress() : null;
      UciSection? cfg;
      String? key;
      if (_edit && widget.networkId != null) {
        cfg = await writer.sectionConfig(widget.networkId!);
        if (cfg == null) throw CoreError.notFound();
        final needs = needsPassword(securityOf(cfg.text('encryption')));
        key = needs ? await writer.key(widget.networkId!) : null;
      }
      if (!mounted) return;
      setState(() {
        _networks = nets;
        _lan = lan;
        _prefill(net, cfg, key);
      });
      await _loadDhcp(writer);
    } catch (_) {
      failed = true;
    }
    if (mounted) {
      setState(() {
        _failed = failed;
        _loading = false;
      });
    }
  }

  void _prefill(WifiNetwork? net, UciSection? cfg, String? key) {
    if (!_edit) return;
    final v = cfg?.values ?? const <String, Object?>{};
    _ssid.text = cfg?.text('ssid') ?? net?.ssid ?? '';
    _origSsid = _ssid.text;
    final enc = cfg?.text('encryption') ?? net?.encryption ?? 'none';
    _origEncryption = enc;
    final plus = enc.indexOf('+');
    _security = enc.isEmpty
        ? 'none'
        : (plus < 0 ? enc : enc.substring(0, plus));
    _cipher = plus < 0 || plus == enc.length - 1
        ? 'auto'
        : enc.substring(plus + 1);
    _pmf = int.tryParse('${v['ieee80211w'] ?? '1'}') ?? 1;
    final nw = v['network'];
    final first = nw is List && nw.isNotEmpty
        ? '${nw.first}'
        : (nw is String ? nw : (net?.network.firstOrNull ?? 'lan'));
    _network = first;
    _isolate = _flag(v['isolate'], false);
    _hidden = _flag(v['hidden'], net?.hidden == true);
    _ft = _flag(v['ieee80211r'], false);
    _ftOverDs = _flag(v['ft_over_ds'], false);
    _ftLocal = _flag(v['ft_psk_generate_local'], false);
    _rrm = _flag(v['ieee80211k'], false);
    _bss = _flag(v['ieee80211v'], false);
    _wmm = _flag(v['wmm'], true);
    _lowAck = _flag(v['disassoc_low_ack'], true);
    _m2u = _flag(v['multicast_to_unicast'], false);
    _wds = _flag(v['wds'], false);
    _domain.text = cfg?.text('mobility_domain') ?? '';
    _dtim.text = cfg?.text('dtim_period') ?? '';
    _gtk.text = cfg?.text('gtk_rekey') ?? '';
    _idle.text = cfg?.text('inactivity_limit') ?? '';
    _listen.text = cfg?.text('max_listen_interval') ?? '';
    _key.text = key ?? '';
    _origKey = key ?? '';
  }

  Future<void> _loadDhcp(WifiWriter writer) async {
    if (_guest) return;
    final dhcp = await writer.dhcpFor(_network);
    if (!mounted) return;
    setState(() {
      _dhcp = dhcp;
      if (dhcp == null) {
        _dhcpOriginal = null;
        return;
      }
      _start.text = dhcp.text('start') ?? '';
      _limit.text = dhcp.text('limit') ?? '';
      _lease.text = dhcp.text('leasetime') ?? '';
      final dns = dhcp.values['dns'];
      _dns.text = dns is List ? dns.join(' ') : (dns is String ? dns : '');
      _ra = dhcp.text('ra') ?? 'server';
      _v6 = dhcp.text('dhcpv6') ?? 'server';
      _dhcpOriginal = _dhcpNow();
    });
  }

  DhcpSettings _dhcpNow() => DhcpSettings(
    start: _start.text.trim(),
    limit: _limit.text.trim(),
    leasetime: _lease.text.trim(),
    ra: _ra,
    dhcpv6: _v6,
    dns: _dns.text.split(RegExp(r'[\s,]+')).where((s) => s.isNotEmpty).toList(),
  );

  bool get _canEdit => canEditWifi(ref.read(accessProvider).valueOrNull);

  List<(String, String)> get _secChoices {
    final all = [
      for (final o in _secOptions)
        if (!_guest || o.$1 != 'psk') o,
    ];
    if (all.any((o) => o.$1 == _security)) return all;
    return [
      ...all,
      (
        _security,
        '${securityWord(securityOf(_security))}, as set on the router',
      ),
    ];
  }

  List<(String, String)> get _cipherChoices => [
    ..._cipherOptions,
    if (!_cipherOptions.any((o) => o.$1 == _cipher)) (_cipher, _cipher),
  ];

  int get _forcedPmf => switch (_security) {
    'sae' || 'owe' => 2,
    'none' => 0,
    _ => _pmf,
  };

  bool get _forced =>
      _security == 'sae' || _security == 'owe' || _security == 'none';

  bool get _open => _security == 'none' || _security == 'owe';

  String _bandName() => bandLabel(radioOf(_data, _radio));

  String? _checkSsid(String? v) {
    final text = (v ?? '').trim();
    if (text.isEmpty) return 'Give the network a name.';
    final bytes = utf8.encode(text).length;
    if (bytes > 32) return 'Too long: $bytes of 32 letters';
    if (widget.mode == NetworkFormMode.add) {
      for (final n in _data?.networks ?? const <WifiNetwork>[]) {
        if (n.radio == _radio && n.ssid == text) {
          return 'There is already a network called that on ${_bandName()}.';
        }
      }
    }
    return null;
  }

  String? _checkKey(String? v) {
    if (_open) return null;
    final text = v ?? '';
    if (text.isEmpty) {
      if (_edit && needsPassword(securityOf(_origEncryption))) return null;
      return _guest
          ? 'Guests need a password to join.'
          : 'Use 8 to 63 characters.';
    }
    if (text.length < 8) return 'Use at least 8 characters.';
    if (text.length > 63) return 'Use 63 characters or fewer.';
    return null;
  }

  String? _checkAddress(String? v) {
    final text = (v ?? '').trim();
    if (!_validIp(text)) return 'Use an address like 192.168.2.1.';
    final lan = _lan;
    if (lan != null && _validIp(lan.$1) && _validIp(lan.$2)) {
      final mask = _ipInt(lan.$2);
      if ((_ipInt(text) & mask) == (_ipInt(lan.$1) & mask)) {
        return 'Must differ from your home network.';
      }
    }
    return null;
  }

  String? _number(String? v) {
    final text = (v ?? '').trim();
    return text.isEmpty || int.tryParse(text) != null ? null : 'Use a number.';
  }

  String? _checkDomain(String? v) {
    final text = (v ?? '').trim();
    if (!_ft || text.isEmpty) return null;
    return RegExp(r'^[0-9a-fA-F]{4}$').hasMatch(text)
        ? null
        : 'Use four letters or numbers, 0 to 9 and a to f.';
  }

  List<String>? _readMacs() {
    final out = <String>[];
    for (final part in _macs.text.split(RegExp(r'[\n,;]'))) {
      if (part.trim().isEmpty) continue;
      final mac = parseMac(part);
      if (mac == null) {
        return null;
      }
      if (!out.contains(mac)) out.add(mac);
    }
    return out;
  }

  NetworkSettings _settings({DhcpSettings? dhcp}) {
    final macs = _edit ? const <String>[] : (_readMacs() ?? const <String>[]);
    return NetworkSettings(
      ssid: _ssid.text.trim(),
      encryption: _security,
      network: _network,
      key: _key.text,
      cipher: _cipher,
      ieee80211w: _forcedPmf,
      isolate: _isolate,
      hidden: _hidden,
      ft: _ft,
      ftOverDs: _ft && _ftOverDs,
      ftLocal: _ft && _ftLocal,
      rrm: _rrm,
      bss: _bss,
      wmm: _wmm,
      lowAck: _lowAck,
      m2u: _m2u,
      wds: _wds,
      mobilityDomain: _ft ? _domain.text.trim().toLowerCase() : '',
      dtim: _dtim.text.trim(),
      gtk: _gtk.text.trim(),
      inactivity: _idle.text.trim(),
      maxListen: _listen.text.trim(),
      macfilter: _edit ? null : _filter,
      maclist: macs,
      dhcp: dhcp,
    );
  }

  String _denied() =>
      "Access Denied: Account '${wifiUser(ref)}' "
      'lacks UCI write authorization.';

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (!_edit && _readMacs() == null) {
      say(ScaffoldMessenger.of(context), "That isn't a device address.");
      return;
    }
    if (widget.mode == NetworkFormMode.add &&
        _security == 'none' &&
        !_understood) {
      say(
        ScaffoldMessenger.of(context),
        'Tick the box to add an open network.',
      );
      return;
    }
    if (_guest && _network == 'guest' && _checkAddress(_address.text) != null ||
        _checkDomain(_domain.text) != null ||
        [_dtim, _gtk, _idle, _listen].any((c) => _number(c.text) != null)) {
      setState(() => _advanced = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _form.currentState?.validate();
      });
      return;
    }
    setState(() => _saving = true);
    try {
      await _run();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _run() async {
    final id = _routerId;
    final settings = _settings();
    final writer = WifiWriter.of(ref);
    final messenger = ScaffoldMessenger.of(context);
    final reload = ref.read(wifiProvider(id).notifier);
    final denied = _denied();
    var direct = false;
    if (_edit) {
      final net = _net;
      final oldSec = securityOf(_origEncryption);
      final newSec = securityOf(_security);
      final lowered =
          securityRank(newSec) >= 0 &&
          securityRank(oldSec) >= 0 &&
          securityRank(newSec) < securityRank(oldSec);
      if (lowered) {
        final ok = await ksConfirm(
          context,
          title: _downgradeTitle,
          body:
              'You are lowering the Wi-Fi security standard from '
              '${securityWord(oldSec)} to ${securityWord(newSec)}. This '
              'weakens encryption for devices that connect.',
          action: 'Proceed with Downgrade',
          danger: true,
        );
        if (!ok || !mounted) return;
      }
      final changed =
          settings.ssid != _origSsid ||
          _security != _origEncryption.split('+').first ||
          settings.values()['encryption'] != _origEncryption ||
          (_key.text.isNotEmpty && _key.text != _origKey);
      if (changed && net != null) {
        final (devices, phone) = await locatePhone(ref, id);
        if (phoneOn(phone, devices, _data, net)) {
          if (!mounted) return;
          final ok = await ksConfirm(
            context,
            title: _selfTitle,
            body:
                'You are currently connected via Wi-Fi network '
                '"${net.ssid}". Modifying its name, security mode, or '
                'passphrase will sever your active session.',
            action: 'Proceed & Disconnect',
            danger: true,
          );
          if (!ok || !mounted) return;
          direct = true;
        }
      }
    }
    final dhcp = _dhcpNow();
    final dhcpChanged = _dhcp != null && dhcp != _dhcpOriginal;
    final section = dhcpChanged ? _dhcp!.name : null;
    try {
      final ApplyResult result;
      final String done;
      switch (widget.mode) {
        case NetworkFormMode.edit:
          result = await writer.saveNetwork(
            widget.networkId!,
            settings,
            what: settings.ssid,
            direct: direct,
            dhcpSection: section,
            dhcp: dhcpChanged ? dhcp : null,
          );
          done = 'SSID settings applied directly to router.';
        case NetworkFormMode.add:
          result = await writer.addNetwork(
            _radio!,
            _settings(dhcp: dhcpChanged ? dhcp : null),
            dhcpSection: section,
          );
          done = 'New SSID "${settings.ssid}" created.';
        case NetworkFormMode.guest:
          result = await writer.setupGuest(
            GuestSetup(
              radio: _radio!,
              settings: settings,
              address: _address.text.trim(),
            ),
          );
          done = 'New Guest Wi-Fi "${settings.ssid}" created!';
      }
      await reload.refresh().catchError((_) {});
      final text = applyText(result, done: done, direct: direct);
      if (text != null) say(messenger, text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      say(
        messenger,
        e is CoreError && e.kind == CoreErrorKind.denied
            ? denied
            : switch (widget.mode) {
                NetworkFormMode.edit => _failEdit,
                NetworkFormMode.add => _failAdd,
                NetworkFormMode.guest => _failGuest,
              },
      );
    }
  }

  Widget _toggle(String title, String sub, bool value, ValueChanged<bool> on) =>
      KsSwitchRow(title: title, subtitle: sub, value: value, onChanged: on);

  Widget _numField(String label, TextEditingController c) => KsField(
    label: label,
    controller: c,
    keyboardType: const TextInputType.numberWithOptions(),
    validator: _number,
    enabled: !_saving,
  );

  @override
  Widget build(final BuildContext context) {
    final ks = context.ks;
    final canEdit = _canEdit;
    final user = wifiUser(ref);
    final title = switch (widget.mode) {
      NetworkFormMode.edit => 'Edit network',
      NetworkFormMode.add => 'Add a network',
      NetworkFormMode.guest => 'Set up guest Wi-Fi',
    };
    final subtitle = switch (widget.mode) {
      NetworkFormMode.edit =>
        '${_origSsid.isEmpty ? (_net?.ssid ?? '') : _origSsid} · ${bandLabel(radioOf(_data, _net?.radio))}',
      NetworkFormMode.add => 'A second Wi-Fi name, for guests or gadgets',
      NetworkFormMode.guest =>
        "Visitors get internet but can't see your devices",
    };
    final roMsg = switch (widget.mode) {
      NetworkFormMode.edit =>
        "You're signed in as '$user', which may not be allowed to change "
            'Wi-Fi. Sign in as root to save.',
      NetworkFormMode.add =>
        "You're signed in as '$user', which may not be allowed to change "
            'Wi-Fi. Sign in as root to add networks.',
      NetworkFormMode.guest =>
        "You're signed in as '$user', which can't change Wi-Fi. Sign in "
            'as root to create it.',
    };
    final busy = _saving;
    final locked = _loading || busy;
    return KsFormPage(
      title: title,
      subtitle: subtitle,
      action: _edit ? 'Save' : (_guest ? 'Create' : 'Add'),
      busy: busy,
      formKey: _form,
      onAction: locked || _failed || !canEdit ? null : _submit,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (_failed)
          KsNote(
            "Couldn't read the Wi-Fi settings.",
            action: 'Try again',
            onAction: _readAll,
          ),
        if (!canEdit) KsBanner(roMsg),
        WirelessRollbackBanner(canEdit: canEdit),
        KsField(
          label: 'Network name',
          controller: _ssid,
          hint: 'What devices see in their Wi-Fi list',
          validator: _checkSsid,
          enabled: !busy,
        ),
        if (!_edit)
          KsChoice<String>(
            label: 'Band',
            value: _radio ?? '',
            help: _guest ? 'Uses the channel already set for this band' : null,
            options: [for (final r in _radios) (r.id!, bandLabel(r))],
            onChanged: busy
                ? null
                : (v) => setState(() {
                    _radio = v;
                  }),
          ),
        KsChoice<String>(
          label: 'Security',
          value: _security,
          options: _secChoices,
          onChanged: busy
              ? null
              : (v) => setState(() {
                  _security = v;
                  if (_open) _key.clear();
                }),
        ),
        if (!_open)
          KsField(
            label: 'Password',
            controller: _key,
            obscure: !_show,
            help: _edit && needsPassword(securityOf(_origEncryption))
                ? 'Leave empty to keep the current password'
                : (_guest ? null : '8 to 63 characters'),
            validator: _checkKey,
            enabled: !busy,
            suffix: IconButton(
              tooltip: _show ? 'Hide password' : 'Show password',
              onPressed: () => setState(() => _show = !_show),
              icon: Icon(eye(_show), color: ks.mu),
            ),
          ),
        if (_security == 'none') ...[
          const KsBanner(
            "Anyone nearby can join an open network and see what isn't "
            'encrypted by the websites themselves.',
          ),
          if (widget.mode == NetworkFormMode.add)
            InkWell(
              onTap: () => setState(() => _understood = !_understood),
              child: Row(
                children: [
                  Checkbox(
                    value: _understood,
                    onChanged: (v) => setState(() => _understood = v == true),
                  ),
                  Expanded(
                    child: Text(
                      'I understand anyone can join',
                      style: KeystoneType.body(ks.tx),
                    ),
                  ),
                ],
              ),
            ),
        ],
        _toggle(
          'Hide the network name',
          _guest
              ? 'Guests have to type the name to join'
              : "Devices have to type the name to join. It doesn't make it safer.",
          _hidden,
          (v) => setState(() => _hidden = v),
        ),
        _toggle(
          _guest ? 'Keep guests apart' : 'Keep devices apart',
          _guest
              ? "Guests can't see each other, only the internet"
              : "Devices on this network can't see each other, only the internet",
          _isolate,
          (v) => setState(() => _isolate = v),
        ),
        _toggle(
          _advanced ? 'Hide advanced settings' : 'Show advanced settings',
          _guest
              ? 'Its own addresses, roaming, fine-tuning'
              : 'Who can join, roaming, fine-tuning, addresses',
          _advanced,
          (v) => setState(() => _advanced = v),
        ),
        if (_advanced) ..._advancedFields(ks),
      ],
    );
  }

  List<Widget> _advancedFields(KeystoneColors ks) {
    final names = {..._networks, _network}.toList();
    return [
      KsSection(_guest ? 'Where guests go' : 'Connects to'),
      KsChoice<String>(
        label: _guest ? 'Where guests go' : 'Connects to',
        value: _network,
        help: widget.mode == NetworkFormMode.add && _network == 'guest'
            ? "Guests get internet but can't see your devices"
            : null,
        options: [for (final n in names) (n, networkLabel(n, guest: _guest))],
        onChanged: _saving
            ? null
            : (v) {
                setState(() => _network = v);
                if (!_guest) {
                  _loadDhcp(WifiWriter.of(ref));
                }
              },
      ),
      const KsSection('Security details'),
      KsChoice<int>(
        label: 'Protect the connection itself (802.11w)',
        value: _forcedPmf,
        options: _pmfOptions,
        onChanged: _forced || _saving ? null : (v) => setState(() => _pmf = v),
      ),
      KsChoice<String>(
        label: 'Encryption',
        value: _cipher,
        options: _cipherChoices,
        onChanged: _saving ? null : (v) => setState(() => _cipher = v),
      ),
      const KsSection('Who can join'),
      if (_edit)
        KsRow(
          title: 'Allow or block devices',
          subtitle: 'Choose which devices may join this network',
          onTap: widget.networkId == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        NetworkAccessScreen(networkId: widget.networkId!),
                  ),
                ),
        )
      else ...[
        KsChoice<MacFilter>(
          label: 'Device list',
          value: _filter,
          options: _joinOptions,
          onChanged: _saving ? null : (v) => setState(() => _filter = v),
        ),
        KsField(
          label: 'Devices',
          controller: _macs,
          hint: 'AA:BB:CC:DD:EE:FF',
          help: 'One device address per line',
          maxLines: 4,
          enabled: !_saving,
        ),
      ],
      if (_guest) ...[
        const KsSection('Addresses'),
        KsField(
          label: "The guest network's router address",
          controller: _address,
          help: 'Must differ from your home network',
          validator: _checkAddress,
          keyboardType: const TextInputType.numberWithOptions(),
          enabled: !_saving,
        ),
      ],
      const KsSection('Roaming between access points'),
      _toggle(
        'Fast roaming (802.11r)',
        'Phones move between your access points without dropping calls',
        _ft,
        (v) => setState(() => _ft = v),
      ),
      if (_ft) ...[
        _toggle(
          'Hand over through the cable',
          'For access points joined by Ethernet',
          _ftOverDs,
          (v) => setState(() => _ftOverDs = v),
        ),
        _toggle(
          'Make roaming keys on each access point',
          'Each access point makes its own roaming keys',
          _ftLocal,
          (v) => setState(() => _ftLocal = v),
        ),
        KsField(
          label: 'Roaming group',
          controller: _domain,
          help: 'The same four characters on every access point',
          validator: _checkDomain,
          enabled: !_saving,
        ),
      ],
      if (!_guest) ...[
        _toggle(
          'Signal reports (802.11k)',
          'Helps devices pick the best access point',
          _rrm,
          (v) => setState(() => _rrm = v),
        ),
        _toggle(
          'Steer devices (802.11v)',
          'The router suggests a better access point',
          _bss,
          (v) => setState(() => _bss = v),
        ),
      ],
      const KsSection('Fine-tuning'),
      _toggle(
        'Put calls and video first (WMM)',
        'Leave on; many devices need it for full speed',
        _wmm,
        (v) => setState(() => _wmm = v),
      ),
      _toggle(
        'Drop devices with a bad connection',
        'Frees the air for everyone else',
        _lowAck,
        (v) => setState(() => _lowAck = v),
      ),
      _toggle(
        'Send group traffic one by one',
        'More reliable streaming to several devices',
        _m2u,
        (v) => setState(() => _m2u = v),
      ),
      _toggle(
        'Bridge to another router (WDS)',
        'Only for linking two routers over Wi-Fi',
        _wds,
        (v) => setState(() => _wds = v),
      ),
      _numField('Beacon interval (DTIM)', _dtim),
      _numField('New keys every (seconds)', _gtk),
      _numField('Drop idle devices after (seconds)', _idle),
      _numField('Power-save listen limit', _listen),
      if (_dhcp != null && !_guest) ...[
        const KsSection('Addresses on this network'),
        Text(
          'These apply to every device on ${networkLabel(_network)}, not '
          'only this Wi-Fi network.',
          style: KeystoneType.secondary(ks.mu),
        ),
        KsField(label: 'First address', controller: _start, enabled: !_saving),
        KsField(label: 'How many', controller: _limit, enabled: !_saving),
        KsField(
          label: 'Each device keeps its address for',
          controller: _lease,
          enabled: !_saving,
        ),
        KsField(
          label: 'Name servers to hand out',
          controller: _dns,
          hint: 'Leave empty to use the router',
          enabled: !_saving,
        ),
        KsChoice<String>(
          label: 'IPv6 addresses',
          value: _ra,
          options: _v6Options,
          onChanged: _saving ? null : (v) => setState(() => _ra = v),
        ),
        KsChoice<String>(
          label: 'IPv6 details (DHCPv6)',
          value: _v6,
          options: _v6Options,
          onChanged: _saving ? null : (v) => setState(() => _v6 = v),
        ),
      ],
    ];
  }
}
