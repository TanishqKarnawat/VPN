/// Strata — cross-platform proxy client.
///
/// Identity lives in three places: pubspec.yaml `name:`, [appName] below
/// (+ the AppBar titles in lib/screens/), and the channel names
/// `strata.core*` in core.dart (mirrored by the native bridges).
library;

import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/home.dart';
import 'screens/live.dart';
import 'screens/logs.dart';
import 'screens/nodes.dart';
import 'screens/profiles.dart';
import 'screens/settings.dart';
import 'store.dart';
import 'theme.dart';

const String appName = 'Strata';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final state = AppState(prefs);
  // Fetches the baked-in subscription (if any) before the first frame so the
  // node list is ready instead of popping in later.
  unawaited(state.bootstrap());
  runApp(StrataApp(state: state));
}

class StrataApp extends StatefulWidget {
  const StrataApp({super.key, required this.state});

  final AppState state;

  @override
  State<StrataApp> createState() => _StrataAppState();
}

class _StrataAppState extends State<StrataApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
  }

  Future<AppExitResponse> _onExitRequested() async {
    try {
      await widget.state.disconnect().timeout(const Duration(seconds: 4));
    } on Object {
      // Never block application exit if teardown times out.
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => MaterialApp(
          title: appName,
          debugShowCheckedModeBanner: false,
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: switch (state.settings.themeMode) {
            AppThemeMode.system => ThemeMode.system,
            AppThemeMode.light => ThemeMode.light,
            AppThemeMode.dark => ThemeMode.dark,
          },
          home: const HomeShell(),
          routes: {'/settings': (_) => const SettingsScreen()},
        ),
      ),
    );
  }
}

/// Five tabs in an IndexedStack (state survives tab switches) + a pushed
/// settings screen.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: const [
          HomeScreen(),
          NodesScreen(),
          ProfilesScreen(),
          LiveScreen(),
          LogsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.lan_outlined),
            selectedIcon: Icon(Icons.lan_rounded),
            label: 'Nodes',
          ),
          NavigationDestination(
            icon: Icon(Icons.rss_feed_outlined),
            selectedIcon: Icon(Icons.rss_feed_rounded),
            label: 'Feeds',
          ),
          NavigationDestination(
            icon: Icon(Icons.show_chart_outlined),
            selectedIcon: Icon(Icons.show_chart_rounded),
            label: 'Live',
          ),
          NavigationDestination(
            icon: Icon(Icons.terminal_rounded),
            selectedIcon: Icon(Icons.terminal_rounded),
            label: 'Logs',
          ),
        ],
      ),
    );
  }
}
