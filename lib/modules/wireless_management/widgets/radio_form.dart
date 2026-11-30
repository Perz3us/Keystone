import 'package:flutter/material.dart';
import 'package:keystone/core/access.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/modules/wireless_management/widgets/wireless_rollback_banner.dart';
import 'package:keystone/screens/wifi/channel_check_screen.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

const _regulatoryTitle = 'Channel Regulatory Warning';

class RadioForm extends ConsumerStatefulWidget {
  const RadioForm({super.key, required this.radioId});

  final String radioId;

  @override
  ConsumerState<RadioForm> createState() => _RadioFormState();
}

class _RadioFormState extends ConsumerState<RadioForm> {
  bool _loading = true;
  bool _failed = false;
  bool _saving = false;
  bool _on = true;
  bool _wasOn = true;
  String _channel = 'auto';
  String _mode = '';
  String _power = 'auto';
  String _country = '';
  RadioCaps _caps = const RadioCaps();

  String? get _id => ref.read(activeRouterIdProvider);

  WifiData? get _data => ref.read(wifiProvider(_id)).valueOrNull?.data;

  WifiRadio? get _radio => radioOf(_data, widget.radioId);

  Band get _band => _radio?.band ?? Band.unknown;

  String? get _ifname {
    for (final n in _data?.networks ?? const <WifiNetwork>[]) {
      if (n.radio == widget.radioId && (n.ifname ?? '').isNotEmpty) {
        return n.ifname;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final r = _radio;
    _on = r?.disabled != true;
    _wasOn = _on;
    _channel = r == null || r.autoChannel == true || r.channel == null
        ? 'auto'
        : '${r.channel}';
    _mode = r?.htmode ?? '';
    _power = r?.txpower == null ? 'auto' : '${r!.txpower!.round()}';
    _country = r?.country ?? '';
    Future<void>.microtask(_readAll);
  }

  Future<void> _readAll() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    var failed = false;
    try {
      final writer = WifiWriter.of(ref);
      final reviewer = ref.read(reviewerProvider);
      final caps = await writer.radioCaps(widget.radioId, ifname: _ifname);
      final cfg = await writer.radioConfig(widget.radioId);
      if (cfg == null && !reviewer) throw CoreError.notFound();
      if (!mounted) return;
      setState(() {
        _caps = caps;
        if (cfg != null) {
          final ch = cfg.text('channel');
          _channel = ch == null || ch.isEmpty ? 'auto' : ch;
          _mode = cfg.text('htmode') ?? _mode;
          final tx = int.tryParse(cfg.text('txpower') ?? '');
          _power = tx == null ? 'auto' : '$tx';
          _country = cfg.text('country') ?? _country;
          _on = cfg.text('disabled') != '1';
          _wasOn = _on;
        }
      });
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

  List<(String, String)> get _channels {
    final nums =
        _caps.channels ??
        (_radio?.channels.isNotEmpty == true
            ? _radio!.channels
            : [for (final c in fallbackChannels(_band)) int.parse(c)]);
    final list = {
      ...nums,
      if (int.tryParse(_channel) != null) int.parse(_channel),
    }.toList()..sort();
    return [
      ('auto', 'Pick the quietest one (recommended)'),
      for (final c in list) ('$c', 'Channel $c'),
    ];
  }

  List<(String, String)> get _modes {
    final shown = [..._caps.htmodes ?? fallbackModes(_band)];
    if (!shown.contains(_effMode)) shown.add(_effMode);
    return [for (final m in shown) (m, htmodeLabel(m))];
  }

  List<(String, String)> get _powers {
    final caps = _caps.txpowers;
    final items = <int, String>{
      if (caps != null)
        for (final (dbm, mw) in caps) dbm: '$dbm dBm ($mw mW)'
      else
        for (final d in fallbackTxpowers) d: '$d dBm',
    };
    final now = int.tryParse(_power);
    if (now != null) items.putIfAbsent(now, () => '$now dBm');
    final keys = items.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      ('auto', 'As strong as allowed'),
      for (final k in keys) ('$k', items[k]!),
    ];
  }

  List<(String, String)> get _countries {
    final caps = _caps.countries;
    final map = <String, String>{
      if (caps != null)
        for (final (code, name) in caps) code: name
      else
        ...countryNames,
    };
    final out = [
      for (final e in map.entries)
        (e.key, e.value.isEmpty ? e.key : '${e.key} · ${e.value}'),
    ];
    if (_country.isNotEmpty && !map.containsKey(_country)) {
      out.add((_country, '$_country, as set on the router'));
    }
    return out;
  }

  Set<int> get _allowed {
    final caps = _caps.channels;
    return caps != null && caps.isNotEmpty
        ? caps.toSet()
        : validChannels(_band, _country);
  }

  Future<void> _find() async {
    final writer = WifiWriter.of(ref);
    final picked = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => ChannelCheckScreen(
          scan: () => scanWifi(writer, _ifname ?? widget.radioId),
          is5g: _band != Band.g2,
          current: int.tryParse(_channel) ?? 0,
          allowed: _allowed,
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _channel = '$picked');
  }

  Future<void> _submit() async {
    final id = _id;
    final messenger = ScaffoldMessenger.of(context);
    final reload = ref.read(wifiProvider(id).notifier);
    final writer = WifiWriter.of(ref);
    final ch = int.tryParse(_channel);
    if (ch != null && _country.isNotEmpty) {
      final valid = validChannels(_band, _country);
      if (!valid.contains(ch)) {
        final list = (valid.toList()..sort()).join(', ');
        final ok = await ksConfirm(
          context,
          title: _regulatoryTitle,
          body:
              'Channel $ch is not valid for country $_country. Valid '
              'channels: $list',
          action: 'Proceed Anyway',
        );
        if (!ok || !mounted) return;
      }
    }
    var direct = false;
    if (_wasOn && !_on) {
      final (devices, phone) = await locatePhone(ref, id);
      if (phoneOnRadio(phone, devices, _data, widget.radioId)) {
        if (!mounted) return;
        final ok = await ksConfirm(
          context,
          title: 'Disabling Active Radio',
          body:
              'Disabling physical radio "${widget.radioId}" will turn off '
              'all wireless networks hosted on it and disconnect your '
              'active session.',
          action: 'Proceed & Disable',
          danger: true,
        );
        if (!ok || !mounted) return;
        direct = true;
      }
    }
    setState(() => _saving = true);
    try {
      final result = await writer.saveRadio(
        widget.radioId,
        disabled: !_on,
        channel: _channel,
        htmode: _effMode,
        country: _country,
        txpower: int.tryParse(_power),
        what: bandLabel(_radio),
        direct: direct,
      );
      await reload.refresh().catchError((_) {});
      final text = applyText(
        result,
        done: 'Radio settings applied directly to router.',
        direct: direct,
      );
      if (text != null) say(messenger, text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      say(
        messenger,
        e is CoreError && e.kind == CoreErrorKind.denied
            ? "Access Denied: Account '${wifiUser(ref)}' lacks ubus "
                  'UCI write authorization.'
            : "Couldn't save the radio settings.",
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(final BuildContext context) {
    final canEdit = canEditWifi(ref.read(accessProvider).valueOrNull);
    final user = wifiUser(ref);
    final locked = _loading || _saving;
    return KsFormPage(
      title: bandLabel(_radio),
      subtitle: 'Channel, width and strength for this band',
      action: 'Save',
      busy: _saving,
      onAction: locked || _failed || !canEdit ? null : _submit,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (_failed)
          KsNote(
            "Couldn't read the Wi-Fi settings.",
            action: 'Try again',
            onAction: _readAll,
          ),
        if (!canEdit)
          KsBanner(
            "You're signed in as '$user', which may not be allowed to change "
            'Wi-Fi. Sign in as root to save.',
          ),
        WirelessRollbackBanner(canEdit: canEdit),
        const KsNote(
          'Devices on this band drop for a few seconds while the router '
          'applies a change.',
        ),
        KsSwitchRow(
          title: 'Band on',
          subtitle: _on
              ? 'Networks on this band can be joined'
              : 'Every network on this band is off',
          value: _on,
          onChanged: locked ? null : (v) => setState(() => _on = v),
        ),
        KsChoice<String>(
          label: 'Channel',
          value: _channel,
          options: _channels,
          onChanged: locked ? null : (v) => setState(() => _channel = v),
        ),
        if (_band != Band.g6)
          KsRow(
            title: 'Find a quieter channel',
            subtitle: 'Listen for nearby networks',
            onTap: locked ? null : _find,
          ),
        KsChoice<String>(
          label: 'Width',
          help: 'Wider is faster up close; narrower is steadier',
          value: _effMode,
          options: _modes,
          onChanged: locked ? null : (v) => setState(() => _mode = v),
        ),
        KsChoice<String>(
          label: 'Strength',
          value: _power,
          options: _powers,
          onChanged: locked ? null : (v) => setState(() => _power = v),
        ),
        KsChoice<String>(
          label: 'Country',
          help: 'Sets which channels and strength are legal here',
          value: _country,
          options: _countries,
          onChanged: locked ? null : (v) => setState(() => _country = v),
        ),
      ],
    );
  }

  String get _effMode =>
      _mode.isNotEmpty ? _mode : (_band == Band.g2 ? 'HT20' : 'VHT80');
}
