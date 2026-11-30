import 'package:flutter/material.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/traffic.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_controls.dart';
import 'package:keystone/screens/devices/device_view.dart';
import 'package:keystone/screens/home/home_data.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum DeviceFilter { all, online, offline, limited, blocked }

List<Device> withBlocked(List<Device> all, Set<String> held) {
  final seen = {for (final c in all) macKey(c.mac)};
  return [
    ...all,
    for (final raw in held)
      if (seen.add(macKey(raw))) placeholder(raw),
  ];
}

bool _hits(Device c, String q) {
  final haystack = [c.shownName, c.hostname ?? c.name ?? c.macText];
  haystack.addAll([c.ipText, c.macText]);
  return haystack.any((s) => s.toLowerCase().contains(q));
}

List<Device> filterDevices(
  List<Device> all, {
  required DeviceFilter filter,
  String query = '',
  required Set<String> blocked,
  Set<String> limited = const {},
}) {
  final held = blocked.map(macKey).toSet();
  final slowed = limited.map(macKey).toSet();
  final needle = query.trim().toLowerCase();
  bool pass(Device c) {
    final mac = macKey(c.mac);
    final stopped = held.contains(mac);
    return switch (filter) {
      DeviceFilter.all => true,
      DeviceFilter.online => c.isOn && !stopped,
      DeviceFilter.offline => !c.isOn && !stopped,
      DeviceFilter.limited => slowed.contains(mac),
      DeviceFilter.blocked => stopped,
    };
  }

  return [
    for (final c in all)
      if (pass(c) && (needle.isEmpty || _hits(c, needle))) c,
  ];
}

typedef UsageMap = ({Map<String, int> bytes, String label, bool counted});

UsageMap usageOf(TrafficData? traffic, List<Device> devices) {
  if (traffic != null) {
    final start = DateTime.tryParse(traffic.periodStart ?? '');
    final label = start == null || start.day == 1
        ? 'This month'
        : 'Since ${dayMonth(start)}';
    final bytes = <String, int>{};
    for (final t in traffic.devices) {
      if (t.mac == null) continue;
      final mac = macKey(t.mac);
      final sum = ((t.down ?? 0) + (t.up ?? 0)).round();
      bytes[mac] = (bytes[mac] ?? 0) + sum;
    }
    return (bytes: bytes, label: label, counted: true);
  }
  final bytes = <String, int>{};
  for (final d in devices) {
    final sum = (d.bytes?.rx ?? 0) + (d.bytes?.tx ?? 0);
    if (sum > 0 && d.mac != null) bytes[macKey(d.mac)] = sum;
  }
  return (bytes: bytes, label: 'Since it connected', counted: false);
}

class AllDevicesView extends StatefulWidget {
  const AllDevicesView({
    super.key,
    required this.devices,
    required this.blocked,
    required this.paused,
    required this.onOpen,
    this.onRefresh,
    this.loading = false,
    this.unreachable = false,
    this.notice,
    this.onRetry,
    this.limited = const {},
    this.usage = const {},
    this.usageLabel = 'Data used',
    this.startByData = false,
    this.note,
    this.noteAction,
    this.onNote,
  });

  final List<Device> devices;
  final Set<String> blocked, paused, limited;
  final ValueChanged<Device> onOpen;
  final Future<void> Function()? onRefresh;
  final bool loading, unreachable, startByData;
  final String? notice, note, noteAction;
  final VoidCallback? onRetry, onNote;
  final Map<String, int> usage;
  final String usageLabel;

  @override
  State<AllDevicesView> createState() => _AllDevicesViewState();
}

class _AllDevicesViewState extends State<AllDevicesView> {
  var _filter = DeviceFilter.all;
  var _query = '';
  late var _byData = widget.startByData;

  int _used(Device c) => widget.usage[macKey(c.mac)] ?? 0;

  Set<String> get _held =>
      {...widget.blocked, ...widget.paused}.map(macKey).toSet();

  List<Device> _pick(DeviceFilter f, [String q = '']) => filterDevices(
    widget.devices,
    filter: f,
    query: q,
    blocked: _held,
    limited: widget.limited,
  );

  @override
  Widget build(BuildContext ctx) {
    final pal = ctx.ks;
    final shown = _pick(_filter, _query);
    if (_byData) shown.sort((a, b) => _used(b) - _used(a));
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        Text(
          widget.startByData ? 'Traffic per device' : 'All devices',
          style: KeystoneType.title(pal.tx),
        ),
        const SizedBox(height: 4),
        Text(
          widget.startByData
              ? 'Which devices used the most data'
              : 'Everything this router has seen, online or not.',
          style: KeystoneType.secondary(pal.mu),
        ),
        if (widget.notice != null) QuietNote(widget.notice!),
        const SizedBox(height: 16),
        _search(pal),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: _chips(pal)),
        if (widget.note != null)
          KsNote(
            widget.note!,
            action: widget.noteAction,
            onAction: widget.onNote,
          ),
        if (widget.usage.isNotEmpty) _sorter(),
        const SizedBox(height: 8),
        ..._middle(pal, shown),
        for (final c in shown) _entry(pal, c),
      ],
    );
    final refresh = widget.onRefresh;
    if (refresh == null) return list;
    return RefreshIndicator(onRefresh: refresh, child: list);
  }

  Widget _sorter() => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KsChips<bool>(
          options: const [(false, 'A to Z'), (true, 'Most data')],
          selected: _byData,
          onSelected: (v) => setState(() => _byData = v),
        ),
        if (_byData) ...[
          const SizedBox(height: 8),
          Text(
            'Data used ${widget.usageLabel.toLowerCase()}',
            style: KeystoneType.secondary(context.ks.mu),
          ),
        ],
      ],
    ),
  );

  List<Widget> _middle(KeystoneColors pal, List<Device> shown) {
    final nothing = widget.devices.isEmpty;
    if (nothing && widget.unreachable) {
      return [UnreachableBlock(onRetry: widget.onRetry)];
    }
    if (nothing && widget.loading) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (shown.isNotEmpty) return const [];
    final words = _query.isEmpty ? 'No devices here.' : 'Nothing matches that.';
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Text(words, style: KeystoneType.body(pal.mu)),
      ),
    ];
  }

  Widget _search(KeystoneColors pal) {
    final edge = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: pal.line),
    );
    return TextField(
      onChanged: (v) => setState(() => _query = v),
      decoration: InputDecoration(
        hintText: 'Name, address or maker',
        prefixIcon: Icon(LucideIcons.search, color: pal.mu),
        filled: true,
        fillColor: pal.node,
        border: edge,
        enabledBorder: edge,
      ),
    );
  }

  List<Widget> _chips(KeystoneColors pal) {
    final out = <Widget>[];
    for (final f in DeviceFilter.values) {
      final n = _pick(f).length;
      if (n == 0 && f.index > DeviceFilter.offline.index) continue;
      final on = _filter == f;
      out.add(
        KsChip(
          '${f.name[0].toUpperCase()}${f.name.substring(1)} $n',
          selected: on,
          onTap: () => setState(() => _filter = f),
        ),
      );
    }
    return out;
  }

  (String, Color) _status(KeystoneColors pal, Device c) {
    final mac = macKey(c.mac);
    if (widget.blocked.map(macKey).contains(mac)) return ('Blocked', pal.bad);
    if (widget.paused.map(macKey).contains(mac)) return ('Paused', pal.warnTx);
    if (widget.limited.map(macKey).contains(mac)) {
      return ('Limited', pal.warnTx);
    }
    return c.isOn ? ('Online', pal.ok) : ('Offline', pal.mu);
  }

  String _where(Device c) {
    final ip = c.ipText;
    final ap = apOf(c) ?? '';
    return [
      if (ip != 'N/A') ip,
      c.macText,
      if (ap.isNotEmpty) 'via $ap',
    ].join(' · ');
  }

  Widget _entry(KeystoneColors pal, Device c) {
    final (status, tint) = _status(pal, c);
    final used = _used(c);
    final on = c.isOn;
    final icon = clientIcon(c);
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          c.shownName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: KeystoneType.body(
            on ? pal.tx : pal.tx2,
          ).copyWith(fontSize: 17),
        ),
        Text(
          _where(c),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: KeystoneType.secondary(pal.mu),
        ),
      ],
    );
    return InkWell(
      onTap: () => widget.onOpen(c),
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: pal.line)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: on ? pal.tx2 : pal.mu),
            const SizedBox(width: 12),
            Expanded(child: texts),
            const SizedBox(width: 8),
            if (_byData)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    used > 0 ? sizeWords(used) : '–',
                    style: KeystoneType.bodyStrong(used > 0 ? pal.tx : pal.mu),
                  ),
                  Text(status, style: KeystoneType.caption(tint)),
                ],
              )
            else
              Text(status, style: KeystoneType.secondary(tint)),
          ],
        ),
      ),
    );
  }
}
