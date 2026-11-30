import 'package:flutter/material.dart';
import 'package:keystone/core/model/devices.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/devices/device_client.dart';
import 'package:keystone/screens/devices/device_info.dart';
import 'package:keystone/screens/devices/device_view.dart';
import 'package:keystone/screens/home/home_signal.dart';
import 'package:keystone/utils/client_naming_helper.dart';
import 'package:keystone/widgets/keystone/router_drawing.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum _Kind { all, wifi, wired }

typedef _Row = ({Device device, String name});

const _flat = OutlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(12)),
  borderSide: BorderSide.none,
);

class DevicesView extends StatefulWidget {
  const DevicesView({
    super.key,
    required this.routerName,
    this.model,
    required this.devices,
    required this.pausedMacs,
    required this.onOpen,
    required this.onResume,
    this.loading = false,
    this.unreachable = false,
    this.notice,
    this.resuming = const {},
    this.onRouterMenu,
    this.onAllDetails,
    this.onRefresh,
    this.onRetry,
  });

  final String routerName;
  final String? model;
  final List<Device> devices;
  final Set<String> pausedMacs, resuming;
  final ValueChanged<Device> onOpen, onResume;
  final bool loading, unreachable;
  final String? notice;
  final VoidCallback? onRouterMenu, onAllDetails, onRetry;
  final Future<void> Function()? onRefresh;

  @override
  State<DevicesView> createState() => _DevicesViewState();
}

class _DevicesViewState extends State<DevicesView> {
  var _kind = _Kind.all;
  var _query = '';

  bool _matches(Device d, _Row row) {
    final wifi = d.conn == ConnKind.wifi;
    if (_kind == _Kind.wifi && !wifi) return false;
    if (_kind == _Kind.wired && wifi) return false;
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return row.name.toLowerCase().contains(q) ||
        (d.ipv4 ?? '').contains(q) ||
        (d.mac ?? '').toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.ks;
    final all = widget.devices;
    final rows = <Device, _Row>{};
    for (final d in all) {
      rows[d] = (device: d, name: nameOf(d));
    }
    final groups = DeviceGroups.from(
      [
        for (final d in all)
          if (_matches(d, rows[d]!)) d,
      ],
      widget.pausedMacs,
      nameOf: (d) => rows[d]!.name,
    );
    final busy = all.where((d) => deviceMbps(d) >= 0.1).length;
    final wifiCount = all.where((d) => d.conn == ConnKind.wifi).length;
    final body = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        _top(pal),
        const SizedBox(height: 8),
        Text('Devices', style: KeystoneType.headline(pal.tx)),
        const SizedBox(height: 4),
        Text(
          '${all.length} online · $busy using data now',
          style: KeystoneType.secondary(pal.mu),
        ),
        if (widget.notice != null) QuietNote(widget.notice!),
        const SizedBox(height: 16),
        _searchBox(pal),
        const SizedBox(height: 10),
        _segments(pal, [
          (_Kind.all, 'All ${all.length}'),
          (_Kind.wifi, 'Wi-Fi $wifiCount'),
          (_Kind.wired, 'Wired ${all.length - wifiCount}'),
        ]),
        if (all.isEmpty) _empty(pal),
        ..._block(pal, 'Weak signal', groups.weak, rows),
        ..._block(pal, 'Using data now', groups.using, rows),
        ..._block(pal, 'Quiet', groups.quiet, rows),
        ..._block(pal, 'Paused', groups.paused, rows, stopped: true),
        if (widget.onAllDetails != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: widget.onAllDetails,
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                ),
                child: Text(
                  'All device details',
                  style: KeystoneType.body(pal.ac),
                ),
              ),
            ),
          ),
      ],
    );
    final refresh = widget.onRefresh;
    return SafeArea(
      bottom: false,
      child: refresh == null
          ? body
          : RefreshIndicator(onRefresh: refresh, child: body),
    );
  }

  Widget _top(KeystoneColors pal) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      onPressed: widget.onRouterMenu,
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.model != null) ...[
            ExcludeSemantics(
              child: RouterDrawing(model: widget.model, width: 18),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              widget.routerName,
              overflow: TextOverflow.ellipsis,
              style: KeystoneType.bodyStrong(pal.tx).copyWith(fontSize: 17),
            ),
          ),
          Icon(LucideIcons.chevronDown, size: 20, color: pal.mu),
        ],
      ),
    ),
  );

  Widget _searchBox(KeystoneColors pal) => TextField(
    onChanged: (v) => setState(() => _query = v.trim()),
    style: KeystoneType.body(pal.tx),
    decoration: InputDecoration(
      hintText: 'Search by name or address',
      hintStyle: KeystoneType.body(pal.mu),
      prefixIcon: Icon(LucideIcons.search, color: pal.mu),
      filled: true,
      fillColor: pal.tint,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      border: _flat,
      enabledBorder: _flat,
      focusedBorder: _flat,
    ),
  );

  Widget _empty(KeystoneColors pal) {
    if (widget.unreachable) return UnreachableBlock(onRetry: widget.onRetry);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Text(
        widget.loading ? 'Looking for devices…' : 'No devices are connected.',
        style: KeystoneType.body(pal.mu),
      ),
    );
  }

  Widget _segments(KeystoneColors pal, List<(_Kind, String)> items) =>
      Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: pal.tint,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            for (final (kind, label) in items)
              Expanded(
                child: Semantics(
                  selected: _kind == kind,
                  button: true,
                  child: Material(
                    color: _kind == kind ? pal.node : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(() => _kind = kind),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 40),
                        child: Center(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                KeystoneType.secondary(
                                  _kind == kind ? pal.tx : pal.tx2,
                                ).copyWith(
                                  fontWeight: _kind == kind
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  List<Widget> _block(
    KeystoneColors pal,
    String title,
    List<Device> list,
    Map<Device, _Row> rows, {
    bool stopped = false,
  }) {
    if (list.isEmpty) return const [];
    return [
      const SizedBox(height: 18),
      Text(
        '$title · ${list.length}',
        style: KeystoneType.caption(
          pal.mu,
        ).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      for (final (n, d) in list.indexed)
        _entry(pal, d, rows[d]!, stopped, last: n == list.length - 1),
    ];
  }

  Widget _trailing(KeystoneColors pal, Device d, bool stopped) {
    if (stopped) return _resume(pal, d);
    final mbps = deviceMbps(d);
    final bars = wifiBars(d.signal?.round());
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        if (mbps >= 0.1) ...[
          Text.rich(
            TextSpan(
              text: mbps.toStringAsFixed(1),
              children: [
                TextSpan(text: ' Mbps', style: KeystoneType.caption(pal.mu)),
              ],
            ),
            style: KeystoneType.figures(
              KeystoneType.bodyStrong(pal.tx).copyWith(fontSize: 15),
            ),
          ),
          const SizedBox(width: 10),
        ],
        if (d.conn == ConnKind.wired)
          Semantics(
            label: 'Wired',
            child: CustomPaint(
              size: const Size(18, 18),
              painter: _Port(pal.tx2),
            ),
          )
        else if (bars != null)
          SignalBars(bars, color: isWeak(d) ? pal.warn : pal.tx),
      ],
    );
  }

  Widget _resume(KeystoneColors pal, Device d) {
    final running = widget.resuming.contains(macKey(d.mac));
    return FilledButton(
      onPressed: running ? null : () => widget.onResume(d),
      style: FilledButton.styleFrom(
        backgroundColor: pal.tint,
        disabledBackgroundColor: pal.tint,
        foregroundColor: pal.tx,
        minimumSize: const Size(44, 44),
        shape: const StadiumBorder(),
      ),
      child: running
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: pal.ac),
            )
          : Text('Resume', style: KeystoneType.secondary(pal.tx)),
    );
  }

  String _line(Device d, String name) {
    if (d.conn == ConnKind.wired) return 'Wired';
    final mac = d.mac;
    if (mac != null && d.name == null && d.hostname == null) return mac;
    return switch (d.band) {
      Band.g2 => '2.4 GHz',
      Band.g5 => '5 GHz',
      Band.g6 => '6 GHz',
      Band.g60 => '60 GHz',
      Band.unknown => deviceLine(d),
    };
  }

  Widget _entry(
    KeystoneColors pal,
    Device d,
    _Row row,
    bool stopped, {
    required bool last,
  }) => InkWell(
    onTap: () => widget.onOpen(d),
    child: Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: pal.line)),
      ),
      child: Row(
        children: [
          Icon(clientIcon(d), size: 22, color: stopped ? pal.mu : pal.tx2),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KeystoneType.body(pal.tx),
                ),
                Text(
                  stopped ? 'No internet' : _line(d, row.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KeystoneType.caption(pal.mu),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _trailing(pal, d, stopped),
        ],
      ),
    ),
  );
}

class _Port extends CustomPainter {
  const _Port(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 24;
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75 * u
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(3 * u, 6 * u)
        ..lineTo(21 * u, 6 * u)
        ..lineTo(21 * u, 16 * u)
        ..lineTo(16 * u, 16 * u)
        ..lineTo(16 * u, 19 * u)
        ..lineTo(8 * u, 19 * u)
        ..lineTo(8 * u, 16 * u)
        ..lineTo(3 * u, 16 * u)
        ..close(),
      pen,
    );
    for (final x in [8.0, 11.0, 14.0, 17.0]) {
      canvas.drawLine(Offset(x * u - u, 9 * u), Offset(x * u - u, 11 * u), pen);
    }
  }

  @override
  bool shouldRepaint(_Port old) => old.color != color;
}
