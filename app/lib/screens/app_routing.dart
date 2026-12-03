/// Android app routing picker for the VPN TUN.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../store.dart';

class AppRoutingScreen extends StatefulWidget {
  const AppRoutingScreen({super.key});

  @override
  State<AppRoutingScreen> createState() => _AppRoutingScreenState();
}

class _AppRoutingScreenState extends State<AppRoutingScreen> {
  static const _channel = MethodChannel('strata.core');
  List<(String, String)>? _apps;
  String? _error;
  String _query = '';
  AppRoutingMode? _mode;
  Set<String>? _selected;

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  Future<void> _loadApps() async {
    try {
      final rows =
          await _channel.invokeListMethod<dynamic>('listInstalledApps');
      final apps = <(String, String)>[];
      for (final row in rows ?? const []) {
        if (row is! Map) continue;
        final package = row['package'];
        final label = row['label'];
        if (package is String && label is String) apps.add((package, label));
      }
      if (mounted) setState(() => _apps = apps);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    _mode ??= state.settings.appRoutingMode;
    _selected ??= state.settings.appPackages.toSet();
    final mode = _mode!;
    final selected = _selected!;
    final visible = _apps
        ?.where((app) =>
            app.$1.toLowerCase().contains(_query) ||
            app.$2.toLowerCase().contains(_query))
        .toList();
    final canSave = mode == AppRoutingMode.all || selected.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('App routing'),
        actions: [
          TextButton(
            onPressed: canSave
                ? () async {
                    await state.updateSettings(state.settings.copyWith(
                      appRoutingMode: mode,
                      appPackages: selected.toList()..sort(),
                    ));
                    if (context.mounted) Navigator.pop(context);
                  }
                : null,
            child: const Text('Save'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<AppRoutingMode>(
                  initialValue: mode,
                  decoration: const InputDecoration(labelText: 'VPN access'),
                  items: const [
                    DropdownMenuItem(
                      value: AppRoutingMode.all,
                      child: Text('All apps'),
                    ),
                    DropdownMenuItem(
                      value: AppRoutingMode.onlySelected,
                      child: Text('Only selected apps'),
                    ),
                    DropdownMenuItem(
                      value: AppRoutingMode.bypassSelected,
                      child: Text('Selected apps bypass VPN'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _mode = value);
                  },
                ),
                const SizedBox(height: 12),
                const Text('Changes take effect when you reconnect.'),
                if (mode != AppRoutingMode.all) ...[
                  const SizedBox(height: 12),
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search apps',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onChanged: (value) =>
                        setState(() => _query = value.toLowerCase()),
                  ),
                  if (selected.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('Select at least one app to save this mode.'),
                    ),
                ],
              ],
            ),
          ),
          if (mode != AppRoutingMode.all)
            Expanded(
              child: _error != null
                  ? Center(child: Text('Could not load apps: $_error'))
                  : visible == null
                      ? const Center(child: CircularProgressIndicator())
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final app = visible[index];
                            return CheckboxListTile(
                              title: Text(app.$2),
                              subtitle: Text(app.$1),
                              value: selected.contains(app.$1),
                              onChanged: (checked) => setState(() {
                                if (checked == true) {
                                  selected.add(app.$1);
                                } else {
                                  selected.remove(app.$1);
                                }
                              }),
                            );
                          },
                        ),
            ),
        ],
      ),
    );
  }
}
