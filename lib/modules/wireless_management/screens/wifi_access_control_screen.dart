import 'package:flutter/material.dart';
import 'package:keystone/core/access.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/wifi.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/wireless_management/widgets/wireless_rollback_banner.dart';
import 'package:keystone/screens/wifi/wifi_source.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

enum JoinRule {
  anyone,
  only,
  except;

  static JoinRule from(MacFilter filter) => switch (filter) {
    MacFilter.allow => JoinRule.only,
    MacFilter.deny => JoinRule.except,
    _ => JoinRule.anyone,
  };

  MacFilter get filter => switch (this) {
    JoinRule.only => MacFilter.allow,
    JoinRule.except => MacFilter.deny,
    JoinRule.anyone => MacFilter.disable,
  };

  String summary(int n) {
    final devices = n == 1 ? '1 device' : '$n devices';
    return switch (this) {
      JoinRule.anyone => 'Anyone with the password',
      JoinRule.only => n == 0 ? 'Nobody (the list is empty)' : 'Only $devices',
      JoinRule.except =>
        n == 0 ? 'Anyone with the password' : 'Everyone except $devices',
    };
  }
}

String? parseMac(String text) {
  final hex = text.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toUpperCase();
  if (hex.length != 12) return null;
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}

List<String> readMacList(Object? value) {
  final parts = value is List
      ? value.map((e) => '$e')
      : (value is String ? value.split(RegExp(r'\s+')) : const <String>[]);
  final out = <String>[];
  for (final piece in parts) {
    final mac = parseMac(piece);
    if (mac != null && !out.contains(mac)) out.add(mac);
  }
  return out;
}

class WifiAccessControlScreen extends ConsumerWidget {
  const WifiAccessControlScreen({super.key});

  @override
  Widget build(final BuildContext context, final WidgetRef ref) {
    final id = ref.watch(activeRouterIdProvider);
    final async = ref.watch(wifiProvider(id));
    final data = async.valueOrNull?.data;
    final canEdit = canEditWifi(ref.watch(accessProvider).valueOrNull);
    final load = wifiLoadOf(async, ref.watch(sessionProvider).valueOrNull);
    final aps = apsOf(data);
    final ks = context.ks;
    return VisibleWhile(
      screen: 'wifi',
      child: KsPage(
        title: 'Allow or block devices',
        subtitle: 'Choose who may join each Wi-Fi network',
        onRefresh: () async {
          try {
            await ref.read(wifiProvider(id).notifier).refresh();
          } catch (_) {}
        },
        children: [
          WirelessRollbackBanner(canEdit: canEdit),
          if (aps.isEmpty && load.loading)
            Text('Reading the Wi-Fi settings…', style: KeystoneType.body(ks.mu))
          else if (aps.isEmpty && load.failed)
            KsNote(
              "Couldn't read the Wi-Fi settings.",
              action: 'Try again',
              onAction: () => ref.read(wifiProvider(id).notifier).refresh(),
            )
          else if (aps.isEmpty)
            const KsNote("This router doesn't have a Wi-Fi network yet.")
          else
            for (final n in aps)
              if (n.id != null)
                KsRow(
                  title: (n.ssid ?? '').isEmpty ? '(no name)' : n.ssid!,
                  subtitle:
                      '${bandLabel(radioOf(data, n.radio))} · '
                      '${JoinRule.from(n.macfilter).summary(n.maclistCount ?? 0)}',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => NetworkAccessScreen(networkId: n.id!),
                    ),
                  ),
                ),
          gap(16),
          Text(
            'A device address can be faked, so this keeps out casual '
            'visitors, not someone determined. A good password matters more.',
            style: KeystoneType.caption(ks.mu),
          ),
        ],
      ),
    );
  }
}

class NetworkAccessScreen extends ConsumerStatefulWidget {
  const NetworkAccessScreen({super.key, required this.networkId});

  final String networkId;

  @override
  ConsumerState<NetworkAccessScreen> createState() => _AccessState();
}

class _AccessState extends ConsumerState<NetworkAccessScreen> {
  bool _loading = true;
  bool _failed = false;
  bool _saving = false;
  JoinRule _rule = JoinRule.anyone;
  List<String> _list = [];
  JoinRule _ruleWas = JoinRule.anyone;
  List<String> _listWas = [];
  String? _phoneMac;

  String? get _id => ref.read(activeRouterIdProvider);

  WifiData? get _data => ref.read(wifiProvider(_id)).valueOrNull?.data;

  WifiNetwork? get _net {
    for (final n in _data?.networks ?? const <WifiNetwork>[]) {
      if (n.id == widget.networkId) return n;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_readRule);
  }

  Future<void> _readRule() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    var rule = JoinRule.anyone;
    var list = <String>[];
    var failed = false;
    try {
      final cfg = await WifiWriter.of(ref).sectionConfig(widget.networkId);
      if (cfg == null) throw CoreError.notFound();
      rule = JoinRule.from(MacFilter.from(cfg.text('macfilter')));
      list = readMacList(cfg.values['maclist']);
    } catch (_) {
      failed = true;
    }
    String? phoneMac;
    if (!failed) {
      try {
        final (_, phone) = await locatePhone(ref, _id);
        phoneMac = phone?.mac == null ? null : parseMac(phone!.mac!);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _failed = failed;
      _phoneMac = phoneMac;
      _rule = _ruleWas = rule;
      _list = [...list];
      _listWas = [...list];
      _loading = false;
    });
  }

  bool get _changed =>
      _rule != _ruleWas || _list.join(',') != _listWas.join(',');

  String _name(DevicesData? devices, String mac) {
    for (final d in devices?.devices ?? const <Device>[]) {
      if (d.mac != null && parseMac(d.mac!) == mac) {
        final label = [d.name, d.hostname].whereType<String>().firstOrNull;
        if (label != null && label.isNotEmpty) {
          return clientLabel(mac, hostname: label);
        }
      }
    }
    return mac;
  }

  Future<void> _add(DevicesData? devices) async {
    final mac = await ksSheet<String>(
      context,
      (_) => _AddSheet(
        known: [
          for (final d in devices?.devices ?? const <Device>[])
            if (d.mac != null &&
                parseMac(d.mac!) != null &&
                !_list.contains(parseMac(d.mac!)))
              (parseMac(d.mac!)!, _name(devices, parseMac(d.mac!)!)),
        ],
      ),
    );
    if (mac != null && !_list.contains(mac) && mounted) {
      setState(() => _list = [..._list, mac]);
    }
  }

  Future<void> _store() async {
    final net = _net;
    final ssid = net?.ssid ?? '';
    final id = _id;
    final messenger = ScaffoldMessenger.of(context);
    final writer = WifiWriter.of(ref);
    final wifiNotifier = ref.read(wifiProvider(id).notifier);
    final devicesNotifier = ref.read(devicesProvider(id).notifier);
    setState(() => _saving = true);
    try {
      if (net != null && _rule != JoinRule.anyone) {
        final (devices, phone) = await locatePhone(ref, id);
        final mac = phone?.mac == null ? null : parseMac(phone!.mac!);
        if (mac != null && phoneOn(phone, devices, _data, net)) {
          final shutOut = _rule == JoinRule.only
              ? !_list.contains(mac)
              : _list.contains(mac);
          if (shutOut) {
            if (!mounted) return;
            final ok = await ksConfirm(
              context,
              title: 'Keep this phone connected?',
              body:
                  'This phone is on $ssid. As it stands, saving would '
                  'disconnect it and Keystone would lose the router.',
              action: _rule == JoinRule.only
                  ? 'Add this phone'
                  : 'Take this phone off',
            );
            if (!ok || !mounted) return;
            if (_rule == JoinRule.only) {
              _list = [..._list, mac];
            } else {
              _list = [
                for (final m in _list)
                  if (m != mac) m,
              ];
            }
          }
        }
      }
      final result = await writer.saveAccess(
        widget.networkId,
        _rule.filter,
        _list,
        what: ssid,
      );
      try {
        await wifiNotifier.refresh();
        await devicesNotifier.refresh();
      } catch (_) {}
      final text = applyText(result);
      if (text != null) say(messenger, text);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      say(messenger, "The router didn't take that. Nothing was changed.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(final BuildContext context) {
    final id = ref.watch(activeRouterIdProvider);
    final ks = context.ks;
    final canEdit = canEditWifi(ref.watch(accessProvider).valueOrNull);
    final devices = ref.watch(devicesProvider(id)).valueOrNull?.data;
    final ssid = _net?.ssid ?? '';
    final label = _rule == JoinRule.only ? 'Allowed' : 'Blocked';
    final phone = _phoneMac;
    return VisibleWhile(
      screen: 'wifi',
      child: VisibleWhile(
        screen: 'devices',
        child: KsFormPage(
          title: ssid.isEmpty ? '(no name)' : ssid,
          subtitle: 'Who may join',
          action: 'Save',
          busy: _saving,
          onAction: _loading || _failed || _saving || !canEdit || !_changed
              ? null
              : _store,
          children: [
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (_failed)
              KsNote(
                "Couldn't read the Wi-Fi settings.",
                action: 'Try again',
                onAction: _readRule,
              ),
            WirelessRollbackBanner(canEdit: canEdit),
            KsChoice<JoinRule>(
              label: 'Who may join',
              value: _rule,
              options: const [
                (JoinRule.anyone, 'Anyone with the password'),
                (JoinRule.only, 'Only the devices below'),
                (JoinRule.except, 'Everyone except the devices below'),
              ],
              onChanged: _saving || !canEdit
                  ? null
                  : (v) => setState(() => _rule = v),
            ),
            if (_rule == JoinRule.only)
              KsNote(
                'Any device not listed is turned away from $ssid, including '
                'new phones and guests.',
              ),
            if (_rule != JoinRule.anyone) ...[
              KsSection(label),
              if (_list.isEmpty) const KsNote('No devices yet.'),
              for (final mac in _list)
                KsRow(
                  title: _name(devices, mac),
                  subtitle: [mac, if (phone == mac) '(this phone)'].join(' '),
                  chevron: false,
                  trailing: TextButton(
                    onPressed: _saving || !canEdit
                        ? null
                        : () => setState(
                            () => _list = [
                              for (final m in _list)
                                if (m != mac) m,
                            ],
                          ),
                    child: Text(
                      'Take off the list',
                      style: KeystoneType.secondary(ks.ac),
                    ),
                  ),
                ),
              KsRow(
                title: 'Add a device',
                onTap: _saving || !canEdit ? null : () => _add(devices),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AddSheet extends StatefulWidget {
  const _AddSheet({required this.known});

  final List<(String, String)> known;

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _confirm() {
    final mac = parseMac(_text.text);
    if (mac == null) {
      setState(() => _error = "That isn't a device address.");
      return;
    }
    Navigator.pop(context, mac);
  }

  @override
  Widget build(final BuildContext context) {
    final ks = context.ks;
    return ListView(
      shrinkWrap: true,
      children: [
        Text('Add a device', style: KeystoneType.sheetTitle(ks.tx)),
        gap(8),
        for (final (mac, name) in widget.known)
          KsRow(
            title: name,
            subtitle: name == mac ? null : mac,
            onTap: () => Navigator.pop(context, mac),
          ),
        const KsSection('Or type its address'),
        TextField(
          controller: _text,
          style: KeystoneType.body(ks.tx),
          decoration: ksInput(
            context,
            hint: 'AA:BB:CC:DD:EE:FF',
          ).copyWith(errorText: _error),
          onSubmitted: (_) => _confirm(),
        ),
        gap(12),
        FilledButton(onPressed: _confirm, child: const Text('Add')),
      ],
    );
  }
}
