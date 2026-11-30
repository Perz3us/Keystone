import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class PasswallNode {
  const PasswallNode({
    required this.id,
    required this.name,
    required this.line,
    this.rules = false,
  });
  final String id;
  final String name;

  final String line;

  final bool rules;
}

enum PasswallNodeAction { use, remove }

List<String> shareLinks(String text) => [
  for (final l in text.split(RegExp(r'[\r\n\s]+')))
    if (RegExp(r'^[a-z0-9+.-]+://\S+$', caseSensitive: false).hasMatch(l)) l,
];

class PasswallView extends StatelessWidget {
  const PasswallView({
    super.key,
    required this.title,
    required this.on,
    required this.running,
    required this.nodes,
    required this.currentId,
    required this.routerTraffic,
    required this.lanTraffic,
    required this.onToggle,
    required this.onNode,
    required this.onAdd,
    required this.onRouterTraffic,
    required this.onLanTraffic,
    this.busy = false,
  });

  final String title;
  final bool on;

  final bool? running;
  final List<PasswallNode> nodes;
  final String? currentId;
  final bool routerTraffic;
  final bool lanTraffic;
  final ValueChanged<bool> onToggle;
  final void Function(String id, PasswallNodeAction a) onNode;
  final VoidCallback onAdd;
  final ValueChanged<bool> onRouterTraffic;
  final ValueChanged<bool> onLanTraffic;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final current = nodes.where((n) => n.id == currentId).firstOrNull;
    final (word, color) = !on
        ? ('Off', ks.mu)
        : running == false
        ? ('On, but not running', ks.warnTx)
        : ('On', ks.ok);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      children: [
        Text(title, style: KeystoneType.title(ks.tx)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          decoration: BoxDecoration(
            color: ks.node,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: ks.line),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.shield, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(word, style: KeystoneType.bodyStrong(color)),
                    Text(
                      current == null
                          ? 'No node chosen'
                          : 'Using ${current.name}',
                      style: KeystoneType.caption(ks.mu),
                    ),
                  ],
                ),
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                Switch(value: on, onChanged: onToggle),
            ],
          ),
        ),
        const KsSection('What goes through it'),
        KsSwitchRow(
          leading: const Icon(LucideIcons.monitorSmartphone),
          title: 'Devices on your network',
          subtitle: 'Phones, laptops and the rest',
          value: lanTraffic,
          onChanged: busy ? null : onLanTraffic,
        ),
        KsSwitchRow(
          leading: const Icon(LucideIcons.router),
          title: 'The router itself',
          subtitle: currentId == null && !routerTraffic
              ? 'Choose a node first'
              : 'Updates and anything the router fetches',
          value: routerTraffic,
          onChanged: busy || (currentId == null && !routerTraffic)
              ? null
              : onRouterTraffic,
        ),
        KsSection(
          'Nodes · ${nodes.length}',
          trailing: TextButton(
            onPressed: busy ? null : onAdd,
            child: const Text('Add'),
          ),
        ),
        if (nodes.isEmpty)
          Text(
            'No nodes yet. Add one from a share link.',
            style: KeystoneType.secondary(ks.mu),
          ),
        for (final n in nodes) _node(ks, n, n.id == currentId),
      ],
    );
  }

  Widget _node(KeystoneColors ks, PasswallNode n, bool current) => KsRow(
    leading: Icon(
      current ? LucideIcons.circleDot : LucideIcons.circle,
      color: current ? ks.ac : ks.mu,
    ),
    title: n.name,
    subtitle: n.rules ? 'Rules: picks a node per site' : n.line,
    subtitleLines: 1,
    chevron: false,
    onTap: busy || current ? null : () => onNode(n.id, PasswallNodeAction.use),
    trailing: PopupMenuButton<PasswallNodeAction>(
      tooltip: 'Options for ${n.name}',
      enabled: !busy,
      icon: Icon(LucideIcons.ellipsisVertical, color: ks.mu),
      color: ks.sheet,
      onSelected: (a) => onNode(n.id, a),
      itemBuilder: (_) => [
        if (!current)
          PopupMenuItem(
            value: PasswallNodeAction.use,
            child: Text('Use this node', style: KeystoneType.body(ks.tx)),
          ),
        PopupMenuItem(
          value: PasswallNodeAction.remove,
          enabled: !current,
          child: Text(
            current ? "Remove (it's in use)" : 'Remove',
            style: KeystoneType.body(current ? ks.mu : ks.bad),
          ),
        ),
      ],
    ),
  );
}

class AddNodesSheet extends StatefulWidget {
  const AddNodesSheet({super.key, required this.onAdd});
  final Future<String?> Function(List<String> links) onAdd;

  @override
  State<AddNodesSheet> createState() => _AddNodesSheetState();
}

class _AddNodesSheetState extends State<AddNodesSheet> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final links = shareLinks(_text.text);
    if (links.isEmpty) {
      setState(
        () => _error =
            'Paste a share link that starts with something like vless:// '
            'or ss://.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onAdd(links);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    final n = shareLinks(_text.text).length;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      children: [
        Text('Add nodes', style: KeystoneType.sheetTitle(ks.tx)),
        const SizedBox(height: 4),
        Text(
          'Paste share links, one per line: vless, vmess, trojan, ss, '
          'hysteria2 and the rest Passwall knows.',
          style: KeystoneType.secondary(ks.mu),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _text,
          minLines: 4,
          maxLines: 8,
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          style: KeystoneType.secondary(ks.tx),
          decoration: InputDecoration(
            hintText: 'vless://…',
            filled: true,
            fillColor: ks.node,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: ks.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: ks.line),
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () async {
              final d = await Clipboard.getData(Clipboard.kTextPlain);
              if (d?.text == null) return;
              _text.text = d!.text!;
              setState(() {});
            },
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            icon: Icon(LucideIcons.clipboardPaste, size: 18, color: ks.ac),
            label: Text('Paste', style: KeystoneType.secondary(ks.ac)),
          ),
        ),
        if (_error != null)
          Text(_error!, style: KeystoneType.secondary(ks.bad)),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : _add,
          style: FilledButton.styleFrom(
            backgroundColor: ks.tx,
            foregroundColor: ks.bg,
            minimumSize: const Size(double.infinity, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: _busy
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: ks.bg,
                  ),
                )
              : Text(
                  n <= 1 ? 'Add node' : 'Add $n nodes',
                  style: KeystoneType.bodyStrong(ks.bg),
                ),
        ),
      ],
    );
  }
}
