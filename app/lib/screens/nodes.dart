/// Nodes: searchable, sortable list with streamed latency and speed results.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../parser.dart';
import '../store.dart';
import '../widgets.dart';

enum _SortMode { defaultOrder, byDelay, bySpeed, byName }

class NodesScreen extends StatefulWidget {
  const NodesScreen({super.key, this.pickerMode = false});

  /// In picker mode the screen is pushed on top of the tabs and pops as
  /// soon as a node is chosen (used by the "change node" tile on Home).
  final bool pickerMode;

  @override
  State<NodesScreen> createState() => _NodesScreenState();
}

class _NodesScreenState extends State<NodesScreen> {
  String _query = '';
  _SortMode _sort = _SortMode.defaultOrder;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final nodes = _visible(state.allNodes, state);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.pickerMode ? 'Select node' : 'Nodes'),
        actions: [
          IconButton(
            tooltip: 'Test all nodes (delay)',
            icon: const Icon(Icons.network_check_rounded),
            onPressed: state.testing ? null : state.testAll,
          ),
          IconButton(
            tooltip: 'Speed test — measure download, pick the fastest',
            icon: const Icon(Icons.speed_rounded),
            onPressed: state.speedTesting ? null : state.runSpeedTest,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) =>
                        setState(() => _query = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: 'Search name or address',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<_SortMode>(
                  tooltip: 'Sort',
                  icon: const Icon(Icons.swap_vert_rounded),
                  onSelected: (m) => setState(() => _sort = m),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: _SortMode.defaultOrder,
                      child: Text('Subscription order'),
                    ),
                    PopupMenuItem(
                      value: _SortMode.byDelay,
                      child: Text('Lowest delay'),
                    ),
                    PopupMenuItem(
                      value: _SortMode.bySpeed,
                      child: Text('Fastest by speed'),
                    ),
                    PopupMenuItem(value: _SortMode.byName, child: Text('Name')),
                  ],
                ),
              ],
            ),
          ),
          if (state.allNodes.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.bolt_outlined),
              title: const Text('Auto'),
              subtitle: const Text('Applies on next connection'),
              selected: state.selectedNode == null,
              onTap: () async {
                await state.selectNode(null);
                if (widget.pickerMode && context.mounted) {
                  Navigator.of(context).pop();
                }
              },
            ),
          if (state.testing || state.speedTesting)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const LinearProgressIndicator(minHeight: 2),
                  if (state.speedTesting)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'speed testing… ${state.speedTestProgress} measured',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 16, 4),
            child: Row(
              children: [
                Text(
                  '${nodes.length} of ${state.allNodes.length} nodes',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const Spacer(),
                if (state.refreshing)
                  const Text('refreshing…', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
          Expanded(
            child: nodes.isEmpty
                ? _EmptyHint(state: state)
                : ListView.builder(
                    itemCount: nodes.length,
                    itemExtent: 64,
                    itemBuilder: (context, i) => _NodeTile(
                      node: nodes[i],
                      selected: nodes[i].id == state.selectedNode?.id,
                      pickerMode: widget.pickerMode,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  List<ProxyNode> _visible(List<ProxyNode> all, AppState state) {
    var list = all;
    if (_query.isNotEmpty) {
      list = list
          .where(
            (n) =>
                n.name.toLowerCase().contains(_query) ||
                n.server.toLowerCase().contains(_query),
          )
          .toList();
    }
    switch (_sort) {
      case _SortMode.defaultOrder:
        break;
      case _SortMode.byName:
        list = [
          ...list,
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case _SortMode.byDelay:
        int? key(ProxyNode n) => state.latencyOf(n.id);
        list = [...list]..sort((a, b) {
            final ka = key(a);
            final kb = key(b);
            if (ka == null && kb == null) return 0;
            if (ka == null) return 1; // untested / dead sink to the bottom
            if (kb == null) return -1;
            return ka.compareTo(kb);
          });
      case _SortMode.bySpeed:
        double? key(ProxyNode n) => state.speedOf(n.id);
        list = [...list]..sort((a, b) {
            final ka = key(a);
            final kb = key(b);
            if (ka == null && kb == null) return 0;
            if (ka == null) return 1; // unmeasured sinks to the bottom
            if (kb == null) return -1;
            return kb.compareTo(ka);
          });
    }
    return list;
  }
}

class _NodeTile extends StatelessWidget {
  const _NodeTile({
    required this.node,
    required this.selected,
    required this.pickerMode,
  });

  final ProxyNode node;
  final bool selected;
  final bool pickerMode;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final ms = state.latencyOf(node.id);
    return ListTile(
      selected: selected,
      selectedTileColor: scheme.surfaceContainerHighest,
      leading: Container(
        width: 34,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: MonoText(
          node.protocolTag,
          size: 11,
          color: scheme.onSurface.withAlpha(210),
        ),
      ),
      title: Text(
        node.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context)
            .textTheme
            .bodyMedium!
            .copyWith(fontWeight: FontWeight.w500),
      ),
      subtitle: MonoText(
        '${node.server}:${node.port}',
        size: 11.5,
        color: scheme.onSurface.withAlpha(140),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.speedOf(node.id) != null) ...[
            MonoText(
              '${state.speedOf(node.id)!.toStringAsFixed(1)} Mb/s',
              size: 11,
              color: scheme.primary,
            ),
            const SizedBox(width: 6),
          ],
          MonoText(
            ms == null ? '—' : (ms < 0 ? 'dead' : '$ms ms'),
            size: 12,
            color: ms == null ? scheme.outline : latencyColor(context, ms),
          ),
          const SizedBox(width: 6),
          StatusDot(
            color: ms == null ? scheme.outline : latencyColor(context, ms),
          ),
          PopupMenuButton<String>(
            tooltip: 'Node actions',
            icon: const Icon(Icons.more_vert_rounded, size: 18),
            onSelected: (v) async {
              switch (v) {
                case 'test':
                  await state.testNode(node);
                case 'speed':
                  await state.speedTestNode(node);
                case 'copy':
                  final link = exportShareLink(node);
                  if (link != null) {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Share link copied')),
                      );
                    }
                  }
                case 'remove':
                  await state.removeManualNode(node.id);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'test', child: Text('Test this node')),
              const PopupMenuItem(
                value: 'speed',
                child: Text('Speed-test this node'),
              ),
              const PopupMenuItem(
                value: 'copy',
                child: Text('Copy share link'),
              ),
              if (state.isManualNode(node.id))
                const PopupMenuItem(value: 'remove', child: Text('Remove')),
            ],
          ),
        ],
      ),
      onTap: () async {
        await state.selectNode(node.id);
        if (pickerMode && context.mounted) Navigator.of(context).pop();
      },
      onLongPress: () => state.testNode(node),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lan_outlined, size: 40, color: scheme.outline),
            const SizedBox(height: 12),
            Text(
              state.refreshing ? 'Fetching nodes…' : 'No nodes yet',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              state.refreshing
                  ? 'Downloading the subscription.'
                  : 'Add a subscription in the Feeds tab, then refresh here.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
