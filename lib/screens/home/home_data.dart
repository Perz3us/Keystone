import 'package:flutter/material.dart';
import 'package:keystone/background/widget_data.dart';
import 'package:keystone/background/widget_lines.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/noobwrt/datacap/data_plan.dart';
import 'package:keystone/modules/noobwrt/modem/signal_overview.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/stats/wan_usage.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String dayMonth(DateTime d) {
  final month = _months[d.month - 1];
  return '${d.day} $month';
}

List<String> dataLines(SimPlan p, DateTime now) {
  final cap = capStatus(p, now);
  final ceiling = cap.limit;
  final counted = p.since;
  if (ceiling == null) {
    final amount = sizeWords(p.used);
    if (counted != null) return ['$amount since ${dayMonth(counted)}'];
    final first = p.periodStart;
    return [
      first.day == 1
          ? '$amount this month'
          : '$amount since ${dayMonth(first)}',
    ];
  }
  final allowance = p.allowanceGb;
  final nextPeriod = p.periodEnd.add(const Duration(days: 1));
  final resets = 'resets ${dayMonth(nextPeriod)}';
  final partial = counted == null ? null : 'Counted since ${dayMonth(counted)}';
  final exhausted = p.used >= ceiling;
  if (p.kind == PlanKind.fairuse) {
    if (exhausted) return ['Past the $allowance GB fair-use limit · $resets'];
    final gb = (p.used / 1e9).toStringAsFixed(1);
    return ['$gb of $allowance GB before it slows down', ?partial];
  }
  if (exhausted) return ['Data used up · $resets'];
  final share = (p.used * 100 / ceiling).floor();
  final left = cap.daysLeft;
  final runsOut = cap.runsOutOn;
  return [
    '$share% used · ${left == 1 ? '1 day' : '$left days'} left',
    if (runsOut != null) 'At this rate it runs out on ${dayMonth(runsOut)}',
    ?partial,
  ];
}

WidgetSnapshot? homeSnapshot(
  String routerName,
  HomeStatus status, {
  int? bars,
  SimPlan? plan,
  SignalOverview? signal,
  required DateTime now,
}) {
  final link = status.internet;
  if (link == LinkState.unknown) return null;
  String? radio;
  if (signal != null) {
    final names = signal.active.map((c) => shortBand(c.band)).toList();
    int? whole(String? text) => double.tryParse(text ?? '')?.round();
    radio = signalLine(
      bands: names,
      rsrp: whole(signal.rsrp),
      sinr: whole(signal.sinr),
    );
  }
  final summary = plan == null ? null : dataLines(plan, now);
  final widgetTable = dataWidgetLines(plan, now);
  return WidgetSnapshot(
    routerName: routerName,
    online: link != LinkState.down,
    bars: bars,
    dataLine: summary?.first,
    data: widgetTable,
    signal: radio,
    at: now,
  );
}

class HomeDataLine extends StatelessWidget {
  const HomeDataLine({
    super.key,
    required this.plan,
    required this.now,
    required this.onTap,
  });

  final SimPlan plan;
  final DateTime now;
  final void Function()? onTap;

  Color _lead(KeystoneColors ks) {
    final cap = capStatus(plan, now).limit;
    if (cap == null || plan.used < cap) return ks.tx2;
    return plan.kind == PlanKind.capped ? ks.bad : ks.warnTx;
  }

  @override
  Widget build(BuildContext ctx) {
    final ks = ctx.ks;
    final rows = dataLines(plan, now);
    final accent = KeystoneType.secondary(ks.ac);
    const figures = <FontFeature>[FontFeature.tabularFigures()];
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          alignment: Alignment.centerLeft,
          child: ListBody(
            children: [
              Text(
                rows.first,
                style: KeystoneType.body(
                  _lead(ks),
                ).copyWith(fontFeatures: figures),
              ),
              for (final more in rows.skip(1))
                Text(more, style: KeystoneType.secondary(ks.warnTx)),
              if (plan.kind == PlanKind.none)
                Text('Set your plan', style: accent),
            ],
          ),
        ),
      ),
    );
  }
}
