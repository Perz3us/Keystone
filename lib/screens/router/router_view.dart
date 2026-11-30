import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/router/router_lights.dart';
import 'package:keystone/screens/router/light_meanings.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:keystone/widgets/keystone/router_drawing.dart';
import 'package:keystone/widgets/keystone/speed_chart.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _pagePad = EdgeInsets.fromLTRB(20, 0, 20, 24);
const _r3 = BorderRadius.all(Radius.circular(3));
const _moreIcon = LucideIcons.ellipsis;
const _chevron = LucideIcons.chevronRight;
const _logoWidth = 64.0;
const _nightMin = BoxConstraints(minHeight: 56);
const _nightPad = EdgeInsets.only(top: 14, bottom: 8);
const _barPad = EdgeInsets.only(bottom: 14);

Widget _gapW(double w) => SizedBox(width: w);

Widget _top(List<Widget> kids) =>
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: kids);

BoxDecoration _underline(Color c) => BoxDecoration(
  border: Border(bottom: BorderSide(color: c)),
);

Widget _gap(double h) => SizedBox(height: h);

Widget _text(String s, TextStyle Function(Color) style, Color c) =>
    Text(s, style: style(c));

Widget _stack(List<Widget> kids) =>
    Column(crossAxisAlignment: CrossAxisAlignment.start, children: kids);

EdgeInsets _v(double n) => EdgeInsets.symmetric(vertical: n);

const _restartBody =
    'Everything loses the internet for about a minute while it starts up '
    'again.';
const _noLights = "Keystone can't read this router's lights.";
const _chartKey = 'Processor, solid · memory, dotted · since you opened this';
const _nightTitle = 'Lights at night';
const _nightHint = 'Turn them off at night in Router Tools';

class RouterGauge {
  const RouterGauge(this.label, this.value, this.fraction, {this.detail});

  final String label;
  final String value;
  final double fraction;
  final String? detail;
}

const _groupOrder = ['Processor', 'Network engine', 'Wi-Fi', 'Modem', 'Other'];

const _groupWords = <String, List<String>>{
  'Wi-Fi': ['wcss', 'wi-fi', 'wifi', 'radio', 'phy', 'ath'],
  'Network engine': ['nss'],
  'Modem': ['modem', 'mdm', 'sdx', '5g', 'qmi'],
  'Processor': ['cpu', 'soc', 'cluster', 'apss', 'core', 'tsens'],
};

String _groupOf(String sensor) {
  final lower = sensor.toLowerCase();
  for (final entry in _groupWords.entries) {
    if (entry.value.any(lower.contains)) return entry.key;
  }
  return 'Other';
}

List<(String, String)> temperatureGroups(List<(String, double)> readings) {
  final hottest = <String, double>{};
  for (final (sensor, celsius) in readings) {
    hottest.update(
      _groupOf(sensor),
      (old) => celsius > old ? celsius : old,
      ifAbsent: () => celsius,
    );
  }
  return [
    for (final group in _groupOrder)
      if (hottest.containsKey(group)) (group, '${hottest[group]!.round()}°C'),
  ];
}

class RouterView extends StatelessWidget {
  const RouterView({
    super.key,
    required this.name,
    this.model,
    this.firmware,
    this.upLine,
    required this.lights,
    required this.rows,
    this.onReboot,
    this.onNightLights,
    this.health = const [],
    this.temps = const [],
    this.storage = const [],
    this.cpuSamples = const <double>[],
    this.memSamples = const <double>[],
    this.onLogs,
    this.onPowerOptions,
    this.note,
    this.onRefresh,
  });

  final String name;
  final String? model;
  final String? firmware;
  final String? upLine;
  final RouterLights lights;
  final List<LightRow> rows;
  final void Function()? onReboot;
  final void Function()? onNightLights;
  final List<RouterGauge> health;
  final List<(String, String)> temps;
  final List<RouterGauge> storage;
  final List<double> cpuSamples;
  final List<double> memSamples;
  final void Function()? onLogs;
  final void Function()? onPowerOptions;
  final String? note;
  final Future<void> Function()? onRefresh;

  bool get _hasChart => cpuSamples.length > 1;

  @override
  Widget build(BuildContext c) {
    final list = ListView(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: _pagePad,
      children: [
        _menu(c),
        _header(c),
        _gap(28),
        ..._lightSection(c),
        if (health.isNotEmpty) ..._healthSection(c),
        if (storage.isNotEmpty) ..._block(c, 'Storage', storage.map(_Bar.new)),
        if (onNightLights != null) _nightRow(c),
      ],
    );
    final refresh = onRefresh;
    return refresh == null
        ? list
        : RefreshIndicator(onRefresh: refresh, child: list);
  }

  Widget _menu(BuildContext c) {
    final ks = c.ks;
    final choices = <String, void Function()?>{
      'Restart router': onReboot == null ? null : () => _askRestart(c),
      'Other firmware or power off': onPowerOptions,
      'Logs': onLogs,
    };
    final shown = [
      for (final e in choices.entries)
        if (e.value != null) e,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: PopupMenuButton<void Function()>(
        tooltip: 'More',
        icon: Icon(_moreIcon, color: ks.mu),
        color: ks.sheet,
        onSelected: (run) => run(),
        itemBuilder: (_) => [
          for (final e in shown)
            PopupMenuItem(
              value: e.value,
              child: _text(e.key, KeystoneType.body, ks.tx),
            ),
        ],
      ),
    );
  }

  Future<void> _askRestart(BuildContext c) async {
    final ks = c.ks;
    TextButton choice(BuildContext d, String label, bool yes, Color tone) {
      return TextButton(
        onPressed: () => Navigator.pop(d, yes),
        child: _text(label, KeystoneType.body, tone),
      );
    }

    final go = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        backgroundColor: ks.sheet,
        title: _text('Restart $name?', KeystoneType.sheetTitle, ks.tx),
        content: _text(_restartBody, KeystoneType.body, ks.tx2),
        actions: [
          choice(d, 'Cancel', false, ks.tx),
          choice(d, 'Restart', true, ks.bad),
        ],
      ),
    );
    if (go == true) onReboot?.call();
  }

  Widget _header(BuildContext c) {
    final ks = c.ks;
    return Row(
      children: [
        RouterDrawing(model: model, lights: lights, width: _logoWidth),
        _gapW(20),
        Expanded(
          child: _stack([
            _text(name, KeystoneType.title, ks.tx),
            for (final s in [firmware, upLine].whereType<String>())
              _text(s, KeystoneType.secondary, ks.mu),
            if (note != null) _text(note!, KeystoneType.caption, ks.mu),
          ]),
        ),
      ],
    );
  }

  List<Widget> _lightSection(BuildContext c) {
    final ks = c.ks;
    final lit = lights.anyLit;
    return [
      Row(
        children: [
          Expanded(
            child: _text('What the lights say', KeystoneType.bodyStrong, ks.tx),
          ),
          if (lit) ...[
            KsDot(ks.ok, size: 7),
            _gapW(6),
            _text('Live', KeystoneType.caption, ks.mu),
          ],
        ],
      ),
      _gap(6),
      if (lit)
        for (final row in rows) _LightLine(row)
      else
        Padding(
          padding: _v(16),
          child: _text(_noLights, KeystoneType.body, ks.mu),
        ),
    ];
  }

  List<Widget> _block(BuildContext c, String title, Iterable<Widget> body) {
    return [
      _gap(28),
      _text(title, KeystoneType.bodyStrong, c.ks.tx),
      _gap(10),
      ...body,
    ];
  }

  List<Widget> _healthSection(BuildContext c) {
    final ks = c.ks;
    return _block(c, 'Health', [
      ...health.map(_Bar.new),
      if (_hasChart) ...[
        SizedBox(
          height: 72,
          child: SpeedChart(max: 100, down: cpuSamples, up: memSamples),
        ),
        _gap(6),
        _text(_chartKey, KeystoneType.caption, ks.mu),
        _gap(8),
      ],
      if (temps.isNotEmpty) ...[
        _gap(10),
        _text('Temperature', KeystoneType.caption, ks.mu),
        _gap(2),
        for (final (label, value) in temps)
          Padding(
            padding: _v(6),
            child: Row(
              children: [
                Expanded(child: _text(label, KeystoneType.body, ks.tx)),
                _text(value, KeystoneType.secondary, _hot(ks, value)),
              ],
            ),
          ),
      ],
    ]);
  }

  Widget _nightRow(BuildContext c) {
    final ks = c.ks;
    return InkWell(
      onTap: onNightLights,
      child: ConstrainedBox(
        constraints: _nightMin,
        child: Padding(
          padding: _nightPad,
          child: Row(
            children: [
              Expanded(
                child: _stack([
                  _text(_nightTitle, KeystoneType.body, ks.tx),
                  _text(_nightHint, KeystoneType.caption, ks.mu),
                ]),
              ),
              Icon(_chevron, color: ks.mu),
            ],
          ),
        ),
      ),
    );
  }
}

const _ledColors = <LightColor, Color>{
  LightColor.green: KeystoneColors.ledGreen,
  LightColor.red: KeystoneColors.ledRed,
  LightColor.blue: KeystoneColors.ledBlue,
  LightColor.off: KeystoneColors.ledOff,
};

class _LightLine extends StatelessWidget {
  const _LightLine(this.row);

  final LightRow row;

  @override
  Widget build(BuildContext c) {
    final ks = c.ks;
    final swatch = Padding(
      padding: const EdgeInsets.only(top: 4),
      child: ClipRRect(
        borderRadius: _r3,
        child: SizedBox(
          width: 14,
          height: 10,
          child: ColoredBox(color: _ledColors[row.color]!),
        ),
      ),
    );
    return Container(
      padding: _v(10),
      decoration: _underline(ks.line),
      child: _top([
        swatch,
        _gapW(14),
        Expanded(
          child: _stack([
            _text(row.name, KeystoneType.body, ks.tx),
            _text(row.meaning, KeystoneType.caption, ks.mu),
          ]),
        ),
      ]),
    );
  }
}

// Same thresholds as Home's temperature bar.
Color _hot(KeystoneColors ks, String value) {
  final t = double.tryParse(value.replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;
  if (t >= 90) return ks.bad;
  return t >= 75 ? ks.warnTx : ks.mu;
}

class _Bar extends StatelessWidget {
  const _Bar(this.gauge);

  final RouterGauge gauge;

  Color _tone(KeystoneColors ks, double f) {
    if (f >= 0.9) return ks.bad;
    return f >= 0.75 ? ks.warn : ks.mu;
  }

  @override
  Widget build(BuildContext c) {
    final ks = c.ks;
    final f = gauge.fraction.clamp(0.0, 1.0);
    final track = LinearProgressIndicator(
      value: f,
      minHeight: 6,
      backgroundColor: ks.line,
      color: _tone(ks, f),
    );
    return Padding(
      padding: _barPad,
      child: _stack([
        Row(
          children: [
            Expanded(child: _text(gauge.label, KeystoneType.body, ks.tx)),
            _text(gauge.value, KeystoneType.secondary, ks.mu),
          ],
        ),
        _gap(6),
        ClipRRect(borderRadius: _r3, child: track),
        if (gauge.detail != null) ...[
          _gap(4),
          _text(gauge.detail!, KeystoneType.caption, ks.mu),
        ],
      ]),
    );
  }
}
