// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/services_system/restart_preset.dart';
import 'package:keystone/modules/noobwrt/history/helper_installer.dart';
import 'package:keystone/modules/noobwrt/history/helper_sheet.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';
import 'package:keystone/modules/services_system/screens/restart_sheet.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import '../services_models.dart';
import '../services_provider.dart';
import 'services_forms.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _days = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String cronWords(String expr) {
  final p = expr.trim().split(RegExp(r'\s+'));
  if (p.length != 5) return expr;
  final [m, h, dom, mon, dow] = p;
  final mi = int.tryParse(m), hi = int.tryParse(h);
  String at() =>
      'at ${hi.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}';
  if (m.startsWith('*/') &&
      h == '*' &&
      dom == '*' &&
      mon == '*' &&
      dow == '*') {
    return 'Every ${m.substring(2)} minutes';
  }
  if (m == '*' && h == '*' && dom == '*' && mon == '*' && dow == '*') {
    return 'Every minute';
  }
  if (mi != null && h == '*' && dom == '*' && mon == '*' && dow == '*') {
    return mi == 0 ? 'Every hour' : 'Every hour at :${m.padLeft(2, '0')}';
  }
  if (mi == null || hi == null || mon != '*') return expr;
  if (dom == '*' && dow == '*') return 'Every day ${at()}';
  if (dom == '*' && dow == '1-5') return 'Weekdays ${at()}';
  final di = int.tryParse(dow);
  if (dom == '*' && di != null && di >= 0 && di <= 7) {
    return 'Every ${_days[di]} ${at()}';
  }
  if (dow == '*' && dom == '1') return 'First of the month ${at()}';
  return expr;
}

String serviceLine(RouterService s) => [
  s.running ? 'Running' : 'Stopped',
  s.enabled ? 'starts with the router' : "doesn't start by itself",
].join(' · ');

ServicesNotifier _notifier(WidgetRef ref) =>
    ref.read(servicesProvider(ref.read(activeRouterIdProvider)).notifier);

ServicesState _watch(WidgetRef ref) =>
    ref.watch(servicesProvider(ref.watch(activeRouterIdProvider)));

List<Widget>? waitingRows(bool loading, String? error) {
  if (loading) {
    return const [
      Padding(
        padding: EdgeInsets.only(top: 48),
        child: Center(child: CircularProgressIndicator()),
      ),
    ];
  }
  if (error != null) return [KsNote("Couldn't read the router: $error")];
  return null;
}

Widget _visible(Widget child) =>
    VisibleWhile(screen: 'module:services', child: child);

class ServicesSystemScreen extends ConsumerWidget {
  const ServicesSystemScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = _watch(ref);
    final running = st.services.where((s) => s.running).length;
    final tasks = st.tasks;
    final jobs = tasks.where((j) => !j.off).length;
    final ddns = st.ddns;
    void open(Widget page) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));

    return _visible(
      KsPage(
        title: 'Services',
        subtitle: 'What runs on the router, and when',
        onRefresh: _notifier(ref).refresh,
        children:
            waitingRows(st.loading, st.error) ??
            [
              KsRow(
                leading: const Icon(LucideIcons.server),
                title: 'Router services',
                subtitle: '$running running of ${st.services.length}',
                onTap: () => open(const ServiceListScreen()),
              ),
              KsRow(
                leading: const Icon(LucideIcons.clock),
                title: 'Scheduled tasks',
                subtitle: tasks.isEmpty
                    ? 'None'
                    : [
                        '$jobs on',
                        if (tasks.length > jobs) '${tasks.length - jobs} off',
                      ].join(' · '),
                onTap: () => open(const CronScreen()),
              ),
              KsRow(
                leading: const Icon(LucideIcons.globe),
                title: 'Dynamic DNS',
                subtitle: !ddns.installed
                    ? 'Not installed. Keeps a web address pointing at your router.'
                    : !ddns.on
                    ? 'Off'
                    : '${ddns.names.where((i) => i.enabled).length} on',
                onTap: () => open(const DdnsScreen()),
              ),
            ],
      ),
    );
  }
}

const _vital = {
  'network',
  'firewall',
  'rpcd',
  'uhttpd',
  'dropbear',
  'dnsmasq',
  'odhcpd',
  'boot',
  'done',
  'umount',
};

class ServiceListScreen extends ConsumerStatefulWidget {
  const ServiceListScreen({super.key});

  @override
  ConsumerState<ServiceListScreen> createState() => _ServiceListScreenState();
}

class _ServiceListScreenState extends ConsumerState<ServiceListScreen> {
  String _q = '';

  Future<void> _act(RouterService s, String action) async {
    if (action == 'stop' || action == 'disable') {
      final ok = await ksConfirm(
        context,
        title: action == 'stop' ? 'Stop ${s.name}?' : 'Keep ${s.name} off?',
        body: _vital.contains(s.name)
            ? 'The router needs this to work. It can cut off the internet '
                  'or this app, and you may have to restart the router by '
                  'hand to get it back.'
            : action == 'stop'
            ? 'Anything that needs it stops working until it starts again.'
            : "It won't start the next time the router starts.",
        action: action == 'stop' ? 'Stop' : 'Keep off',
        danger: true,
      );
      if (!ok || !mounted) return;
    }
    final good = await _notifier(ref).act(s, action);
    if (!mounted) return;
    if (!good) ksSay(context, notDone);
  }

  void _sheet(RouterService s) => ksSheet<void>(context, (c) {
    final ks = c.ks;
    void go(String a) {
      Navigator.pop(c);
      _act(s, a);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.name, style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 4),
        Text(serviceLine(s), style: KeystoneType.secondary(ks.mu)),
        const SizedBox(height: 12),
        if (s.running) ...[
          KsRow(title: 'Restart', chevron: false, onTap: () => go('restart')),
          KsRow(
            title: 'Stop',
            danger: true,
            chevron: false,
            onTap: () => go('stop'),
          ),
        ] else
          KsRow(title: 'Start', chevron: false, onTap: () => go('start')),
        KsRow(
          title: s.enabled
              ? "Don't start with the router"
              : 'Start with the router',
          chevron: false,
          onTap: () => go(s.enabled ? 'disable' : 'enable'),
        ),
      ],
    );
  });

  @override
  Widget build(BuildContext context) {
    final st = _watch(ref);
    final shown =
        st.services
            .where((s) => s.name.toLowerCase().contains(_q.toLowerCase()))
            .toList()
          ..sort((a, b) {
            if (a.running != b.running) return a.running ? -1 : 1;
            return a.name.compareTo(b.name);
          });
    return _visible(
      KsPage(
        title: 'Router services',
        back: 'Services',
        subtitle: 'Programs that run in the background',
        onRefresh: _notifier(ref).refresh,
        children:
            waitingRows(st.loading, st.error) ??
            [
              KsSearchField(
                hint: 'Find a service',
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 8),
              for (final s in shown)
                KsRow(
                  leading: KsDot(s.running ? context.ks.ok : context.ks.line),
                  title: s.name,
                  subtitle: serviceLine(s),
                  chevron: false,
                  onTap: () => _sheet(s),
                  trailing: st.pending.contains(s.name)
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                ),
              if (shown.isEmpty)
                Text(
                  'Nothing matches.',
                  style: KeystoneType.body(context.ks.mu),
                ),
            ],
      ),
    );
  }
}

class CronScreen extends ConsumerStatefulWidget {
  const CronScreen({super.key});

  @override
  ConsumerState<CronScreen> createState() => _CronScreenState();
}

class _CronScreenState extends ConsumerState<CronScreen> {
  List<CronLine> _all() =>
      ref.read(servicesProvider(ref.read(activeRouterIdProvider))).cron;

  Future<void> _write(List<CronLine> lines) async {
    final good = await _notifier(ref).saveCron(lines);
    if (!mounted || good) return;
    ksSay(context, notTaken);
  }

  Future<void> _edit([CronLine? old]) async {
    final line = await ksSheet<CronLine>(
      context,
      (c) => _CronForm(existing: old),
    );
    if (line == null || !mounted) return;
    await _write([
      for (final j in _all()) identical(j, old) ? line : j,
      if (old == null) line,
    ]);
  }

  Future<void> _restart() async {
    final guarded = await _notifier(ref).exists(restartGuard);
    if (!mounted) return;
    final all = _all();
    final current = all.where((j) => isRestartPreset(j.raw)).firstOrNull;
    await ksSheet<void>(
      context,
      (c) => RestartForm(
        guarded: guarded,
        current: current?.raw,
        onInstall: () {
          Navigator.of(c).pop();
          showHelperSheet(
            context,
            HelperInstaller(
              noobBus(ref),
              write: ref.read(writeQueueProvider).run,
            ),
          );
        },
        onSave: (line) async {
          await _write([
            for (final j in all)
              if (!isRestartPreset(j.raw)) j,
            if (line != null) CronLine.parse(line),
          ]);
          if (c.mounted) Navigator.of(c).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final st = _watch(ref);
    final busy = st.cronBusy;
    final all = st.cron;
    final tasks = st.tasks;
    final restart = tasks
        .map((j) => j.off ? null : readRestartPreset(j.raw))
        .nonNulls
        .firstOrNull;
    return _visible(
      KsPage(
        title: 'Scheduled tasks',
        back: 'Services',
        subtitle: 'Commands the router runs on a timer',
        onRefresh: _notifier(ref).refresh,
        children:
            waitingRows(st.loading, st.error) ??
            [
              if (tasks.isEmpty)
                Text(
                  'None yet. For example, restart the Wi-Fi every night at '
                  '${const TimeOfDay(hour: 4, minute: 0).format(context)}.',
                  style: KeystoneType.body(ks.mu),
                ),
              for (final j in tasks)
                if (!isRestartPreset(j.raw))
                  KsRow(
                    title: j.expression.isEmpty
                        ? j.raw
                        : cronWords(j.expression),
                    subtitle: j.command,
                    subtitleLines: 2,
                    chevron: false,
                    onTap: busy ? null : () => _edit(j),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: !j.off,
                          onChanged: busy
                              ? null
                              : (on) => _write([
                                  for (final x in all)
                                    identical(x, j) ? x.turned(on) : x,
                                ]),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          icon: Icon(LucideIcons.x, color: ks.mu),
                          onPressed: busy
                              ? null
                              : () async {
                                  final ok = await ksConfirm(
                                    context,
                                    title: 'Remove this task?',
                                    body: j.command,
                                    action: 'Remove',
                                    danger: true,
                                  );
                                  if (ok && mounted) {
                                    await _write([
                                      for (final x in all)
                                        if (!identical(x, j)) x,
                                    ]);
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
              KsRow(
                title: 'Restart every night',
                subtitle: restart == null
                    ? 'Off'
                    : '${restart.target == RestartTarget.modem ? 'Modem' : 'Router'} at '
                          '${TimeOfDay(hour: restart.hour, minute: restart.minute).format(context)}',
                leading: Icon(LucideIcons.rotateCcw, color: ks.mu),
                onTap: busy ? null : _restart,
              ),
              KsRow(
                title: 'Add a task',
                leading: Icon(LucideIcons.plus, color: ks.mu),
                onTap: busy ? null : () => _edit(),
              ),
            ],
      ),
    );
  }
}

class _CronForm extends StatefulWidget {
  const _CronForm({this.existing});
  final CronLine? existing;

  @override
  State<_CronForm> createState() => _CronFormState();
}

class _CronFormState extends State<_CronForm> {
  late final _expr = TextEditingController(
    text: widget.existing?.expression ?? '0 4 * * *',
  );
  late final _cmd = TextEditingController(text: widget.existing?.command ?? '');
  String? _err;

  @override
  void dispose() {
    _expr.dispose();
    _cmd.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final preset = cronPresets.where((p) => p == _expr.text.trim()).firstOrNull;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.existing == null ? 'Add a task' : 'Change the task',
          style: KeystoneType.sheetTitle(ks.tx),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in cronPresets)
              ChoiceChip(
                label: Text(cronWords(p)),
                selected: preset == p,
                onSelected: (_) => setState(() {
                  _expr.text = p;
                  _err = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        KsField(
          label: 'When (cron)',
          controller: _expr,
          help: preset == null ? cronWords(_expr.text) : null,
          onChanged: (_) => setState(() => _err = null),
        ),
        KsField(
          label: 'Command',
          controller: _cmd,
          hint: 'wifi reload',
          onChanged: (_) => setState(() {}),
        ),
        if (_err != null) KsBanner(_err!, bad: true),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _cmd.text.trim().isEmpty
              ? null
              : () {
                  final e = cronProblem(_expr.text);
                  if (e != null) {
                    setState(() => _err = e);
                    return;
                  }
                  final expr = _expr.text
                      .trim()
                      .split(RegExp(r'\s+'))
                      .join(' ');
                  final cmd = _cmd.text.trim().replaceAll(
                    RegExp(r'[\r\n]+'),
                    ' ',
                  );
                  final off = widget.existing?.off ?? false;
                  Navigator.pop(
                    context,
                    CronLine.parse('${off ? '# ' : ''}$expr $cmd'),
                  );
                },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class DdnsScreen extends ConsumerStatefulWidget {
  const DdnsScreen({super.key});

  @override
  ConsumerState<DdnsScreen> createState() => _DdnsScreenState();
}

class _DdnsScreenState extends ConsumerState<DdnsScreen> {
  Future<void> _say(Future<String?> work) async {
    final fail = await work;
    if (fail != null && mounted) ksSay(context, fail);
  }

  void _edit([DdnsName? n]) {
    final notifier = _notifier(ref);
    final id = ref.read(activeRouterIdProvider);
    ksFormRoute<void>(
      context,
      DdnsEditDialog(
        editing: n,
        newName: ref.read(servicesProvider(id)).ddns.freeName(),
        links: linksOf(ref.read(networkProvider(id)).valueOrNull?.data),
        readPassword: n == null ? null : () => notifier.password(n.name),
        onSave: (d, keep) => notifier.saveName(d, keepPassword: keep),
        onTest: notifier.test,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final st = _watch(ref);
    final d = st.ddns;
    final busy = st.ddnsBusy;
    final notifier = _notifier(ref);
    return _visible(
      KsPage(
        title: 'Dynamic DNS',
        back: 'Services',
        subtitle: 'A web address that follows your changing internet address',
        onRefresh: notifier.refresh,
        children:
            waitingRows(st.loading, st.error) ??
            [
              if (!d.installed) ...[
                Text(
                  'Mobile and home internet addresses change now and then. Dynamic '
                  'DNS tells a name service (like DuckDNS or No-IP) each new one, '
                  'so a name such as myhome.duckdns.org always reaches you.',
                  style: KeystoneType.body(ks.tx2),
                ),
                const SizedBox(height: 8),
                Text(
                  'It needs a small add-on (ddns-scripts).',
                  style: KeystoneType.secondary(ks.mu),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy ? null : () => _say(notifier.install()),
                  child: Text(busy ? 'Installing…' : 'Install it'),
                ),
              ] else ...[
                KsSwitchRow(
                  leading: const Icon(LucideIcons.globe),
                  title: 'Dynamic DNS',
                  subtitle: d.on ? 'On' : 'Off',
                  value: d.on,
                  busy: busy,
                  onChanged: (v) => _say(notifier.switchDdns(v)),
                ),
                const KsSection('Names'),
                if (d.names.isEmpty)
                  Text('None yet.', style: KeystoneType.body(ks.mu)),
                for (final i in d.names)
                  KsRow(
                    title: i.title,
                    subtitle: nameLine(
                      i,
                      st.synced[i.name],
                      DateTime.now().millisecondsSinceEpoch ~/ 1000,
                    ),
                    onTap: busy ? null : () => _edit(i),
                    chevron: false,
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: Icon(LucideIcons.x, color: ks.mu),
                      onPressed: busy
                          ? null
                          : () async {
                              final ok = await ksConfirm(
                                context,
                                title: 'Remove ${i.title}?',
                                body:
                                    "The name stops following this router's address.",
                                action: 'Remove',
                                danger: true,
                              );
                              if (ok && mounted) {
                                await _say(notifier.removeName(i));
                              }
                            },
                    ),
                  ),
                KsRow(
                  title: 'Add a name',
                  leading: Icon(LucideIcons.plus, color: ks.mu),
                  onTap: busy ? null : () => _edit(),
                ),
              ],
            ],
      ),
    );
  }
}
