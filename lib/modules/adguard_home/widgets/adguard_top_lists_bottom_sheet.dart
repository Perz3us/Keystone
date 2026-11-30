// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/modules/adguard_home/data/agh_models.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class AdGuardTopListsBottomSheet extends StatefulWidget {
  const AdGuardTopListsBottomSheet({
    super.key,
    required this.stats,
    this.tab = 0,
  });

  final AghStats stats;
  final int tab;

  static Future<void> show(
    BuildContext context,
    AghStats stats, {
    int tab = 0,
  }) => ksSheet<void>(
    context,
    (_) => AdGuardTopListsBottomSheet(stats: stats, tab: tab),
  );

  @override
  State<AdGuardTopListsBottomSheet> createState() => _TopListsState();
}

class _TopListsState extends State<AdGuardTopListsBottomSheet> {
  final _search = TextEditingController();
  late int _tab = widget.tab;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _row(BuildContext context, AghTop item, int largest) {
    final ks = context.ks;
    return InkWell(
      onTap: () {
        Clipboard.setData(ClipboardData(text: item.name));
        ksSay(context, 'Copied ${item.name}.');
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KeystoneType.body(ks.tx),
                  ),
                ),
                Text('${item.count}', style: KeystoneType.address(ks.mu)),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: item.count / largest,
                minHeight: 4,
                backgroundColor: ks.line,
                valueColor: AlwaysStoppedAnimation(_tab == 0 ? ks.bad : ks.ac),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final stats = widget.stats;
    final tabs = [stats.topBlocked, stats.topQueried, stats.topClients];
    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final item in tabs[_tab])
        if (item.name.toLowerCase().contains(query)) item,
    ];
    final largest = tabs[_tab].fold(1, (m, t) => t.count > m ? t.count : m);
    return SizedBox(
      key: const Key('agh_top_lists_bottom_sheet'),
      height: MediaQuery.of(context).size.height * 0.75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Top activity',
                  style: KeystoneType.sheetTitle(ks.tx),
                ),
              ),
              IconButton(
                key: const Key('agh_top_lists_sheet_close_button'),
                tooltip: 'Close',
                icon: Icon(LucideIcons.x, color: ks.mu),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          KsChips<int>(
            options: [
              (0, 'Blocked · ${tabs[0].length}'),
              (1, 'Looked up · ${tabs[1].length}'),
              (2, 'Devices · ${tabs[2].length}'),
            ],
            selected: _tab,
            onSelected: (tab) => setState(() => _tab = tab),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('agh_top_lists_sheet_search_field'),
            controller: _search,
            style: KeystoneType.body(ks.tx),
            decoration: ksInput(context, hint: 'Find a site or device')
                .copyWith(
                  prefixIcon: Icon(LucideIcons.search, color: ks.mu),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: Icon(LucideIcons.x, color: ks.mu),
                          onPressed: _search.clear,
                        ),
                ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Text(
                      query.isEmpty ? 'Nothing yet.' : 'Nothing matches.',
                      style: KeystoneType.body(ks.mu),
                    ),
                  )
                : ListView(
                    children: [
                      for (final item in shown) _row(context, item, largest),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
