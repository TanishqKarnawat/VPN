/// Feeds: subscription profiles and manual nodes — everything that feeds
/// the node list. Add paths: subscription URL, pasted share links, manual form.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../store.dart';
import '../widgets.dart';
import 'manual.dart';

class ProfilesScreen extends StatelessWidget {
  const ProfilesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final profiles = state.profiles;
    final manual = state.manualNodes;
    return Scaffold(
      appBar: AppBar(title: const Text('Feeds')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('Add'),
              subtitle: const Text(
                'Subscription URL, share links, or manual setup',
              ),
              onTap: () => _showAddSheet(context, state),
            ),
          ),
          const SizedBox(height: 12),
          const SectionLabel('Subscriptions'),
          if (profiles.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
              child: Text(
                'No subscriptions.\n\nThe app can also ship with a built-in "Primary" feed — that is decided at build time with a --dart-define, not in code (see README).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else
            FlatPanel(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                children: [
                  for (var i = 0; i < profiles.length; i++)
                    ListTile(
                      leading: Icon(
                        i == state.activeProfileIndex
                            ? Icons.rss_feed_rounded
                            : Icons.rss_feed_outlined,
                        color: i == state.activeProfileIndex
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                      title: Text(profiles[i].name),
                      subtitle: Text(
                        '${profiles[i].nodeCount} nodes · updated ${_when(profiles[i].lastUpdated)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) async {
                          switch (v) {
                            case 'update':
                              await state.setActiveProfile(i);
                            case 'activate':
                              await state.setActiveProfile(i);
                            case 'remove':
                              await state.removeProfile(i);
                          }
                        },
                        itemBuilder: (_) => [
                          if (i != state.activeProfileIndex)
                            const PopupMenuItem(
                              value: 'activate',
                              child: Text('Set active'),
                            ),
                          const PopupMenuItem(
                            value: 'update',
                            child: Text('Refresh now'),
                          ),
                          const PopupMenuItem(
                            value: 'remove',
                            child: Text('Remove'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          const SectionLabel('Manual nodes'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: ListTile(
              leading: const Icon(Icons.tune_rounded),
              title: manual.isEmpty
                  ? const Text('None yet')
                  : Text('${manual.length} hand-entered node(s)'),
              subtitle: const Text('View and manage in the Nodes tab'),
              onTap:
                  manual.isEmpty ? () => _showAddSheet(context, state) : null,
            ),
          ),
        ],
      ),
    );
  }

  String _when(DateTime? t) {
    if (t == null) return 'never';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  Future<void> _showAddSheet(BuildContext context, AppState state) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.rss_feed_outlined),
              title: const Text('Subscription URL'),
              subtitle: const Text('Fetch a remote feed and keep it updated'),
              onTap: () {
                Navigator.pop(sheetContext);
                _showSubscriptionDialog(context, state);
              },
            ),
            ListTile(
              leading: const Icon(Icons.content_paste_rounded),
              title: const Text('Paste share links'),
              subtitle: const Text('vless:// vmess:// trojan:// ss://'),
              onTap: () {
                Navigator.pop(sheetContext);
                _showPasteLinksDialog(context, state);
              },
            ),
            ListTile(
              leading: const Icon(Icons.tune_rounded),
              title: const Text('Manual setup'),
              subtitle: const Text('Fill in server, protocol and TLS fields'),
              onTap: () {
                Navigator.pop(sheetContext);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ManualNodeScreen(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSubscriptionDialog(
    BuildContext context,
    AppState state,
  ) async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add subscription'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(hintText: 'Name (optional)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlCtrl,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://…'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await state.addProfile(nameCtrl.text, urlCtrl.text);
    }
  }

  Future<void> _showPasteLinksDialog(
    BuildContext context,
    AppState state,
  ) async {
    final linksCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Paste share links'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: linksCtrl,
              autocorrect: false,
              maxLines: 6,
              minLines: 3,
              decoration: const InputDecoration(
                hintText: 'vless://…\nvless://…\nss://…',
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('From clipboard'),
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  final text = data?.text?.trim();
                  if (text != null && text.isNotEmpty) {
                    linksCtrl.text = text;
                  }
                },
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    if (ok == true && linksCtrl.text.trim().isNotEmpty && context.mounted) {
      await state.addFromLinks(linksCtrl.text);
    }
  }
}
