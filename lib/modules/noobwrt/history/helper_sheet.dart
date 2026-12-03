// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

import 'package:keystone/utils/app_update.dart';
import '../cellular/preferred_towers.dart';
import '../alerts/alerts_client.dart';
import '../noob_rpc.dart';
import 'fivegmodem_history.dart';
import 'helper_history.dart';
import 'helper_installer.dart';
import 'history_data.dart';
import 'history_merge.dart';
import 'history_screen.dart';

@immutable
class AddonText {
  const AddonText({
    required this.name,
    required this.about,
    required this.removeBody,
    this.aboutNew,
    this.retention = false,
  });
  final String name, about, removeBody;

  final String? aboutNew;
  final bool retention;
}

const signalHistoryText = AddonText(
  name: 'Signal history',
  about:
      'Adds a small background service to the router that keeps signal, line '
      'ping and data history. About 4 KB. You can remove it here any time.',
  aboutNew:
      'Adds a small background service to the router that keeps 7 days of '
      'signal, line ping and data history. About 4 KB. You can remove it here '
      'any time.',
  removeBody: 'History older than the last router restart will be lost.',
  retention: true,
);

const alertsText = AddonText(
  name: 'Alerts',
  about:
      'Watches the router for outages, weak signal, new devices and data use, '
      'and keeps a log for this app.',
  aboutNew:
      'Adds a small service to the router that watches for outages, weak '
      'signal, new devices and data use, and keeps a log for this app. Signal '
      'history is installed with it if it is not there yet.',
  removeBody:
      'Alerts stop. The log stays on the router in case you install it again.',
);

const devicesText = AddonText(
  name: 'Data per device',
  about:
      'Adds up the data each device uses in your billing period, on the '
      'router, so it keeps counting while this phone is away.',
  aboutNew:
      'Adds a small service to the router that adds up the data each device '
      'uses in your billing period. Signal history is installed with it if it '
      'is not there yet.',
  removeBody:
      'Counting stops. What was counted stays on the router in case you '
      'install it again.',
);

const agentText = AddonText(
  name: 'Faster screens',
  about:
      'Lets each screen load in one request instead of many, so Keystone is '
      'quicker and the router does less work. It adds no background service.',
  removeBody:
      'Keystone goes back to asking the router many times per screen. '
      'Everything still works, just slower.',
);

const agentPromptOffKey = 'agent_prompt_off';

const cellGuardText = AddonText(
  name: 'Cell guard',
  about:
      'Watches a cell lock. If the locked cell does not connect, is much worse '
      'than the one before, or stops working later, it removes the lock so '
      'the router does not stay offline.',
  aboutNew:
      'Adds a small service to the router that watches a cell lock and '
      'removes it if the cell does not connect, is much worse than the one '
      'before, or stops working later. Signal history is installed with it if '
      'it is not there yet.',
  removeBody: 'Locks are no longer watched.',
);

Future<void> showHelperSheet(
  BuildContext context,
  HelperInstaller helper, {
  AddonText text = signalHistoryText,
  List<(String, HelperInstaller)> dependents = const [],
}) => ksSheet<void>(context, (_) => _HelperSheet(helper, text, dependents));

class _HelperSheet extends StatefulWidget {
  const _HelperSheet(this.helper, this.text, this.dependents);
  final HelperInstaller helper;
  final AddonText text;
  final List<(String, HelperInstaller)> dependents;

  @override
  State<_HelperSheet> createState() => _HelperSheetState();
}

const _ubusWords = {
  'Invalid command',
  'Invalid argument',
  'Method not found',
  'Not found',
  'No data',
  'Timed out',
  'Not supported',
};

bool _denied(Object e) =>
    e is NoobRpcError &&
    (e.message == 'Permission denied' ||
        e.message == NoobRpcError.refused.message);

String _words(Object e) {
  if (_denied(e)) {
    return "Your router login can't do this. Sign in again or use an admin "
        'login.';
  }
  if (e is NoobRpcError && !_ubusWords.contains(e.message)) {
    return e.message;
  }
  return "Couldn't reach the router. Check you're on its Wi-Fi, then try again.";
}

class _HelperSheetState extends State<_HelperSheet> {
  bool _checking = true, _offline = false;
  String? _have, _routerError, _error, _working;
  HelperRelease? _rel, _stable;
  int? _keep, _max;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _routerError = null;
    });
    final h = widget.helper;
    final InstallState st;
    try {
      st = await h.status();
    } catch (e) {
      if (mounted) {
        setState(() {
          _checking = false;
          _routerError = _words(e);
        });
      }
      return;
    }
    if (st.phase != InstallPhase.idle &&
        (st.op == 'install' || st.op == 'remove')) {
      if (!mounted) return;
      setState(() => _checking = false);
      return _run(st.op);
    }
    final have = await h.installed();
    HelperRelease? rel;
    var offline = false;
    try {
      rel = await h.latestRelease();
    } catch (_) {
      offline = true;
    }
    HelperRelease? stable;
    if (have != null && isPreRelease(have)) {
      try {
        stable = await h.stableRelease();
      } catch (_) {}
    }
    final info = have == null || !widget.text.retention ? null : await h.info();
    final keep = info?['keep_days'], max = info?['max_days'];
    if (!mounted) return;
    setState(() {
      _keep = keep is int ? keep : null;
      _max = max is int ? max : 30;
      _checking = false;
      _have = have;
      _rel = rel;
      _stable = stable;
      _offline = offline;
    });
  }

  Future<void> _run(String op) async {
    final say = ScaffoldMessenger.of(context);
    setState(() {
      _working = op;
      _error = null;
    });
    String? error;
    try {
      await switch (op) {
        'remove' => widget.helper.remove(),
        'stable' => widget.helper.goBack(),
        _ => widget.helper.install(),
      };
    } catch (e) {
      error = _words(e);
    }
    final name = widget.text.name;
    final done = switch (op) {
      'remove' => '$name removed.',
      'stable' => '$name is back on the stable version.',
      _ => '$name installed.',
    };
    if (error == null || !mounted) {
      say.showSnackBar(SnackBar(content: Text(error ?? done)));
    }
    if (!mounted) return;
    setState(() {
      _working = null;
      _error = error;
    });
    await _check();
  }

  Future<void> _remove() async {
    final using = <String>[];
    for (final (name, d) in widget.dependents) {
      try {
        if (await d.installed() != null) using.add(name);
      } catch (_) {}
    }
    if (!mounted) return;
    if (using.isNotEmpty) {
      final it = using.length == 1 ? 'It needs' : 'They need';
      setState(
        () => _error =
            'Remove ${using.join(' and ')} first. $it '
            '${widget.text.name.toLowerCase()}.',
      );
      return;
    }
    final ok = await ksConfirm(
      context,
      title: 'Remove ${widget.text.name.toLowerCase()}?',
      body: widget.text.removeBody,
      action: 'Remove',
      danger: true,
    );
    if (ok && mounted) await _run('remove');
  }

  Future<void> _goBack(String to) async {
    final ok = await ksConfirm(
      context,
      title: 'Go back to $to?',
      body:
          'This replaces the beta with the stable version. Settings or '
          'history saved by the beta may be lost.',
      action: 'Go back',
    );
    if (ok && mounted) await _run('stable');
  }

  Future<void> _setKeep(int days) async {
    final cur = _keep;
    if (days == cur || _saving) return;
    if (cur != null && days < cur) {
      final ok = await ksConfirm(
        context,
        title: 'Keep only $days days?',
        body: 'Readings older than $days days are deleted now.',
        action: 'Keep $days days',
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    String? error;
    try {
      await widget.helper.setKeep(days);
    } catch (e) {
      error = _words(e);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = error;
      if (error == null) _keep = days;
    });
  }

  String _space(int days) {
    final mb = (days * 150).clamp(1024, 4096) / 1024;
    final text = mb.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
    return 'Up to $text MB on the router';
  }

  List<Widget> _retention(KeystoneColors ks) {
    final keep = _keep;
    if (keep == null) return const [];
    final max = _max ?? 30;
    final days = {
      for (final d in const [7, 14, 30])
        if (d <= max) d,
      keep,
    }.toList()..sort();
    return [
      IgnorePointer(
        ignoring: _saving,
        child: KsSegmented<int>(
          label: 'Keep history for',
          value: keep,
          options: [for (final d in days) (d, '$d days')],
          onChanged: _setKeep,
        ),
      ),
      const SizedBox(height: 8),
      Text(_space(keep), style: KeystoneType.secondary(ks.mu)),
      const SizedBox(height: 8),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.text.name, style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 8),
        Text(
          _have == null
              ? widget.text.aboutNew ?? widget.text.about
              : widget.text.about,
          style: KeystoneType.body(ks.tx2),
        ),
        const SizedBox(height: 16),
        ..._state(ks),
      ],
    );
  }

  Widget _progress(KeystoneColors ks, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const LinearProgressIndicator(minHeight: 2),
        const SizedBox(height: 10),
        Text(text, style: KeystoneType.secondary(ks.mu)),
      ],
    ),
  );

  Widget _retry() =>
      FilledButton(onPressed: _check, child: const Text('Try again'));

  List<Widget> _state(KeystoneColors ks) {
    if (_working != null) {
      return [
        _progress(
          ks,
          _working == 'remove'
              ? 'Removing from the router…'
              : 'Installing on the router. This can take a minute.',
        ),
      ];
    }
    if (_checking) return [_progress(ks, 'Checking the router…')];
    if (_routerError != null) {
      return [
        KsBanner(_routerError!, bad: true),
        const SizedBox(height: 16),
        _retry(),
      ];
    }
    final have = _have, rel = _rel, stable = _stable;
    return [
      if (have != null)
        Text(
          'Version $have${isPreRelease(have) ? ' (beta)' : ''}',
          style: KeystoneType.secondary(ks.mu),
        ),
      if (_error != null) KsBanner(_error!, bad: true),
      const SizedBox(height: 16),
      if (_offline) ...[
        Text("Couldn't reach GitHub", style: KeystoneType.body(ks.tx2)),
        const SizedBox(height: 12),
        _retry(),
      ] else if (have == null) ...[
        if (rel == null) ...[
          Text(
            "${widget.text.name} isn't published yet.",
            style: KeystoneType.body(ks.tx2),
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: rel == null ? null : () => _run('install'),
          child: const Text('Install'),
        ),
      ] else if (rel != null && isNewerVersion(rel.version, have))
        FilledButton(
          onPressed: () => _run('install'),
          child: Text('Update to ${rel.version}'),
        ),
      if (stable != null) ...[
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _goBack(stable.version),
          child: Text('Go back to stable ${stable.version}'),
        ),
      ],
      if (have != null) ..._retention(ks),
      if (have != null)
        TextButton(
          onPressed: _remove,
          child: Text('Remove', style: KeystoneType.body(ks.bad)),
        ),
    ];
  }
}

class HistoryRow extends ConsumerStatefulWidget {
  const HistoryRow({super.key, this.sources, this.helper});
  final List<HistorySource>? sources;
  final HelperInstaller? helper;

  @override
  ConsumerState<HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends ConsumerState<HistoryRow> {
  bool _busy = false;

  Future<void> _open() async {
    final bus = noobBus(ref);
    final write = ref.read(writeQueueProvider).run;
    final sources =
        widget.sources ?? [FiveGModemHistory(bus), HelperHistory(bus)];
    final helper = widget.helper ?? HelperInstaller(bus, write: write);
    setState(() => _busy = true);
    final now = DateTime.now();
    final first = loadHistory(
      sources,
      now.subtract(const Duration(hours: 24)),
      now,
    );
    var any = true;
    try {
      any = await first != null;
    } catch (e) {
      any = !_denied(e);
    }
    if (!mounted) return;
    if (!any) {
      setState(() => _busy = false);
      return showHelperSheet(context, helper);
    }
    var days = 7;
    try {
      final keep = (await helper.info())?['keep_days'];
      if (keep is int && keep > days) days = keep;
    } catch (_) {}
    if (!mounted) return;
    var reuse = true;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HistoryScreen(
          load: (from, to) {
            if (reuse) {
              reuse = false;
              return first;
            }
            return loadHistory(sources, from, to);
          },
          towers: PreferredTowers(bus, write: write),
          helper: helper,
          maxDays: days,
          outages: (from, to) => alertOutages(AlertsClient.of(bus), from, to),
        ),
      ),
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => KsRow(
    leading: const Icon(LucideIcons.chartLine),
    title: 'History',
    subtitle: 'Signal, line ping and data over time',
    trailing: _busy
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : null,
    onTap: _busy ? null : _open,
  );
}
