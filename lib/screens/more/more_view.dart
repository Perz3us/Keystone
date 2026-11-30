import 'package:flutter/material.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class MoreItem {
  const MoreItem(
    this.icon,
    this.title,
    this.subtitle,
    this.onTap, {
    this.highlight = false,
    this.value,
    this.trailing,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool highlight;
  final String? value;
  final Widget? trailing;

  bool matches(String q) =>
      title.toLowerCase().contains(q) || subtitle.toLowerCase().contains(q);
}

class MoreView extends StatefulWidget {
  const MoreView({
    super.key,
    required this.routerName,
    required this.sections,
    this.onRouterMenu,
    this.signOutLabel = 'Sign out',
    this.onSignOut,
  });

  final String routerName;
  final List<(String, List<MoreItem>)> sections;
  final VoidCallback? onRouterMenu;

  final String signOutLabel;
  final VoidCallback? onSignOut;

  @override
  State<MoreView> createState() => _MoreViewState();
}

const _flat = OutlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(12)),
  borderSide: BorderSide.none,
);

class _MoreViewState extends State<MoreView> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final q = _q.trim().toLowerCase();
    final sections = [
      for (final (title, items) in widget.sections)
        (
          title,
          [
            for (final i in items)
              if (q.isEmpty || i.matches(q)) i,
          ],
        ),
    ].where((s) => s.$2.isNotEmpty).toList();
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Padding(
            padding: EdgeInsets.zero,
            child: Align(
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
                    Flexible(
                      child: Text(
                        widget.routerName,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 16),
            child: Text('More', style: KeystoneType.headline(ks.tx)),
          ),
          TextField(
            onChanged: (v) => setState(() => _q = v),
            style: KeystoneType.body(ks.tx).copyWith(fontSize: 17),
            decoration: InputDecoration(
              hintText: 'Search tools and settings',
              hintStyle: KeystoneType.body(ks.mu).copyWith(fontSize: 17),
              prefixIcon: Icon(LucideIcons.search, color: ks.mu),
              filled: true,
              fillColor: ks.tint,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: _flat,
              enabledBorder: _flat,
              focusedBorder: _flat,
            ),
          ),
          if (sections.isEmpty && q.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 24, 0, 0),
              child: Text(
                'Nothing matches “${_q.trim()}”.',
                style: KeystoneType.secondary(ks.mu),
              ),
            ),
          for (final (title, items) in sections) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 24, 0, 0),
              child: Text(
                title,
                style: KeystoneType.caption(
                  ks.mu,
                ).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            for (final (n, i) in items.indexed)
              _row(ks, i, last: n == items.length - 1),
          ],
          if (widget.onSignOut != null && q.isEmpty) ...[
            const SizedBox(height: 24),
            TextButton(
              onPressed: widget.onSignOut,
              style: TextButton.styleFrom(
                backgroundColor: ks.node,
                minimumSize: const Size(double.infinity, 50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                widget.signOutLabel,
                style: KeystoneType.body(
                  ks.bad,
                ).copyWith(fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(KeystoneColors ks, MoreItem i, {required bool last}) => Semantics(
    button: true,
    hint: i.subtitle,
    child: InkWell(
      onTap: i.onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: ks.line)),
        ),
        child: Row(
          children: [
            Icon(i.icon, size: 22, color: ks.tx2),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                i.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KeystoneType.body(ks.tx).copyWith(fontSize: 17),
              ),
            ),
            if (i.trailing case final t?) ...[t, const SizedBox(width: 6)],
            if (i.value case final v?)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    v,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: KeystoneType.secondary(
                      i.highlight ? ks.ac : ks.mu,
                    ).copyWith(fontSize: 15),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
