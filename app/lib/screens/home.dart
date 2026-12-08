/// Home: connection state, the one big control, current node, live stats.
library;

import 'package:flutter/material.dart';

import '../core.dart';
import '../core_failure.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'nodes.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Strata'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).pushNamed('/settings'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _StatusBlock(state: state),
          const SizedBox(height: 16),
          _ConnectButton(state: state),
          if (state.status == CoreStatus.error &&
              state.coreFailure != null) ...[
            const SizedBox(height: 16),
            _FailureCard(state: state, failure: state.coreFailure!),
          ],
          const SizedBox(height: 16),
          _CurrentNode(state: state),
          const SizedBox(height: 20),
          const SectionLabel('Traffic'),
          _StatsRow(state: state),
          const SizedBox(height: 20),
          const SectionLabel('Recent activity'),
          _RecentLogs(state: state),
        ],
      ),
    );
  }
}

class _StatusBlock extends StatelessWidget {
  const _StatusBlock({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, color) = switch (state.status) {
      CoreStatus.connected => (
          'Connected',
          scheme.brightness == Brightness.dark
              ? const Color(0xFF4EC98B)
              : const Color(0xFF1E7B4F),
        ),
      CoreStatus.connecting => ('Connecting', scheme.primary),
      CoreStatus.disconnecting => ('Disconnecting', scheme.primary),
      CoreStatus.error => ('Error', scheme.error),
      CoreStatus.disconnected => ('Disconnected', scheme.outline),
    };
    final profile = state.activeProfile;
    return FlatPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusDot(color: color, size: 10),
              const SizedBox(width: 8),
              Text(label, style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              MonoText(
                state.status == CoreStatus.connected
                    ? formatDuration(state.stats.uptime)
                    : '--:--:--',
                color: scheme.onSurface.withAlpha(200),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _subtitle(state, profile),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  String _subtitle(AppState state, Profile? profile) {
    final via = switch (state.settings.unblocker) {
      UnblockerMode.none => '',
      UnblockerMode.warp => ' · via Warp',
      UnblockerMode.warpOnly => ' · Warp only',
      UnblockerMode.dnsOnly => ' · DNS only (1.1.1.1)',
      UnblockerMode.psiphon => ' · via Psiphon',
    };
    if (profile == null) {
      return switch (state.settings.unblocker) {
        UnblockerMode.warpOnly => 'Warp only mode — no subscription needed',
        UnblockerMode.dnsOnly =>
          'DNS only — 1.1.1.1 encrypted DNS, traffic stays direct',
        _ => 'No subscription yet — add one in Feeds.',
      };
    }
    return '${profile.name} · ${profile.nodeCount} nodes$via';
  }
}

class _ConnectButton extends StatefulWidget {
  const _ConnectButton({required this.state});

  final AppState state;

  @override
  State<_ConnectButton> createState() => _ConnectButtonState();
}

class _ConnectButtonState extends State<_ConnectButton> {
  late Future<bool> _alwaysOnFuture;
  late CoreStatus _lastStatus;

  @override
  void initState() {
    super.initState();
    _lastStatus = widget.state.status;
    _alwaysOnFuture = widget.state.isAlwaysOnVpn();
  }

  @override
  void didUpdateWidget(_ConnectButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_lastStatus != CoreStatus.connected &&
        widget.state.status == CoreStatus.connected) {
      _alwaysOnFuture = widget.state.isAlwaysOnVpn();
    }
    _lastStatus = widget.state.status;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final connected = widget.state.status == CoreStatus.connected ||
        widget.state.status == CoreStatus.connecting;
    final busy = widget.state.status == CoreStatus.connecting ||
        widget.state.status == CoreStatus.disconnecting;
    if (widget.state.status == CoreStatus.connected) {
      return FutureBuilder<bool>(
        future: _alwaysOnFuture,
        builder: (context, snapshot) {
          if (snapshot.data == true) {
            return Column(
              children: [
                const Text('Always-on VPN is managed by Android.'),
                TextButton(
                  onPressed: widget.state.openVpnSettings,
                  child: const Text('Open VPN settings'),
                ),
              ],
            );
          }
          return _button(scheme, connected, busy || !snapshot.hasData);
        },
      );
    }
    return _button(scheme, connected, busy);
  }

  Widget _button(ColorScheme scheme, bool connected, bool busy) => SizedBox(
        height: 52,
        child: FilledButton.icon(
          onPressed: busy
              ? null
              : () => connected
                  ? widget.state.disconnect()
                  : widget.state.connect(),
          icon: Icon(
            connected ? Icons.stop_rounded : Icons.play_arrow_rounded,
            size: 22,
          ),
          label: Text(
              switch (widget.state.status) {
                CoreStatus.connecting => 'Connecting…',
                CoreStatus.disconnecting => 'Disconnecting…',
                CoreStatus.connected => 'Disconnect',
                CoreStatus.error => 'Retry',
                CoreStatus.disconnected => 'Connect',
              },
              style: const TextStyle(fontSize: 16)),
          style: connected
              ? FilledButton.styleFrom(
                  backgroundColor: scheme.surface,
                  foregroundColor: scheme.error,
                  side: BorderSide(color: scheme.error.withAlpha(120)),
                )
              : null,
        ),
      );
}

/// The actionable failure banner: what went wrong, the concrete fix and —
/// for the TUN/admin case on Windows — a one-tap elevated restart. When the
/// elevation probe finds the process already elevated, the button disappears
/// and the hint points at the remaining causes (wintun driver, antivirus).
class _FailureCard extends StatelessWidget {
  const _FailureCard({required this.state, required this.failure});

  final AppState state;
  final CoreFailure failure;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final admin = failure.kind == CoreFailureKind.adminRequired;
    final hint = admin && state.alreadyElevated
        ? 'Strata is already running elevated, so something else blocked the '
            'adapter — usually antivirus software or a broken wintun driver. '
            'Reinstall sing-box (it bundles wintun.dll) and check any '
            'security software before retrying.'
        : failure.hint;
    return FlatPanel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                admin
                    ? Icons.admin_panel_settings_outlined
                    : Icons.warning_amber_rounded,
                size: 18,
                color: scheme.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  failure.title,
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall!
                      .copyWith(color: scheme.error),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(hint, style: Theme.of(context).textTheme.bodySmall),
          if (admin && state.canElevate && !state.alreadyElevated) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: state.status == CoreStatus.connecting ||
                        state.status == CoreStatus.disconnecting
                    ? null
                    : state.restartAsAdministrator,
                icon: const Icon(Icons.restart_alt_outlined, size: 18),
                label: const Text('Restart as administrator'),
              ),
            ),
          ],
          if (admin && state.settings.tunEnabled) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: state.status == CoreStatus.connecting ||
                        state.status == CoreStatus.disconnecting
                    ? null
                    : state.switchToSystemProxyAndConnect,
                icon: const Icon(Icons.public_rounded, size: 18),
                label: const Text('Use system proxy instead'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CurrentNode extends StatelessWidget {
  const _CurrentNode({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final node = state.selectedNode;
    final auto = node == null && state.allNodes.isNotEmpty;
    final ms = node == null ? null : state.latencyOf(node.id);
    return FlatPanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: node == null
            ? Icon(Icons.lan_outlined, color: scheme.outline)
            : Container(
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
          node?.name ?? (auto ? 'Auto' : 'No nodes available'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style:
              Theme.of(context).textTheme.titleMedium!.copyWith(fontSize: 15),
        ),
        subtitle: node == null
            ? Text(auto ? 'Automatic node selection' : 'Add nodes to connect')
            : MonoText(
                '${node.server}:${node.port}',
                size: 12,
                color: scheme.onSurface.withAlpha(150),
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (ms != null) ...[
              StatusDot(color: latencyColor(context, ms)),
              const SizedBox(width: 6),
              MonoText(ms < 0 ? 'dead' : '$ms ms', size: 12.5),
            ],
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const NodesScreen(pickerMode: true),
            ),
          );
        },
      ),
    );
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget cell(String label, String value, {Color? valueColor}) => Expanded(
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
                MonoText(value,
                    size: 14, color: valueColor ?? scheme.onSurface),
              ],
            ),
          ),
        );
    return Row(
      children: [
        cell('DOWN', formatBytes(state.stats.downBytes)),
        const SizedBox(width: 8),
        cell('UP', formatBytes(state.stats.upBytes)),
        const SizedBox(width: 8),
        cell('CONNS', state.stats.connections.toString()),
      ],
    );
  }
}

class _RecentLogs extends StatelessWidget {
  const _RecentLogs({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final logs = state.logs;
    if (logs.isEmpty) {
      return FlatPanel(
        child: Text(
          'Nothing yet. Actions and core output appear here.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }
    final recent = logs.length > 4 ? logs.sublist(logs.length - 4) : logs;
    return FlatPanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        children: [
          for (final line in recent)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  MonoText(
                    '${line.time.hour.toString().padLeft(2, '0')}:${line.time.minute.toString().padLeft(2, '0')}:${line.time.second.toString().padLeft(2, '0')}',
                    size: 11.5,
                    color: scheme.onSurface.withAlpha(130),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      line.message,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoStyle(
                        line.level == 'error'
                            ? scheme.error
                            : scheme.onSurface.withAlpha(190),
                        size: 12,
                        weight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
