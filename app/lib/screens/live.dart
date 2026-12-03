/// Live: the per-connection view the Clash API already serves — what Hiddify
/// buries in its dashboard tab. One row per open connection: host, network,
/// rule → outbound chain, per-connection traffic, age, and a close action.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../clash_api.dart';
import '../core.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

/// Poll cadence for the connections table; 1 Hz like the stats stream.
const Duration _pollInterval = Duration(seconds: 1);

class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  final ClashApiClient _client = ClashApiClient();
  Timer? _timer;
  ClashConnectionsSnapshot? _snapshot;

  @override
  void dispose() {
    _timer?.cancel();
    _client.dispose();
    super.dispose();
  }

  /// Starts/stops the 1 Hz poll with the core's state. Called from build so
  /// a connect/disconnect elsewhere flips the polling without extra wiring;
  /// [_ensurePolling] only touches the timer on transitions.
  void _ensurePolling(bool connected) {
    if (connected && _timer == null) {
      unawaited(_poll());
      _timer = Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
    } else if (!connected && _timer != null) {
      _timer?.cancel();
      _timer = null;
      _snapshot = null;
    }
  }

  Future<void> _poll() async {
    final snapshot = await _client.fetchConnections();
    if (!mounted || _timer == null) return;
    setState(() => _snapshot = snapshot);
  }

  Future<void> _close(ClashConnection c) async {
    await _client.closeConnection(c.id);
    unawaited(_poll());
  }

  Future<void> _closeAll() async {
    await _client.closeAllConnections();
    unawaited(_poll());
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final connected = state.status == CoreStatus.connected;
    _ensurePolling(connected);

    final connections = _snapshot?.connections ?? const [];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live'),
        actions: [
          IconButton(
            tooltip: 'Close all connections',
            icon: const Icon(Icons.link_off_rounded),
            onPressed: connections.isEmpty ? null : _closeAll,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: _TotalsRow(snapshot: _snapshot, connected: connected),
          ),
          Expanded(
            child: connections.isEmpty
                ? Center(
                    child: Text(
                      connected
                          ? 'No open connections.'
                          : 'Connect to see live connections.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: connections.length,
                    itemBuilder: (context, i) => _ConnectionRow(
                      connection: connections[i],
                      onClose: () => _close(connections[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Aggregate DOWN / UP / CONNS — same cell pattern as Home's traffic row.
class _TotalsRow extends StatelessWidget {
  const _TotalsRow({required this.snapshot, required this.connected});

  final ClashConnectionsSnapshot? snapshot;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // '—' unless the core is connected AND a first poll has landed: snapshot
    // stays null until then, and totals are meaningless while disconnected.
    final hasData = connected && snapshot != null;
    Widget cell(String label, String value) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.labelSmall),
                const SizedBox(height: 4),
                MonoText(value, size: 14),
              ],
            ),
          ),
        );
    return Row(
      children: [
        cell('DOWN', hasData ? formatBytes(snapshot!.downloadTotal) : '—'),
        const SizedBox(width: 8),
        cell('UP', hasData ? formatBytes(snapshot!.uploadTotal) : '—'),
        const SizedBox(width: 8),
        cell('CONNS', hasData ? snapshot!.connections.length.toString() : '—'),
      ],
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({required this.connection, required this.onClose});

  final ClashConnection connection;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurface.withAlpha(150);
    final detail = [
      connection.network,
      connection.destination,
      if (connection.rule.isNotEmpty)
        connection.rulePayload.isNotEmpty
            ? '${connection.rule} · ${connection.rulePayload}'
            : connection.rule,
      if (connection.chains.isNotEmpty) connection.chains.join(' → '),
    ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: FlatPanel(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Icon(
              connection.network == 'udp'
                  ? Icons.swap_horiz_rounded
                  : Icons.arrow_outward_rounded,
              size: 16,
              color: scheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    connection.displayHost,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall!
                        .copyWith(fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        monoStyle(muted, size: 11.5, weight: FontWeight.w400),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                MonoText(
                  '↓ ${formatBytes(connection.download)}',
                  size: 11.5,
                  color: muted,
                ),
                const SizedBox(height: 2),
                MonoText(
                  '↑ ${formatBytes(connection.upload)}',
                  size: 11.5,
                  color: muted,
                ),
              ],
            ),
            const SizedBox(width: 4),
            MonoText(
              _age(connection.age),
              size: 11.5,
              color: scheme.onSurface.withAlpha(110),
            ),
            IconButton(
              tooltip: 'Close connection',
              icon: const Icon(Icons.close_rounded, size: 18),
              color: scheme.onSurface.withAlpha(160),
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }

  /// 00:12 / 01:02:45 style age — compact until the hour, then full.
  String _age(Duration d) {
    if (d.inHours == 0) {
      final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
      final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
      return '$m:$s';
    }
    return formatDuration(d);
  }
}
