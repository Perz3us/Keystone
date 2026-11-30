import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/screens/wifi/channel_check.dart';
import 'package:keystone/screens/wifi/wifi_writer.dart';
import 'package:keystone/screens/wifi/wifi_ui.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';

Future<List<Map<String, dynamic>>> scanWifi(
  WifiWriter writer,
  String device,
) async => [
  for (final row in await writer.scan(device)) Map<String, dynamic>.from(row),
];

class ChannelCheckScreen extends StatefulWidget {
  const ChannelCheckScreen({
    super.key,
    required this.scan,
    required this.is5g,
    required this.current,
    required this.allowed,
  });

  final Future<List<Map<String, dynamic>>> Function() scan;
  final bool is5g;
  final int current;
  final Set<int> allowed;

  @override
  State<ChannelCheckScreen> createState() => _ChannelCheckScreenState();
}

class _ChannelCheckScreenState extends State<ChannelCheckScreen> {
  List<Map<String, dynamic>>? _found;
  Object? _error;
  int _round = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final round = ++_round;
    setState(() {
      _found = null;
      _error = null;
    });
    try {
      final rows = await widget.scan();
      if (mounted && round == _round) setState(() => _found = rows);
    } catch (e) {
      if (mounted && round == _round) setState(() => _error = e);
    }
  }

  @override
  Widget build(final BuildContext context) {
    final ks = context.ks;
    final found = _found;
    return KsPage(
      title: 'Check channels',
      onRefresh: _load,
      children: [
        if (_error != null)
          ..._failed(ks)
        else if (found == null) ...[
          gap(24),
          const Center(child: CircularProgressIndicator()),
          gap(16),
          Center(
            child: Text(
              'Listening for nearby networks…',
              style: KeystoneType.body(ks.mu),
            ),
          ),
        ] else
          ..._result(ks, found),
      ],
    );
  }

  List<Widget> _failed(KeystoneColors ks) {
    final unsupported = _error is ScanUnsupported;
    return [
      KsNote(
        unsupported
            ? "This router can't scan on this band"
            : "Couldn't scan. Check you're on the router's Wi-Fi and try again.",
        action: 'Try again',
        onAction: _load,
      ),
    ];
  }

  List<Widget> _result(KeystoneColors ks, List<Map<String, dynamic>> found) {
    final is5g = widget.is5g;
    final spread = channelLoads(found, is5g: is5g);
    final best = suggestChannel(
      spread,
      is5g: is5g,
      current: widget.current,
      allowed: widget.allowed,
    );
    final own = {for (final l in channelLoads(found, is5g: true)) l.channel: l};
    final channels = {
      ...own.keys,
      if (widget.current > 0) widget.current,
    }.toList()..sort();
    final same = best == widget.current;
    return [
      Text(
        same
            ? 'Channel $best is already the quietest'
            : 'Channel $best is the quietest',
        style: KeystoneType.sheetTitle(ks.tx),
      ),
      if (!same) ...[
        gap(6),
        Text(
          'Wi-Fi drops for a few seconds while it switches, and this phone '
          'joins again by itself.',
          style: KeystoneType.secondary(ks.mu),
        ),
        gap(12),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(best),
          child: Text('Use channel $best'),
        ),
      ],
      const KsSection('Nearby'),
      for (final c in channels)
        KsRow(
          title: 'Channel $c',
          subtitle: _line(own[c]),
          chevron: false,
          trailing: c == widget.current
              ? Text('Yours', style: KeystoneType.secondary(ks.ac))
              : null,
        ),
      if (own.isEmpty)
        const KsNote('No other networks heard')
      else if (!is5g)
        const KsNote('Networks up to two channels away get in the way too.'),
    ];
  }

  String _line(ChannelLoad? l) {
    if (l == null || l.networks == 0) return 'No networks';
    final count = l.networks == 1 ? '1 network' : '${l.networks} networks';
    return l.strongest == null
        ? count
        : '$count · strongest ${l.strongest} dBm';
  }
}
