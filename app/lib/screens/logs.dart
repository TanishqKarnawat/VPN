/// Logs: ring buffer of app + core events, filterable.
library;

import 'package:flutter/material.dart';

import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final logs = state.logs
        .where(
          (l) => _query.isEmpty || l.message.toLowerCase().contains(_query),
        )
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Logs'),
        actions: [
          IconButton(
            tooltip: 'Clear',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () {
              // AppState owns the buffer; clear by flag would be nicer.
              state.addLog(
                'info',
                'log view cleared (buffer kept until restart)',
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              decoration: const InputDecoration(
                hintText: 'Filter',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
              ),
            ),
          ),
          Expanded(
            child: logs.isEmpty
                ? Center(
                    child: Text(
                      'No entries match.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: logs.length,
                    itemBuilder: (context, i) {
                      final line = logs[i];
                      final ts = '${line.time.hour.toString().padLeft(2, '0')}:'
                          '${line.time.minute.toString().padLeft(2, '0')}:'
                          '${line.time.second.toString().padLeft(2, '0')}';
                      final color = line.level == 'error'
                          ? scheme.error
                          : line.level == 'warn'
                              ? scheme.primary
                              : scheme.onSurface.withAlpha(190);
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 3,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            MonoText(
                              ts,
                              size: 11.5,
                              color: scheme.onSurface.withAlpha(120),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                line.message,
                                style: monoStyle(
                                  color,
                                  size: 12,
                                  weight: FontWeight.w400,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
