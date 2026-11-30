import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/router/router_lights.dart';
import 'package:keystone/modules/noobwrt/datacap/data_plan.dart';
import 'package:keystone/modules/noobwrt/modem/modem_metrics.dart';
import 'package:keystone/modules/noobwrt/modem/signal_overview.dart';
import 'package:keystone/screens/home/home_data.dart';
import 'package:keystone/screens/home/home_flow.dart';
import 'package:keystone/screens/home/home_prefs.dart';
import 'package:keystone/screens/home/home_signal.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/stats/wan_usage.dart';
import 'package:keystone/widgets/keystone/router_drawing.dart';
import 'package:keystone/widgets/keystone/speed_chart.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class HomeShortcut {
  const HomeShortcut(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

class HomeView extends StatelessWidget {
  const HomeView({
    super.key,
    required this.routerName,
    required this.status,
    required this.lights,
    this.model,
    required this.shortcuts,
    required this.downMbps,
    required this.upMbps,
    required this.downHistory,
    required this.upHistory,
    this.onRouterMenu,
    this.onSettings,
    this.onInternet,
    this.onDevices,
    this.onRouter,
    this.onAction,
    this.usage,
    this.onRefresh,
    this.address,
    this.onOpenWifiSettings,
    this.onEditShortcuts,
    this.prefs = const HomePrefs(),
    this.devices = const [],
    this.signal,
    this.onSignal,
    this.dataPlan,
    this.onDataPlan,
    this.update,
    this.onUpdate,
    this.weakDevices = const [],
    this.uptime,
    this.memPct,
    this.temp,
    this.recent = const [],
    this.onAlerts,
  });

  final String routerName;
  final String? model;
  final HomeStatus status;
  final RouterLights lights;
  final List<HomeShortcut> shortcuts;
  final double downMbps;
  final double upMbps;
  final List<double> downHistory;
  final List<double> upHistory;
  final VoidCallback? onRouterMenu;
  final VoidCallback? onSettings;
  final VoidCallback? onInternet;
  final VoidCallback? onDevices;
  final VoidCallback? onRouter;
  final VoidCallback? onAction;

  final WanUsage? usage;
  final Future<void> Function()? onRefresh;

  final String? address;

  final VoidCallback? onOpenWifiSettings;
  final VoidCallback? onEditShortcuts;

  final HomePrefs prefs;

  final List<FlowDevice> devices;

  final SignalOverview? signal;
  final VoidCallback? onSignal;

  final SimPlan? dataPlan;
  final VoidCallback? onDataPlan;

  final String? update;
  final VoidCallback? onUpdate;
  final List<String> weakDevices;
  final int? uptime;
  final double? memPct;
  final double? temp;
  final List<(String, DateTime?)> recent;
  final VoidCallback? onAlerts;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final big = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final beside = _beside();
    final side = math.max(20.0, (MediaQuery.sizeOf(context).width - 600) / 2);
    List<Widget> body(GlobalKey routerKey) => [
      const SizedBox(height: 12),
      Text(status.headline, style: KeystoneType.headline(ks.tx)),
      const SizedBox(height: 6),
      Text.rich(
        TextSpan(
          text: status.detail,
          children: [
            if (_signalWord() case final w?)
              TextSpan(
                text: ' · signal $w',
                style: TextStyle(color: ks.warnTx),
              ),
          ],
        ),
        style: KeystoneType.secondary(ks.mu),
      ),
      if (dataPlan != null &&
          !status.unreachable &&
          (!prefs.speed ||
              capStatus(dataPlan!, DateTime.now()).limit != null)) ...[
        const SizedBox(height: 6),
        HomeDataLine(plan: dataPlan!, now: DateTime.now(), onTap: onDataPlan),
      ],
      if (prefs.speed && !status.unreachable) ...[
        const SizedBox(height: 16),
        _stats(ks),
      ],
      const SizedBox(height: 20),
      KeyedSubtree(key: routerKey, child: _picture(ks, big ? null : beside)),
      if (status.unreachable)
        ..._unreachable(ks)
      else ...[
        if (status.tip != null) ...[const SizedBox(height: 20), _problem(ks)],
        if (update != null) ...[
          const SizedBox(height: 12),
          _card(ks, [
            _event(
              ks,
              LucideIcons.download,
              'Keystone $update is ready',
              'Tap to install',
              onUpdate,
            ),
          ]),
        ],
        if (big && beside != null) ...[const SizedBox(height: 16), beside],
        if (prefs.signal && signal != null) ...[
          const SizedBox(height: 16),
          SignalDetails(signal!, prefs: prefs, onTap: onSignal),
        ],
        if (prefs.shortcuts && shortcuts.isNotEmpty) ...[
          _header(ks, 'Shortcuts', 'Edit', onEditShortcuts),
          for (final row in _rows(
            MediaQuery.textScalerOf(context).scale(1) >= 1.5 ? 1 : 2,
          )) ...[
            Row(
              children: [
                for (final (n, s) in row.indexed) ...[
                  if (n > 0) const SizedBox(width: 8),
                  Expanded(
                    child: s == null
                        ? const SizedBox.shrink()
                        : _ShortcutButton(s),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
          ],
        ],
        if (status.devices > 0) ...[
          _header(ks, 'Devices', 'All ${status.devices}', onDevices),
          _card(ks, [
            if (weakDevices.isNotEmpty)
              _event(
                ks,
                LucideIcons.signalLow,
                '${weakDevices.length} on weak signal',
                weakDevices.length == 1
                    ? weakDevices.first
                    : '${weakDevices.first} and ${weakDevices.length - 1} more',
                onDevices,
                warn: true,
              )
            else
              _event(
                ks,
                LucideIcons.monitorSmartphone,
                '${status.devices} connected',
                'None on weak signal',
                onDevices,
              ),
          ]),
        ],
        if (uptime != null || memPct != null || temp != null) ...[
          _header(ks, 'Router', 'Details', onRouter),
          _health(ks),
        ],
        if (recent.isNotEmpty) ...[
          _header(ks, 'Recently', 'All alerts', onAlerts),
          _card(ks, [
            for (final (title, at) in recent)
              _event(
                ks,
                LucideIcons.bell,
                title,
                at == null ? '' : agoShort(DateTime.now().difference(at)),
                onAlerts,
              ),
          ]),
        ],
        if (prefs.chart) ...[const SizedBox(height: 28), _speed(ks)],
        if (prefs.usage && usage != null) ...[
          SizedBox(height: prefs.speed ? 24 : 28),
          _usage(ks, usage!),
        ],
      ],
    ];
    return SafeArea(
      bottom: false,
      child: _RisingRouter(
        side: side,
        top: (risen) => _topBar(ks, risen),
        body: body,
        onRefresh: onRefresh,
      ),
    );
  }

  List<List<HomeShortcut?>> _rows(int columns) => [
    for (var i = 0; i < shortcuts.length; i += columns)
      [
        for (var j = i; j < i + columns; j++)
          j < shortcuts.length ? shortcuts[j] : null,
      ],
  ];

  List<Widget> _unreachable(KeystoneColors ks) {
    Widget check(int n, String q, String a) => Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ks.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: ks.tint, shape: BoxShape.circle),
            child: Text('$n', style: KeystoneType.caption(ks.tx2)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(q, style: KeystoneType.body(ks.tx)),
                Text(a, style: KeystoneType.caption(ks.mu)),
              ],
            ),
          ),
        ],
      ),
    );
    return [
      const SizedBox(height: 24),
      check(
        1,
        "Is this phone on the router's Wi-Fi?",
        "Mobile data can't reach ${address ?? 'the router'}",
      ),
      check(2, 'Is the router on?', 'The lights on the front should be lit'),
      const SizedBox(height: 24),
      FilledButton(
        onPressed: onRefresh,
        style: FilledButton.styleFrom(
          backgroundColor: ks.tx,
          foregroundColor: ks.bg,
          minimumSize: const Size(double.infinity, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Text('Try again', style: KeystoneType.bodyStrong(ks.bg)),
      ),
      if (onOpenWifiSettings != null) ...[
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: onOpenWifiSettings,
          style: FilledButton.styleFrom(
            backgroundColor: ks.tint,
            foregroundColor: ks.tx,
            minimumSize: const Size(double.infinity, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          icon: const Icon(LucideIcons.wifi, size: 20),
          label: Text(
            'Open Wi-Fi settings',
            style: KeystoneType.bodyStrong(ks.tx),
          ),
        ),
      ],
    ];
  }

  Widget _topBar(KeystoneColors ks, bool risen) => Row(
    children: [
      _MiniRouter(
        shown: risen && !status.unreachable,
        child: RouterDrawing(model: model, lights: lights, width: 18),
      ),
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: onRouterMenu,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              foregroundColor: ks.tx,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    routerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KeystoneType.bodyStrong(
                      ks.tx,
                    ).copyWith(fontSize: 17),
                  ),
                ),
                Icon(LucideIcons.chevronDown, size: 20, color: ks.mu),
              ],
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: 'Settings',
        onPressed: onSettings,
        icon: Icon(LucideIcons.settings, color: ks.mu, size: 22),
      ),
    ],
  );

  Widget _problem(KeystoneColors ks) => Container(
    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
    decoration: BoxDecoration(
      color: ks.node,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: ks.line),
    ),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: Text(status.tip!, style: KeystoneType.body(ks.tx2)),
        ),
        FilledButton(
          onPressed: onAction,
          style: FilledButton.styleFrom(
            backgroundColor: ks.tx,
            foregroundColor: ks.bg,
            minimumSize: const Size(44, 44),
            shape: const StadiumBorder(),
          ),
          child: Text(
            _actionLabel(status.action),
            style: KeystoneType.bodyStrong(ks.bg).copyWith(fontSize: 14),
          ),
        ),
      ],
    ),
  );

  static String _actionLabel(HomeAction? a) => switch (a) {
    HomeAction.findSpot => 'Find a spot',
    HomeAction.openModem => 'Check the modem',
    null => 'Open',
  };

  Widget _speed(KeystoneColors ks) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Right now',
        style: KeystoneType.bodyStrong(ks.tx2).copyWith(fontSize: 15),
      ),
      ...[
        const SizedBox(height: 14),
        SizedBox(
          height: 64,
          child: SpeedChart(down: downHistory, up: upHistory),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          children: [
            Text('— Download', style: KeystoneType.caption(ks.ac)),
            Text('··· Upload', style: KeystoneType.caption(ks.mu)),
          ],
        ),
      ],
    ],
  );

  Widget _usage(KeystoneColors ks, WanUsage u) {
    final downShare = u.total == 0 ? 0.5 : u.down / u.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Data used',
          style: KeystoneType.bodyStrong(ks.tx2).copyWith(fontSize: 15),
        ),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: sizeWords(u.total),
                style: KeystoneType.bodyStrong(ks.tx),
              ),
              TextSpan(
                text: ' since the internet came up ${onlineFor(u.seconds)} ago',
              ),
            ],
          ),
          style: KeystoneType.body(ks.tx2),
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                Expanded(
                  flex: (downShare * 1000).round().clamp(1, 999),
                  child: ColoredBox(
                    key: const Key('usage-down'),
                    color: ks.ac,
                    child: const SizedBox.expand(),
                  ),
                ),
                const SizedBox(width: 2),
                Expanded(
                  flex: ((1 - downShare) * 1000).round().clamp(1, 999),
                  child: ColoredBox(
                    color: ks.mu,
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            Text(
              '${sizeWords(u.down)} down',
              style: KeystoneType.caption(ks.ac),
            ),
            Text('${sizeWords(u.up)} up', style: KeystoneType.caption(ks.tx2)),
            if (u.seconds > 0)
              Text(() {
                final mbs = prefs.unit == SpeedUnit.mbs;
                final v = mbs ? u.averageMbps / 8 : u.averageMbps;
                final n = v.toStringAsFixed(v < 1 ? 2 : 1);
                return 'Averaged $n ${mbs ? 'MB/s' : 'Mbps'}';
              }(), style: KeystoneType.caption(ks.mu)),
          ],
        ),
      ],
    );
  }

  String? _signalWord() {
    if (status.unreachable || status.internet == LinkState.down) return null;
    return switch (signal?.rsrpQuality) {
      SignalQuality.fair => 'fair',
      SignalQuality.poor => 'weak',
      _ => null,
    };
  }

  Widget _box(KeystoneColors ks, Widget child, {EdgeInsets? padding}) =>
      Container(
        padding: padding ?? const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: ks.sheet,
          border: Border.all(color: ks.line),
          borderRadius: BorderRadius.circular(16),
        ),
        child: child,
      );

  Widget _stats(KeystoneColors ks) {
    final mbs = prefs.unit == SpeedUnit.mbs;
    String speed(double v) {
      final x = mbs ? v / 8 : v;
      return x >= 100 ? x.toStringAsFixed(0) : x.toStringAsFixed(1);
    }

    final unit = mbs ? 'MB/s' : 'Mbps';
    final plan = dataPlan;
    final words = plan == null ? null : sizeWords(plan.used).split(' ');
    Widget col(String label, String value, String unit, [Widget? extra]) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: KeystoneType.caption(ks.mu)),
              const SizedBox(height: 4),
              Text.rich(
                TextSpan(
                  text: value,
                  children: [
                    TextSpan(
                      text: ' $unit',
                      style: KeystoneType.caption(ks.mu),
                    ),
                  ],
                ),
                style: KeystoneType.figures(
                  KeystoneType.sheetTitle(
                    ks.tx,
                  ).copyWith(fontSize: 22, fontWeight: FontWeight.w500),
                ),
              ),
              ?extra,
            ],
          ),
        );
    return _box(
      ks,
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          col('Down now', speed(downMbps), unit),
          col('Up now', speed(upMbps), unit),
          if (words != null)
            col(
              'This month',
              words.first,
              words.skip(1).join(' '),
              plan!.kind == PlanKind.none && onDataPlan != null
                  ? GestureDetector(
                      onTap: onDataPlan,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Set a plan',
                          style: KeystoneType.caption(ks.ac),
                        ),
                      ),
                    )
                  : null,
            ),
        ],
      ),
    );
  }

  Widget _header(
    KeystoneColors ks,
    String title,
    String link,
    VoidCallback? onTap,
  ) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: KeystoneType.bodyStrong(ks.tx2).copyWith(fontSize: 15),
          ),
        ),
        if (onTap != null)
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 36),
              padding: const EdgeInsets.only(left: 4),
              alignment: Alignment.centerRight,
            ),
            child: Text(link, style: KeystoneType.secondary(ks.ac)),
          ),
      ],
    ),
  );

  Widget _card(KeystoneColors ks, List<Widget> rows) => _box(
    ks,
    Column(
      children: [
        for (final (n, r) in rows.indexed) ...[
          if (n > 0) Divider(height: 1, color: ks.line),
          r,
        ],
      ],
    ),
    padding: const EdgeInsets.symmetric(horizontal: 16),
  );

  Widget _event(
    KeystoneColors ks,
    IconData icon,
    String title,
    String line,
    VoidCallback? onTap, {
    bool warn = false,
  }) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: warn ? ks.warn : ks.tx2),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: KeystoneType.body(
                    warn ? ks.warnTx : ks.tx,
                  ).copyWith(fontSize: 15),
                ),
                Text(line, style: KeystoneType.caption(ks.mu)),
              ],
            ),
          ),
          if (onTap != null)
            Icon(LucideIcons.chevronRight, size: 20, color: ks.mu),
        ],
      ),
    ),
  );

  Widget _health(KeystoneColors ks) {
    final mem = memPct;
    Widget col(String label, String value, [double? bar]) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: KeystoneType.caption(ks.mu)),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              children: [
                for (final m in RegExp(r'[\d.,]+|[^\d.,]+').allMatches(value))
                  TextSpan(
                    text: m[0],
                    style: m[0]!.contains(RegExp(r'\d'))
                        ? KeystoneType.figures(
                            KeystoneType.body(ks.tx).copyWith(fontSize: 17),
                          )
                        : KeystoneType.secondary(ks.tx2),
                  ),
              ],
            ),
          ),
          if (bar != null) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: bar.clamp(0, 1),
                minHeight: 4,
                backgroundColor: ks.line,
                color: bar >= 0.9
                    ? ks.bad
                    : bar >= 0.75
                    ? ks.warn
                    : ks.mu,
              ),
            ),
          ],
        ],
      ),
    );
    return _box(
      ks,
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (uptime case final u?) col('Router on for', onlineFor(u)),
          if (mem != null) ...[
            const SizedBox(width: 16),
            col('Memory', '${mem.round()}%', mem / 100),
          ],
          if (temp case final t?) ...[
            const SizedBox(width: 16),
            col('Temperature', '${t.round()} °C', t / 100),
          ],
        ],
      ),
    );
  }

  Widget? _beside() {
    final s = signal;
    if (!prefs.beside || s == null) return null;
    final r = SignalReadings(s, items: prefs.besideItems, onTap: onSignal);
    return r.isEmpty ? null : r;
  }

  Widget _picture(KeystoneColors ks, Widget? beside) {
    final problem = switch (status.internet) {
      LinkState.weak => ks.warn,
      LinkState.down => ks.bad,
      _ => null,
    };
    final s = signal;
    final up =
        status.internet == LinkState.ok || status.internet == LinkState.weak;
    final bars = beside == null && prefs.signalBars && up ? s?.bars : null;
    return HomeFlow(
      beside: beside,
      internetBars: bars,
      barsColor: bars == null || s!.rsrpQuality == SignalQuality.unknown
          ? null
          : s.rsrpQuality.fill(ks),
      layout: prefs.layout,
      flow: prefs.flow,
      devices: devices,
      more: math.max(0, status.devices - devices.length),
      internetLine: beside != null && up
          ? 'Mobile data'
          : bars == null
          ? status.internetLine
          : signalLine(s!) ?? status.internetLine,
      internetMbps: math.max(
        downMbps + upMbps,
        devices.fold(0.0, (s, d) => s + d.mbps),
      ),
      internetIcon: status.internet == LinkState.weak
          ? LucideIcons.radioTower
          : LucideIcons.globe,
      lights: lights,
      model: model,
      problem: problem,
      unknown: status.internet == LinkState.unknown,
      unreachable: status.unreachable,
      onInternet: onInternet,
      onRouter: onRouter,
      onMore: onDevices,
    );
  }
}

class _ShortcutButton extends StatelessWidget {
  const _ShortcutButton(this.s);
  final HomeShortcut s;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Material(
      color: ks.sheet,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: ks.line),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: s.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Icon(s.icon, size: 20, color: ks.tx),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  s.label,
                  maxLines: 2,
                  style: KeystoneType.body(ks.tx).copyWith(fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RisingRouter extends StatefulWidget {
  const _RisingRouter({
    required this.side,
    required this.top,
    required this.body,
    this.onRefresh,
  });

  final double side;
  final Widget Function(bool risen) top;
  final List<Widget> Function(GlobalKey routerKey) body;
  final Future<void> Function()? onRefresh;

  @override
  State<_RisingRouter> createState() => _RisingRouterState();
}

class _RisingRouterState extends State<_RisingRouter> {
  final _scroll = ScrollController();
  final _router = GlobalKey();
  final _list = GlobalKey();
  var _risen = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(
      () => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _check();
      }),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _check() {
    final list = _list.currentContext?.findRenderObject() as RenderBox?;
    final box = _router.currentContext?.findRenderObject() as RenderBox?;
    var risen = _scroll.offset > 0;
    if (risen && list != null && box != null && box.attached) {
      final y =
          box.localToGlobal(Offset.zero).dy -
          list.localToGlobal(Offset.zero).dy;
      risen = y + box.size.height < 0;
    }
    if (risen != _risen) setState(() => _risen = risen);
  }

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      key: _list,
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(widget.side, 0, widget.side, 24),
      children: widget.body(_router),
    );
    final refresh = widget.onRefresh;
    return Column(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.fromLTRB(widget.side, 8, widget.side, 0),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: _risen
                    ? context.ks.line
                    : context.ks.line.withValues(alpha: 0),
              ),
            ),
          ),
          child: widget.top(_risen),
        ),
        Expanded(
          child: refresh == null
              ? list
              : RefreshIndicator(onRefresh: refresh, child: list),
        ),
      ],
    );
  }
}

class _MiniRouter extends StatelessWidget {
  const _MiniRouter({required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final time = Duration(milliseconds: shown ? 240 : 180);
    final curve = shown ? const Cubic(.25, 1, .5, 1) : const Cubic(.4, 0, 1, 1);
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: still ? Duration.zero : time,
        curve: curve,
        width: shown ? 26 : 0,
        height: 44,
        alignment: Alignment.centerLeft,
        clipBehavior: Clip.none,
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          maxWidth: 26,
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: time,
            curve: curve,
            child: AnimatedSlide(
              offset: shown || still ? Offset.zero : const Offset(0, 0.25),
              duration: time,
              curve: curve,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

String agoShort(Duration d) {
  if (d.inMinutes < 1) return 'Just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}
