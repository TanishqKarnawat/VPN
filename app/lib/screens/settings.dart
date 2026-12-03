/// Settings: appearance, network, unblocker chain, routing, diagnostics.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../speedtest.dart';
import '../store.dart';
import '../widgets.dart';
import 'app_routing.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final s = state.settings;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const SectionLabel('Appearance'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: ListTile(
              leading: const Icon(Icons.contrast_rounded),
              title: const Text('Theme'),
              trailing: DropdownButton<AppThemeMode>(
                value: s.themeMode,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(
                    value: AppThemeMode.system,
                    child: Text('System'),
                  ),
                  DropdownMenuItem(
                    value: AppThemeMode.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: AppThemeMode.dark,
                    child: Text('Dark'),
                  ),
                ],
                onChanged: (m) {
                  if (m != null) state.updateSettings(s.copyWith(themeMode: m));
                },
              ),
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Network'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('TUN mode'),
                  subtitle: const Text(
                    'Route all traffic. Needs the native core + VPN '
                    'permission; on Windows it also needs administrator '
                    'rights.',
                  ),
                  value: s.tunEnabled,
                  onChanged: (v) =>
                      state.updateSettings(s.copyWith(tunEnabled: v)),
                ),
                if (Theme.of(context).platform == TargetPlatform.android)
                  ListTile(
                    leading: const Icon(Icons.apps_rounded),
                    title: const Text('App routing'),
                    subtitle: Text(s.appRoutingMode == AppRoutingMode.all
                        ? 'All apps use the VPN'
                        : '${s.appPackages.length} selected apps'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AppRoutingScreen(),
                    )),
                  ),
                SwitchListTile(
                  title: const Text('System proxy'),
                  subtitle: const Text(
                    'Set the OS HTTP/SOCKS proxy to the local mixed port.',
                  ),
                  value: s.systemProxyEnabled,
                  onChanged: (v) =>
                      state.updateSettings(s.copyWith(systemProxyEnabled: v)),
                ),
                ListTile(
                  leading: const Icon(Icons.settings_ethernet_rounded),
                  title: const Text('Mixed listen port'),
                  subtitle: MonoText('${s.mixedPort}', size: 13),
                  onTap: () => _editPort(context, state),
                ),
                ListTile(
                  leading: const Icon(Icons.speed_rounded),
                  title: const Text('Auto selection'),
                  subtitle: const Text(
                    'Ping checks nodes while connected. Speed and Hybrid use measured results when you connect.',
                  ),
                  trailing: DropdownButton<AutoSelectionMode>(
                    value: s.autoSelection,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                        value: AutoSelectionMode.ping,
                        child: Text('Ping'),
                      ),
                      DropdownMenuItem(
                        value: AutoSelectionMode.speed,
                        child: Text('Speed'),
                      ),
                      DropdownMenuItem(
                        value: AutoSelectionMode.hybrid,
                        child: Text('Hybrid'),
                      ),
                    ],
                    onChanged: (m) {
                      if (m != null) {
                        state.updateSettings(s.copyWith(autoSelection: m));
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Unblocker (anti-censorship)'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Mode'),
                  subtitle: const Text(
                    'Dial through WARP / Psiphon when the proxy is blocked',
                  ),
                  trailing: DropdownButton<UnblockerMode>(
                    value: s.unblocker,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                        value: UnblockerMode.none,
                        child: Text('Off'),
                      ),
                      DropdownMenuItem(
                        value: UnblockerMode.warp,
                        child: Text('Warp'),
                      ),
                      DropdownMenuItem(
                        value: UnblockerMode.warpOnly,
                        child: Text('Warp only'),
                      ),
                      DropdownMenuItem(
                        value: UnblockerMode.dnsOnly,
                        child: Text('DNS only (1.1.1.1)'),
                      ),
                      DropdownMenuItem(
                        value: UnblockerMode.psiphon,
                        child: Text('Psiphon'),
                      ),
                    ],
                    onChanged: (m) {
                      if (m != null) {
                        state.updateSettings(s.copyWith(unblocker: m));
                      }
                    },
                  ),
                ),
                if (s.unblocker == UnblockerMode.warp ||
                    s.unblocker == UnblockerMode.warpOnly)
                  ListTile(
                    leading: const Icon(Icons.key_outlined),
                    title: const Text('Warp account'),
                    subtitle: Text(
                      state.warpAccount == null
                          ? 'No account — register (needs network) or paste wgcf credentials'
                          : 'Ready${state.warpAccount!.license == null ? '' : ' · Warp+ license bound'}',
                    ),
                    trailing: TextButton(
                      onPressed: () => _registerWarp(context, state),
                      child: const Text('Register'),
                    ),
                  ),
                if (s.unblocker == UnblockerMode.psiphon)
                  ListTile(
                    leading: const Icon(Icons.vpn_lock_outlined),
                    title: const Text('Psiphon SOCKS port'),
                    subtitle: MonoText('${s.psiphonPort}', size: 13),
                    onTap: () => _editPort(context, state, psiphon: true),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Routing'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Block ads & trackers'),
                  subtitle: const Text(
                    'Rejects geosite category-ads-all (remote rule-set).',
                  ),
                  value: s.blockAds,
                  onChanged: (v) =>
                      state.updateSettings(s.copyWith(blockAds: v)),
                ),
                ListTile(
                  leading: const Icon(Icons.public_outlined),
                  title: const Text('Bypass region'),
                  subtitle: const Text(
                    "Send this region's sites directly instead of through the proxy",
                  ),
                  trailing: DropdownButton<String>(
                    value: s.regionBypass ?? 'none',
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'none', child: Text('Off')),
                      DropdownMenuItem(value: 'ir', child: Text('Iran')),
                      DropdownMenuItem(value: 'cn', child: Text('China')),
                      DropdownMenuItem(value: 'ru', child: Text('Russia')),
                    ],
                    onChanged: (v) => state.updateSettings(
                      s.copyWith(
                        regionBypass: (v == null || v == 'none') ? null : v,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Subscriptions'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.update_rounded),
                  title: const Text('Auto-update'),
                  trailing: DropdownButton<int>(
                    value: s.autoUpdateMinutes,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('Every 15 min')),
                      DropdownMenuItem(value: 60, child: Text('Every hour')),
                      DropdownMenuItem(value: 360, child: Text('Every 6 h')),
                      DropdownMenuItem(value: 1440, child: Text('Daily')),
                      DropdownMenuItem(value: 0, child: Text('Off')),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        state.updateSettings(s.copyWith(autoUpdateMinutes: v));
                      }
                    },
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.fingerprint_rounded),
                  title: const Text('Subscription User-Agent'),
                  subtitle: Text(
                    s.subscriptionUserAgent.isEmpty
                        ? 'Strata/0.1 (default) — some panels block unknown UAs'
                        : s.subscriptionUserAgent,
                  ),
                  onTap: () => _editUserAgent(context, state),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Diagnostics'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.bug_report_outlined),
                  title: const Text('Core log level'),
                  trailing: DropdownButton<String>(
                    value: s.logLevel,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'debug', child: Text('debug')),
                      DropdownMenuItem(value: 'info', child: Text('info')),
                      DropdownMenuItem(value: 'warn', child: Text('warn')),
                      DropdownMenuItem(value: 'error', child: Text('error')),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        state.updateSettings(s.copyWith(logLevel: v));
                      }
                    },
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('Copy generated config'),
                  subtitle: const Text(
                    'The exact sing-box JSON the core would receive.',
                  ),
                  onTap: () => _copyConfig(context, state),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionLabel('About'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                const ListTile(
                  leading: Icon(Icons.info_outline_rounded),
                  title: Text('Strata'),
                  subtitle: Text('0.1.0 · GPL-3.0'),
                ),
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('Design principles'),
                  subtitle: const Text(
                    'docs/DESIGN.md — what makes this UI feel hand-made.',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editPort(
    BuildContext context,
    AppState state, {
    bool psiphon = false,
  }) async {
    final initial =
        psiphon ? state.settings.psiphonPort : state.settings.mixedPort;
    final ctrl = TextEditingController(text: initial.toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(psiphon ? 'Psiphon SOCKS port' : 'Mixed listen port'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final port = int.tryParse(ctrl.text.trim());
    if (ok == true && port != null && port > 0 && port < 65536) {
      await state.updateSettings(
        psiphon
            ? state.settings.copyWith(psiphonPort: port)
            : state.settings.copyWith(mixedPort: port),
      );
    }
  }

  Future<void> _registerWarp(BuildContext context, AppState state) async {
    final licenseCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Register WARP account'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Creates a Cloudflare WARP device (wgcf flow) and stores its '
              'wireguard credentials locally. Needs access to '
              'api.cloudflareclient.com.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: licenseCtrl,
              autocorrect: false,
              decoration: const InputDecoration(
                hintText: 'Warp+ license key (optional)',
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
            child: const Text('Register'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      final license = licenseCtrl.text.trim();
      final success = await state.registerWarp(
        license: license.isEmpty ? null : license,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              success ? 'Warp account ready' : 'Registration failed — see Logs',
            ),
          ),
        );
      }
    }
  }

  Future<void> _editUserAgent(BuildContext context, AppState state) async {
    final current = state.settings.subscriptionUserAgent;
    final ctrl = TextEditingController(text: current);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Subscription User-Agent'),
        content: TextField(
          controller: ctrl,
          autocorrect: false,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Strata/0.1',
            helperText:
                'Leave empty for the default. Use the UA your panel expects.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await state.updateSettings(
        state.settings.copyWith(subscriptionUserAgent: ctrl.text.trim()),
      );
    }
  }

  Future<void> _copyConfig(BuildContext context, AppState state) async {
    final json = state.buildCurrentConfigJson();
    if (json == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nothing to copy — see the Logs tab')),
        );
      }
      return;
    }
    await Clipboard.setData(ClipboardData(text: json));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Config copied to clipboard')),
      );
    }
  }
}
