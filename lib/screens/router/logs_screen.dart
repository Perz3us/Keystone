import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/poll/visibility.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/home/home_status.dart';
import 'package:keystone/screens/router/router_source.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _lineChoices = [200, 500, 1000];
const _kinds = [(false, 'Router'), (true, 'Kernel')];
const _filters = [(false, 'Everything'), (true, 'Problems')];
const _menuTip = 'How much to show';

typedef Reload = Future<void> Function();

const _always = AlwaysScrollableScrollPhysics();
const _listPad = EdgeInsets.fromLTRB(20, 4, 20, 32);
const _linePad = EdgeInsets.symmetric(vertical: 8);
const _busy = Padding(
  padding: EdgeInsets.symmetric(vertical: 32),
  child: Center(child: CircularProgressIndicator()),
);

Widget _gap(double h) => SizedBox(height: h);

Widget _stack(List<Widget> kids) =>
    Column(crossAxisAlignment: CrossAxisAlignment.start, children: kids);
const _noTool = "The router doesn't have the tool that reads this log.";
const _noAccess = "This sign-in isn't allowed to read logs.";
const _slow = "The router didn't answer in time. Pull down to try again.";
const _plain = "Couldn't read the log";

String logProblemText(Object error) {
  if (error is! CoreError) return _plain;
  final agentCode = error.agentCode;
  return switch (error.kind) {
    CoreErrorKind.denied => _noAccess,
    CoreErrorKind.notFound || CoreErrorKind.methodMissing => _noTool,
    CoreErrorKind.agent
        when agentCode == AgentErrorCode.unsupported ||
            agentCode == AgentErrorCode.notFound =>
      _noTool,
    CoreErrorKind.timeout => _slow,
    CoreErrorKind.agent || CoreErrorKind.badReply => _plain,
    _ => '$_plain: ${error.message}',
  };
}

String? logSectionText(Map<String, SectionError> errors) {
  if (errors.isEmpty) return null;
  return switch (errors.values.first) {
    SectionError.denied => _noAccess,
    SectionError.missing => _noTool,
    SectionError.timeout => _slow,
    _ => _plain,
  };
}

ModuleQuery _logQuery(String kind, int lines) =>
    ModuleQuery('logs', params: {'kind': kind, 'lines': lines}, polls: false);

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});

  @override
  ConsumerState<LogsScreen> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<LogsScreen> {
  bool _kernel = false;
  int _lines = 200;
  final _held = <bool, List<LogLine>>{};

  Future<void> _copy(List<LogLine> loaded) async {
    final text = [
      for (final l in loaded) logCopyText(l, kernel: _kernel),
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ksSay(context, 'Copied ${loaded.length} lines.');
  }

  @override
  Widget build(BuildContext c) {
    final id = ref.watch(activeRouterIdProvider);
    final both = [
      moduleProvider((id, _logQuery('system', _lines))),
      moduleProvider((id, _logQuery('kernel', _lines))),
    ];
    final current = both[_kernel ? 1 : 0];
    ref.watch(both[_kernel ? 0 : 1]);
    final shown = ref.watch(current);
    final reply = shown.valueOrNull;
    final fresh = reply?.data?.logLines;
    if (fresh != null) _held[_kernel] = fresh;
    final loaded = fresh ?? _held[_kernel] ?? const <LogLine>[];
    final failed = shown.hasError;
    final ks = c.ks;
    return VisibleWhile(
      screen: 'module:logs',
      child: KsPage(
        title: 'Logs',
        actions: [
          PopupMenuButton<int>(
            tooltip: _menuTip,
            icon: Icon(LucideIcons.ellipsis, color: ks.mu),
            color: ks.sheet,
            onSelected: (n) => setState(() => _lines = n),
            itemBuilder: (_) => [
              for (final n in _lineChoices)
                CheckedPopupMenuItem(
                  value: n,
                  checked: n == _lines,
                  child: Text('Last $n lines'),
                ),
            ],
          ),
          IconButton(
            tooltip: 'Copy',
            icon: Icon(LucideIcons.copy, color: ks.mu),
            onPressed: loaded.isEmpty ? null : () => _copy(loaded),
          ),
        ],
        body: LogsView(
          kernel: _kernel,
          entries: loaded,
          loading: shown.isLoading && !shown.hasValue && loaded.isEmpty,
          problem: failed
              ? logProblemText(shown.error!)
              : logSectionText(reply?.errors ?? const {}),
          ageNote: failed && reply != null
              ? 'Updated ${onlineFor(DateTime.now().difference(reply.at).inSeconds)} ago.'
              : null,
          onKernel: (value) => setState(() => _kernel = value),
          onRefresh: () => ref.read(current.notifier).refresh(),
        ),
      ),
    );
  }
}

class LogsView extends StatefulWidget {
  const LogsView({
    super.key,
    required this.kernel,
    required this.entries,
    required this.onKernel,
    this.loading = false,
    this.problem,
    this.ageNote,
    this.onRefresh,
  });

  final bool kernel;
  final List<LogLine> entries;
  final void Function(bool) onKernel;
  final bool loading;
  final String? problem;
  final String? ageNote;
  final Reload? onRefresh;

  @override
  State<LogsView> createState() => _LogsListState();
}

class _LogsListState extends State<LogsView> {
  String _search = '';
  bool _problemsOnly = false;

  List<LogLine> _newestFirst() {
    final needle = _search.trim().toLowerCase();
    final kernel = widget.kernel;
    bool keep(LogLine line) {
      if (_problemsOnly && !isProblem(logLevelOf(line, kernel: kernel))) {
        return false;
      }
      return needle.isEmpty ||
          logCopyText(line, kernel: kernel).toLowerCase().contains(needle);
    }

    return widget.entries.reversed.where(keep).toList();
  }

  Widget _controls(BuildContext context) {
    final mu = KeystoneType.caption(context.ks.mu);
    final problem = widget.problem;
    final age = widget.ageNote;
    return _stack([
      const KsTitle('Logs'),
      KsChips<bool>(
        options: _kinds,
        selected: widget.kernel,
        onSelected: (k) {
          if (k != widget.kernel) widget.onKernel(k);
        },
      ),
      _gap(12),
      KsSearchField(
        hint: 'Search the log',
        onChanged: (v) => setState(() => _search = v),
      ),
      _gap(8),
      KsChips<bool>(
        options: _filters,
        selected: _problemsOnly,
        onSelected: (v) => setState(() => _problemsOnly = v),
      ),
      _gap(8),
      if (problem != null) KsNote(problem),
      if (age != null) Text(age, style: mu),
    ]);
  }

  Widget? _placeholder(int shown) {
    if (widget.loading) {
      return _busy;
    }
    final empty = widget.entries.isEmpty;
    if (shown > 0 || (empty && widget.problem != null)) return null;
    return KsNote(empty ? 'The log is empty.' : 'Nothing matches.');
  }

  Widget _line(BuildContext context, LogLine line) {
    final ks = context.ks;
    final kernel = widget.kernel;
    final level = logLevelOf(line, kernel: kernel);
    final caption = logCaption(line, kernel: kernel);
    final bodyStyle = KeystoneType.secondary(ks.tx);
    final tone = level.index <= LogLevel.error.index
        ? ks.bad
        : level == LogLevel.warning
        ? ks.warn
        : ks.line;
    return Container(
      padding: _linePad,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ks.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: 10),
            child: KsDot(tone, size: 7),
          ),
          Expanded(
            child: _stack([
              Text(logBody(line, kernel: kernel), style: bodyStyle),
              if (caption.isNotEmpty)
                Text(caption, style: KeystoneType.caption(ks.mu)),
            ]),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final lines = _newestFirst();
    final placeholder = _placeholder(lines.length);
    final head = placeholder == null ? 1 : 2;
    final list = ListView.builder(
      physics: _always,
      padding: _listPad,
      itemCount: head + lines.length,
      itemBuilder: (context, i) {
        if (i == 0) return _controls(context);
        if (i < head) return placeholder!;
        return _line(context, lines[i - head]);
      },
    );
    final refresh = widget.onRefresh;
    return refresh == null
        ? list
        : RefreshIndicator(onRefresh: refresh, child: list);
  }
}
