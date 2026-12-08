/// App-wide state: profiles, nodes, selection, core status, logs, settings.
///
/// ChangeNotifier + one SharedPreferences dependency — deliberately no state
/// management package in the scaffold (docs/ARCHITECTURE.md).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart' as config;
import 'auto_health.dart';
import 'clash_api.dart';
import 'core.dart';
import 'core_desktop.dart' show findSingboxBinary, singboxBinaryEnv;
import 'core_failure.dart';
import 'core_setup.dart' show createCore;
import 'elevate.dart';
import 'latency.dart';
import 'models.dart';
import 'parser.dart';
import 'speedtest.dart';
import 'system_proxy.dart';
import 'warp.dart';

enum AppThemeMode { system, light, dark }

class AppSettings {
  const AppSettings({
    this.themeMode = AppThemeMode.system,
    this.tunEnabled = true,
    this.systemProxyEnabled = true,
    this.mixedPort = 2080,
    this.autoUpdateMinutes = 60,
    this.logLevel = 'info',
    this.unblocker = UnblockerMode.none,
    this.blockAds = false,
    this.regionBypass,
    this.psiphonPort = 7070,
    this.autoSelection = AutoSelectionMode.ping,
    this.subscriptionUserAgent = '',
    this.appRoutingMode = AppRoutingMode.all,
    this.appPackages = const [],
  });

  final AppThemeMode themeMode;
  final bool tunEnabled;
  final bool systemProxyEnabled;
  final int mixedPort;
  final int autoUpdateMinutes;
  final String logLevel;

  /// Anti-censorship chain: none / warp / warpOnly / dnsOnly / psiphon.
  final UnblockerMode unblocker;

  /// Reject ad/tracker domains (remote rule-set).
  final bool blockAds;

  /// Bypass the proxy for a region's domains/IPs ('ir', 'cn', 'ru').
  final String? regionBypass;

  /// Local SOCKS port where psiphon-tunnel-core listens.
  final int psiphonPort;

  /// How the Auto selector picks a node when the user has not pinned one.
  final AutoSelectionMode autoSelection;

  /// User-Agent sent with subscription fetches ('' = Strata default). Some
  /// panels block unknown client UAs — the singcast trick.
  final String subscriptionUserAgent;
  final AppRoutingMode appRoutingMode;
  final List<String> appPackages;

  AppSettings copyWith({
    AppThemeMode? themeMode,
    bool? tunEnabled,
    bool? systemProxyEnabled,
    int? mixedPort,
    int? autoUpdateMinutes,
    String? logLevel,
    UnblockerMode? unblocker,
    bool? blockAds,
    Object? regionBypass = _sentinel,
    int? psiphonPort,
    AutoSelectionMode? autoSelection,
    String? subscriptionUserAgent,
    AppRoutingMode? appRoutingMode,
    List<String>? appPackages,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        tunEnabled: tunEnabled ?? this.tunEnabled,
        systemProxyEnabled: systemProxyEnabled ?? this.systemProxyEnabled,
        mixedPort: mixedPort ?? this.mixedPort,
        autoUpdateMinutes: autoUpdateMinutes ?? this.autoUpdateMinutes,
        logLevel: logLevel ?? this.logLevel,
        unblocker: unblocker ?? this.unblocker,
        blockAds: blockAds ?? this.blockAds,
        // copyWith needs to be able to set regionBypass back to null.
        regionBypass: identical(regionBypass, _sentinel)
            ? this.regionBypass
            : regionBypass as String?,
        psiphonPort: psiphonPort ?? this.psiphonPort,
        autoSelection: autoSelection ?? this.autoSelection,
        subscriptionUserAgent:
            subscriptionUserAgent ?? this.subscriptionUserAgent,
        appRoutingMode: appRoutingMode ?? this.appRoutingMode,
        appPackages: appPackages ?? this.appPackages,
      );

  static const _sentinel = Object();

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode.name,
        'tunEnabled': tunEnabled,
        'systemProxyEnabled': systemProxyEnabled,
        'mixedPort': mixedPort,
        'autoUpdateMinutes': autoUpdateMinutes,
        'logLevel': logLevel,
        'unblocker': unblocker.name,
        'blockAds': blockAds,
        'regionBypass': regionBypass,
        'psiphonPort': psiphonPort,
        'autoSelection': autoSelection.name,
        'subscriptionUserAgent': subscriptionUserAgent,
        'appRoutingMode': appRoutingMode.name,
        'appPackages': appPackages,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    AppThemeMode mode = AppThemeMode.system;
    for (final m in AppThemeMode.values) {
      if (m.name == json['themeMode']) mode = m;
    }
    UnblockerMode unblocker = UnblockerMode.none;
    for (final u in UnblockerMode.values) {
      if (u.name == json['unblocker']) unblocker = u;
    }
    final level = json['logLevel'] as String?;
    final region = json['regionBypass'] as String?;
    final bypass =
        (region == 'ir' || region == 'cn' || region == 'ru') ? region : null;
    AutoSelectionMode selection = AutoSelectionMode.ping;
    for (final m in AutoSelectionMode.values) {
      if (m.name == json['autoSelection']) selection = m;
    }
    AppRoutingMode routingMode = AppRoutingMode.all;
    for (final m in AppRoutingMode.values) {
      if (m.name == json['appRoutingMode']) routingMode = m;
    }
    return AppSettings(
      themeMode: mode,
      tunEnabled: json['tunEnabled'] as bool? ?? true,
      systemProxyEnabled: json['systemProxyEnabled'] as bool? ?? true,
      mixedPort: json['mixedPort'] as int? ?? 2080,
      autoUpdateMinutes: json['autoUpdateMinutes'] as int? ?? 60,
      logLevel: switch (level) {
        'error' => 'error',
        'warn' => 'warn',
        'debug' => 'debug',
        _ => 'info',
      },
      unblocker: unblocker,
      blockAds: json['blockAds'] as bool? ?? false,
      regionBypass: bypass,
      psiphonPort: json['psiphonPort'] as int? ?? 7070,
      autoSelection: selection,
      subscriptionUserAgent: json['subscriptionUserAgent'] as String? ?? '',
      appRoutingMode: routingMode,
      appPackages: (json['appPackages'] as List?)
              ?.whereType<String>()
              .where((name) => name.isNotEmpty)
              .toList() ??
          const [],
    );
  }
}

class AppState extends ChangeNotifier {
  AppState(this._prefs) {
    _core = createCore();
    _coreSubs = [
      _core.statusStream.listen(_onCoreStatus),
      _core.statsStream.listen((s) {
        _stats = s;
        notifyListeners();
      }),
      _core.logStream.listen((l) => addLog(l.level, l.message)),
    ];
    if (_core is NativeProxyCore) _core.observe();
    _load();
    _restartAutoUpdate();
  }

  final SharedPreferences _prefs;
  late final ProxyCore _core;
  List<StreamSubscription<Object?>> _coreSubs = [];

  /// Periodic re-fetch of the active subscription (M1: settings
  /// autoUpdateMinutes; 0 disables). Restarted on every settings change.
  Timer? _autoUpdateTimer;
  Timer? _autoHealthTimer;
  int _autoHealthEpoch = 0;
  int _autoScanOffset = 0;
  String? _autoWorkingTag;
  bool _autoHealthRunning = false;

  final List<Profile> _profiles = [];
  int _activeProfileIndex = -1;
  List<ProxyNode> _nodes = [];

  /// Nodes entered by hand (share links / manual form), independent of any
  /// subscription. Always merged into [allNodes].
  final List<ProxyNode> _manualNodes = [];

  /// Registered WARP account, when the user enabled the warp unblocker.
  WarpAccount? _warpAccount;

  String? _selectedNodeId;
  final Map<String, int?> _latency = {};
  bool _testing = false;
  bool _refreshing = false;

  /// Measured throughput per node id (Mb/s) from the last speed test.
  final Map<String, double> _speeds = {};
  bool _speedTesting = false;
  int _speedTestProgress = 0;

  CoreStatus _status = CoreStatus.disconnected;
  CoreStats _stats = const CoreStats();
  final List<CoreLogLine> _logs = [];
  AppSettings _settings = const AppSettings();

  /// Classified failure of the current/last attempt — the Home banner's
  /// content. Null while a fresh attempt is in flight or once connected.
  CoreFailure? _coreFailure;

  /// Log index where the current connect attempt started, so the classifier
  /// only ever sees THIS attempt's lines — never an older failure.
  int _attemptLogStart = 0;

  /// Elevation probe result for an adminRequired failure: true means the
  /// process already runs elevated, so another restart cannot help.
  bool _alreadyElevated = false;

  // -- read API ------------------------------------------------------------

  List<Profile> get profiles => List.unmodifiable(_profiles);
  int get activeProfileIndex => _activeProfileIndex;
  Profile? get activeProfile {
    if (_activeProfileIndex < 0 || _activeProfileIndex >= _profiles.length) {
      return null;
    }
    return _profiles[_activeProfileIndex];
  }

  List<ProxyNode> get nodes => List.unmodifiable(_nodes);
  List<ProxyNode> get manualNodes => List.unmodifiable(_manualNodes);

  /// Everything the core can use: hand-entered nodes first, then the active
  /// subscription's nodes.
  List<ProxyNode> get allNodes => [..._manualNodes, ..._nodes];

  bool isManualNode(String id) => _manualNodes.any((n) => n.id == id);

  WarpAccount? get warpAccount => _warpAccount;

  ProxyNode? get selectedNode {
    for (final n in allNodes) {
      if (n.id == _selectedNodeId) return n;
    }
    return null;
  }

  /// The node the Auto selector prefers (by ping / speed / hybrid) when the
  /// user has not pinned one. Null without usable measurements.
  ProxyNode? get autoNode {
    final mode = _settings.autoSelection;
    if (mode == AutoSelectionMode.ping) {
      // Ping data alone decides; a manual pick always overrides this.
      final id = pickFastestTag(
        nodes: allNodes,
        mode: mode,
        pings: _latency,
        speeds: _speeds,
      );
      return _nodeById(id);
    }
    if (_speeds.isEmpty) return null;
    return _nodeById(
      pickFastestTag(
        nodes: allNodes,
        mode: mode,
        pings: _latency,
        speeds: _speeds,
      ),
    );
  }

  ProxyNode? _nodeById(String? id) {
    if (id == null) return null;
    for (final n in allNodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  int? latencyOf(String id) => _latency[id];
  double? speedOf(String id) => _speeds[id];
  bool get testing => _testing;
  bool get speedTesting => _speedTesting;
  int get speedTestProgress => _speedTestProgress;
  bool get refreshing => _refreshing;
  CoreStatus get status => _status;
  CoreStats get stats => _stats;
  List<CoreLogLine> get logs => List.unmodifiable(_logs);

  /// The recognized failure behind the current error status (null = unknown,
  /// the raw log is all there is).
  CoreFailure? get coreFailure => _coreFailure;

  /// Windows only: an elevated restart can be offered from the UI.
  bool get canElevate => Platform.isWindows;

  /// True when the elevation probe confirmed the process IS already elevated
  /// — the adminRequired banner then points elsewhere instead of offering
  /// another restart that cannot help.
  bool get alreadyElevated => _alreadyElevated;

  AppSettings get settings => _settings;
  ProxyCore get core => _core;

  // -- profiles ------------------------------------------------------------

  Future<void> addProfile(
    String name,
    String url, {
    bool activate = true,
  }) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return;
    final p = Profile(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim().isEmpty ? 'Subscription' : name.trim(),
      url: cleanUrl,
    );
    _profiles.add(p);
    if (activate || _activeProfileIndex < 0) {
      _activeProfileIndex = _profiles.length - 1;
      _restoreActiveNodes();
    }
    await _persistProfiles();
    notifyListeners();
    addLog('info', 'profile added: ${p.name}');
    await refreshActive();
  }

  Future<void> setActiveProfile(int index) async {
    if (index < 0 || index >= _profiles.length) return;
    _activeProfileIndex = index;
    _selectedNodeId = null;
    _latency.clear();
    _restoreActiveNodes();
    await _persistProfiles();
    notifyListeners();
    await refreshActive();
  }

  Future<void> removeProfile(int index) async {
    if (index < 0 || index >= _profiles.length) return;
    final removed = _profiles.removeAt(index);
    if (index < _activeProfileIndex) _activeProfileIndex--;
    if (_activeProfileIndex >= _profiles.length) {
      _activeProfileIndex = _profiles.length - 1;
    }
    _restoreActiveNodes();
    await _prefs.remove(_profileNodesKey(removed.id));
    await _persistProfiles();
    notifyListeners();
    addLog('info', 'profile removed: ${removed.name}');
    if (_activeProfileIndex >= 0) await refreshActive();
  }

  /// Re-fetches the active subscription, replaces the node list, adopts the
  /// panel-provided title when the profile still has its placeholder name.
  Future<void> refreshActive() async {
    final p = activeProfile;
    if (p == null || _refreshing) return;
    _refreshing = true;
    notifyListeners();
    try {
      final uri = Uri.tryParse(p.url);
      if (uri == null || !uri.hasScheme) {
        throw const FormatException('not a valid URL');
      }
      final res = await fetchSubscription(
        uri,
        userAgent: _settings.subscriptionUserAgent.isEmpty
            ? 'Strata/0.1'
            : _settings.subscriptionUserAgent,
      );
      if (!res.ok || res.body == null) {
        throw FormatException('HTTP ${res.statusCode}');
      }
      final meta = parseSubscriptionMeta(res.body!);
      final fetched = parseSubscription(res.body!);
      var name = p.name;
      final title = meta.title;
      if (name == 'Subscription' && title != null) name = title;
      final updated = Profile(
        id: p.id,
        name: name,
        url: p.url,
        lastUpdated: DateTime.now(),
        nodeCount: fetched.length,
      );
      final i = _profiles.indexWhere((x) => x.id == p.id);
      if (i >= 0) _profiles[i] = updated;
      await _persistProfiles();

      _nodes = fetched;
      await _prefs.setStringList(
        _profileNodesKey(p.id),
        fetched.map((n) => jsonEncode(n.toJson())).toList(),
      );
      _latency.clear();
      if (_selectedNodeId != null && selectedNode == null) {
        await selectNode(null);
      }
      addLog('info', 'fetched ${fetched.length} nodes from $name');
    } catch (e) {
      addLog('error', 'refresh failed: $e');
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  Future<void> selectNode(String? id) async {
    _selectedNodeId = id;
    if (id != null) {
      _autoHealthEpoch++;
      _autoHealthTimer?.cancel();
    } else if (_status == CoreStatus.connected) {
      _autoWorkingTag = null;
      _autoHealthTimer?.cancel();
      _autoHealthTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        unawaited(_checkAutoHealth());
      });
      unawaited(_checkAutoHealth());
    }
    notifyListeners();
    await _persistSelectedNode();
  }

  // -- manual nodes / clipboard import --------------------------------------

  /// Parses share links (one per line) and adds them as manual nodes.
  /// Returns how many were actually added.
  Future<int> addFromLinks(String text) async {
    final parsed = parseSubscription(text);
    var added = 0;
    for (final n in parsed) {
      if (_manualNodes.any((m) => m.id == n.id)) continue;
      if (_nodes.any((m) => m.id == n.id)) continue;
      _manualNodes.add(n);
      added++;
    }
    if (added > 0) {
      await _persistManualNodes();
      addLog('info', 'imported $added node(s) from links');
    } else {
      addLog('warn', 'nothing new in pasted links');
    }
    notifyListeners();
    return added;
  }

  Future<void> addManualNode(ProxyNode node) async {
    if (_manualNodes.any((m) => m.id == node.id)) {
      addLog('warn', 'node already exists: ${node.name}');
      return;
    }
    _manualNodes.add(node);
    await _persistManualNodes();
    addLog('info', 'node added: ${node.name}');
    notifyListeners();
  }

  Future<void> removeManualNode(String id) async {
    _manualNodes.removeWhere((n) => n.id == id);
    if (_selectedNodeId == id) {
      await selectNode(null);
    }
    await _persistManualNodes();
    notifyListeners();
  }

  // -- warp -----------------------------------------------------------------

  /// Registers a fresh WARP account (optionally bound to a Warp+ license)
  /// and stores it. Returns true on success; failures are logged.
  Future<bool> registerWarp({String? license}) async {
    try {
      final acct = await registerWarpAccount(license: license);
      _warpAccount = acct;
      await _prefs.setString('warpAccount', jsonEncode(acct.toJson()));
      addLog(
        'info',
        'warp account ready${license == null ? '' : ' · Warp+ license bound'}',
      );
      notifyListeners();
      return true;
    } on WarpApiException catch (e) {
      addLog('error', 'warp registration failed: $e');
      notifyListeners();
      return false;
    }
  }

  /// Paste-in path for wgcf users: store hand-generated warp credentials.
  Future<void> setWarpCredentials(WarpConfig cfg, {String? license}) async {
    _warpAccount = WarpAccount(config: cfg, license: license);
    await _prefs.setString('warpAccount', jsonEncode(_warpAccount!.toJson()));
    addLog('info', 'warp credentials saved (manual)');
    notifyListeners();
  }

  // -- config ---------------------------------------------------------------

  /// Options matching the current settings, used by connect() and the
  /// "copy generated config" action.
  config.CoreOptions currentCoreOptions() => config.CoreOptions(
        tunEnabled: _settings.tunEnabled,
        mixedPort: _settings.mixedPort,
        logLevel: _settings.logLevel,
        unblocker: _settings.unblocker,
        warp: _warpAccount?.config,
        psiphonPort: _settings.psiphonPort,
        blockAds: _settings.blockAds,
        regionBypass: _settings.regionBypass,
        appRoutingMode: _settings.appRoutingMode,
        appPackages: _settings.appPackages,
        mobileNetworkCompatibility: Platform.isAndroid,
      );

  /// The exact sing-box JSON the core would receive right now, or null
  /// (with a log line explaining why) when nothing usable is configured.
  String? buildCurrentConfigJson() {
    final node = selectedNode ??
        (_settings.autoSelection == AutoSelectionMode.ping ? null : autoNode);
    final available = allNodes;
    // libbox startup cost grows sharply with thousands of outbounds on a
    // phone. Keep the live core bounded; the full feed remains in the UI.
    final coreNodes = Platform.isAndroid && available.length > 512
        ? <ProxyNode>[
            ...available.take(512),
            if (node != null &&
                !available.take(512).any((n) => n.id == node.id))
              node,
          ]
        : available;
    try {
      return config.buildSingboxConfigJson(
        coreNodes,
        // Tags are name#id8 (stable per node, see config.outboundTagFor) —
        // pinning by bare name would re-resolve after every refresh that
        // reshuffles colliding names.
        selectedTag: node == null ? null : config.outboundTagFor(node),
        options: currentCoreOptions(),
      );
    } on ArgumentError catch (e) {
      addLog('error', 'config: ${e.message ?? e}');
      return null;
    } catch (e) {
      addLog('error', 'config: $e');
      return null;
    }
  }

  // -- connection ----------------------------------------------------------

  Future<void> connect() async {
    // Warp-only and DNS-only modes connect without any proxy node.
    final noNodeNeeded = _settings.unblocker == UnblockerMode.warpOnly ||
        _settings.unblocker == UnblockerMode.dnsOnly;
    if (allNodes.isEmpty && !noNodeNeeded) {
      addLog('error', 'no nodes available');
      notifyListeners();
      return;
    }
    if (_status != CoreStatus.disconnected && _status != CoreStatus.error) {
      return;
    }
    final cfg = buildCurrentConfigJson();
    if (cfg == null) {
      notifyListeners();
      return;
    }
    if (_settings.unblocker == UnblockerMode.psiphon) {
      addLog(
        'info',
        'psiphon chain: core dials through local SOCKS '
            '127.0.0.1:${_settings.psiphonPort} (psiphon-tunnel-core must be '
            'running — see docs/PLATFORM_CORE.md)',
      );
    }
    _attemptLogStart = _logs.length;
    _coreFailure = null;
    _alreadyElevated = false;
    try {
      await _core.start(cfg);
      // TUN captures everything by itself; system proxy matters only for the
      // mixed-inbound (TUN-off) desktop setups.
      if (_settings.systemProxyEnabled && !_settings.tunEnabled) {
        await applySystemProxy(true, _settings.mixedPort, log: addLog);
        _systemProxyApplied = true;
      }
    } catch (e) {
      addLog('error', 'connect failed: $e');
    }
  }

  Future<void> disconnect() async {
    try {
      await _core.stop();
    } catch (e) {
      addLog('error', 'disconnect failed: $e');
    } finally {
      await _maybeRestoreSystemProxy();
    }
  }

  Future<bool> isAlwaysOnVpn() async =>
      Platform.isAndroid &&
      _core is NativeProxyCore &&
      await _core.isAlwaysOn();

  Future<void> openVpnSettings() async {
    if (Platform.isAndroid && _core is NativeProxyCore) {
      await _core.openVpnSettings();
    }
  }

  /// True between a connect() that set the OS proxy and its teardown — so a
  /// core crash restores it too (see [_onCoreStatus]).
  bool _systemProxyApplied = false;

  Future<void> _maybeRestoreSystemProxy() async {
    if (!_systemProxyApplied) return;
    _systemProxyApplied = false;
    await applySystemProxy(false, _settings.mixedPort, log: addLog);
  }

  Future<void> testAll() async {
    if (_testing || allNodes.isEmpty) return;
    _testing = true;
    _latency.clear();
    notifyListeners();
    final tester = LatencyTester();
    var done = 0;
    await tester.measureAll(
      allNodes,
      onResult: (id, ms) {
        _latency[id] = ms;
        done++;
        // Throttle rebuilds: a 5665-node list must not notify 5665 times.
        if (done % 100 == 0) notifyListeners();
      },
    );
    _testing = false;
    notifyListeners();
  }

  Future<void> testNode(ProxyNode node) async {
    final tester = LatencyTester();
    final ms = await tester.measure(node);
    _latency[node.id] = ms;
    notifyListeners();
  }

  /// Picks the measurement backend per platform (docs/PLATFORM_CORE.md):
  /// desktop spawns ephemeral sing-box cores when a binary is available;
  /// everywhere else the loopback stand-in keeps the pipeline exercised until
  /// the libbox ephemeral path lands with the mobile bridge. Either way the
  /// log states which one ran, so numbers are never mistaken for real ones.
  SpeedTestBackend _speedTestBackend() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
      case TargetPlatform.linux:
      case TargetPlatform.macOS:
        final binary = findSingboxBinary();
        if (binary != null) {
          addLog(
            'info',
            'speed test backend: ephemeral sing-box core ($binary)',
          );
          return const EphemeralCoreSpeedTestBackend();
        }
        addLog(
          'warn',
          'speed test backend: loopback stand-in — no sing-box binary found; '
              'install it or set $singboxBinaryEnv (docs/PLATFORM_CORE.md)',
        );
        return const LoopbackSpeedTestBackend();
      default:
        addLog(
          'warn',
          'speed test backend: loopback stand-in — the libbox ephemeral-core '
              'path lands with the platform bridge (docs/PLATFORM_CORE.md)',
        );
        return const LoopbackSpeedTestBackend();
    }
  }

  /// Throughput speed test: ping-prefiltered top-N nodes, download-capped
  /// measurement, results ranked and streamed into [speedOf]. The backend is
  /// picked by [_speedTestBackend]; whichever it is, the log says so.
  Future<void> runSpeedTest() async {
    if (_speedTesting || allNodes.isEmpty) return;
    _speedTesting = true;
    _speedTestProgress = 0;
    _speeds.clear();
    notifyListeners();
    try {
      final backend = _speedTestBackend();
      await const SpeedTestOrchestrator().run(
        nodes: allNodes,
        pings: _latency,
        backend: backend,
        onResult: (id, mbps) {
          _speeds[id] = mbps;
          _speedTestProgress++;
          if (_speedTestProgress % 5 == 0) notifyListeners();
        },
      );
      if (_settings.autoSelection != AutoSelectionMode.ping) {
        final best = autoNode;
        if (best != null) {
          addLog('info', 'fastest by speed: ${best.name}');
        }
      }
      await _persistSpeeds();
      addLog('info', 'speed test finished: ${_speeds.length} nodes measured');
    } finally {
      _speedTesting = false;
      notifyListeners();
    }
  }

  /// Speed-test a single node (the long-press / menu path).
  Future<void> speedTestNode(ProxyNode node) async {
    if (_speedTesting) return;
    _speedTesting = true;
    notifyListeners();
    try {
      final backend = _speedTestBackend();
      final mbps = await backend.measure(
        node,
        const SpeedTestConfig(),
        const SpeedTestConfig().listenPortBase,
      );
      if (mbps != null) {
        _speeds[node.id] = mbps;
        addLog('info', '${node.name}: ${mbps.toStringAsFixed(1)} Mb/s');
        await _persistSpeeds();
      } else {
        addLog('warn', '${node.name}: speed test failed');
      }
    } finally {
      _speedTesting = false;
      notifyListeners();
    }
  }

  // -- settings ------------------------------------------------------------

  Future<void> updateSettings(AppSettings next) async {
    _settings = next;
    await _prefs.setString('settings', jsonEncode(_settings.toJson()));
    _restartAutoUpdate();
    notifyListeners();
  }

  /// Auto-update subscriptions (M1): every `settings.autoUpdateMinutes` the
  /// active profile is re-fetched, so new nodes appear without manual
  /// refresh — the behavior Hiddify's "auto update" gives panels. 0 disables.
  /// [refreshActive] already guards overlap via [_refreshing], and the panel
  /// headers (`#profile-update-interval`) stay the user-visible source of
  /// truth in the Feeds screen.
  void _restartAutoUpdate() {
    _autoUpdateTimer?.cancel();
    _autoUpdateTimer = null;
    final minutes = _settings.autoUpdateMinutes;
    if (minutes <= 0) return;
    _autoUpdateTimer = Timer.periodic(Duration(minutes: minutes), (_) {
      unawaited(refreshActive());
    });
    addLog('info', 'auto-update: every $minutes min');
  }

  // -- logs ----------------------------------------------------------------

  void addLog(String level, String message) {
    _logs.add(CoreLogLine(DateTime.now(), level, message));
    if (_logs.length > 500) _logs.removeRange(0, _logs.length - 500);
    if (hasListeners) notifyListeners();
  }

  // -- core events ---------------------------------------------------------

  void _onCoreStatus(CoreStatus s) {
    _status = s;
    if (s == CoreStatus.connected &&
        _selectedNodeId == null &&
        _settings.unblocker != UnblockerMode.dnsOnly &&
        _settings.unblocker != UnblockerMode.warpOnly) {
      _autoHealthTimer?.cancel();
      _autoHealthTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        unawaited(_checkAutoHealth());
      });
      unawaited(_checkAutoHealth());
    } else if (s == CoreStatus.disconnected || s == CoreStatus.error) {
      _autoHealthEpoch++;
      _autoHealthTimer?.cancel();
      _autoHealthTimer = null;
      _autoWorkingTag = null;
    }
    if (s == CoreStatus.error) {
      _classifyFailure();
    } else if (s != CoreStatus.connecting) {
      // Connected / disconnected: a stale banner must not survive a state
      // the user cannot even retry from.
      _coreFailure = null;
      _alreadyElevated = false;
    }
    if ((s == CoreStatus.disconnected || s == CoreStatus.error) &&
        _systemProxyApplied) {
      // The core died on its own — never leave the OS proxy aimed at a dead
      // inbound (that takes the machine's traffic down with it).
      _systemProxyApplied = false;
      unawaited(applySystemProxy(false, _settings.mixedPort, log: addLog));
    }
    notifyListeners();
  }

  /// Auto's TCP/URLTest choice can remain stuck on a blocked server. Validate
  /// actual HTTPS through individual outbounds and switch the live selector
  /// to a working one. Recheck periodically for a network change or failure.
  Future<void> _checkAutoHealth() async {
    if (_autoHealthRunning ||
        _status != CoreStatus.connected ||
        _selectedNodeId != null) {
      return;
    }
    _autoHealthRunning = true;
    final epoch = _autoHealthEpoch;
    final api = ClashApiClient(requestTimeout: const Duration(seconds: 5));
    bool cancelled() =>
        epoch != _autoHealthEpoch ||
        _status != CoreStatus.connected ||
        _selectedNodeId != null;
    try {
      final current = await api.fetchSelectedProxy() ?? _autoWorkingTag;
      if (cancelled()) return;
      if (current != null) {
        final delay = await api.probeProxy(current);
        if (cancelled()) return;
        if (delay != null) {
          _autoWorkingTag = current;
          return;
        }
        addLog(
            'warn', 'auto: current node failed HTTPS check; finding another');
      }
      final candidates = await api.fetchAutoCandidates();
      if (cancelled() || candidates == null || candidates.isEmpty) return;
      addLog('info', 'auto: checking working nodes in the active feed');
      final result = await findWorkingProxy(
        candidates,
        api.probeProxy,
        start: _autoScanOffset,
        cancelled: cancelled,
      );
      if (cancelled()) return;
      if (result == null) {
        _autoScanOffset = (_autoScanOffset + 256) % candidates.length;
        addLog('warn',
            'auto: no working node in this batch; retrying next batch later');
        return;
      }
      if (await api.selectProxy(result.tag) && !cancelled()) {
        _autoWorkingTag = result.tag;
        _autoScanOffset = result.index;
        addLog('info',
            'auto: selected working node ${result.index + 1}/${candidates.length} (${result.delay} ms)');
      }
    } finally {
      api.dispose();
      _autoHealthRunning = false;
    }
  }

  // -- failure hints -------------------------------------------------------

  /// Maps the current attempt's log tail onto a [CoreFailure] for the Home
  /// banner. Unknown failures keep the raw log as the only source of truth.
  void _classifyFailure() {
    _coreFailure = classifyCoreFailure(
      _logs.skip(_attemptLogStart).map((l) => l.message),
    );
    if (_coreFailure?.kind == CoreFailureKind.adminRequired) {
      unawaited(_probeElevation());
    }
  }

  /// Admin-required is only fixable by a restart when the process is NOT
  /// already elevated; when it is, another restart cannot help and the
  /// banner should point at the wintun driver / antivirus instead.
  Future<void> _probeElevation() async {
    final elevated = await isWindowsElevated();
    if (elevated && !_alreadyElevated && _status == CoreStatus.error) {
      _alreadyElevated = true;
      notifyListeners();
    }
  }

  /// Windows: prompts UAC and relaunches Strata elevated so the TUN adapter
  /// can be created, then exits this instance. A cancelled prompt changes
  /// nothing — the log says so and the app stays as it was.
  Future<void> restartAsAdministrator() async {
    if (!Platform.isWindows) return;
    addLog('info', 'restarting as administrator — accept the UAC prompt');
    final launched = await relaunchAsAdministrator();
    if (!launched) {
      addLog('error', 'elevation declined — nothing was restarted');
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }

  /// Desktop fallback when TUN requires elevation or privileges: disable TUN,
  /// ensure system proxy is enabled, and connect over the mixed inbound.
  Future<void> switchToSystemProxyAndConnect() async {
    await updateSettings(
      _settings.copyWith(tunEnabled: false, systemProxyEnabled: true),
    );
    await connect();
  }

  // -- persistence ---------------------------------------------------------

  void _load() {
    final profileJson = _prefs.getStringList('profiles') ?? [];
    _profiles
      ..clear()
      ..addAll(profileJson.map(_profileFromJson).whereType<Profile>());
    _activeProfileIndex =
        _prefs.getInt('activeProfile') ?? (_profiles.isEmpty ? -1 : 0);
    if (_activeProfileIndex >= _profiles.length) {
      _activeProfileIndex = _profiles.length - 1;
    }
    _restoreActiveNodes();
    _selectedNodeId = _prefs.getString('selectedNode');
    final manualJson = _prefs.getStringList('manualNodes') ?? [];
    _manualNodes
      ..clear()
      ..addAll(manualJson.map(_nodeFromJson).whereType<ProxyNode>());
    final warpRaw = _prefs.getString('warpAccount');
    if (warpRaw != null) {
      try {
        final decoded = jsonDecode(warpRaw);
        if (decoded is Map<String, dynamic>) {
          _warpAccount = WarpAccount.fromJson(decoded);
        }
      } on FormatException {
        // Corrupt warp account: drop it.
      }
    }
    final settingsRaw = _prefs.getString('settings');
    if (settingsRaw != null) {
      try {
        final decoded = jsonDecode(settingsRaw);
        if (decoded is Map<String, dynamic>) {
          _settings = AppSettings.fromJson(decoded);
        }
      } on FormatException {
        // Corrupt settings: keep defaults.
      }
    }
    final speedsRaw = _prefs.getString('speedResults');
    if (speedsRaw != null) {
      try {
        final decoded = jsonDecode(speedsRaw);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((k, v) {
            if (v is num) _speeds[k] = v.toDouble();
          });
        }
      } on FormatException {
        // Corrupt speed cache: drop it.
      }
    }
  }

  Future<void> _persistSpeeds() async {
    await _prefs.setString(
      'speedResults',
      jsonEncode(_speeds.map((k, v) => MapEntry(k, v))),
    );
  }

  Future<void> _persistManualNodes() async {
    await _prefs.setStringList(
      'manualNodes',
      _manualNodes.map((n) => jsonEncode(n.toJson())).toList(),
    );
  }

  String _profileNodesKey(String id) => 'profileNodes:$id';

  void _restoreActiveNodes() {
    final profile = activeProfile;
    final cached = profile == null
        ? <String>[]
        : (_prefs.getStringList(_profileNodesKey(profile.id)) ?? <String>[]);
    _nodes = cached.map(_nodeFromJson).whereType<ProxyNode>().toList();
  }

  Future<void> _persistProfiles() async {
    await _prefs.setStringList(
      'profiles',
      _profiles.map((p) => jsonEncode(p.toJson())).toList(),
    );
    await _prefs.setInt('activeProfile', _activeProfileIndex);
    await _persistSelectedNode();
  }

  Future<void> _persistSelectedNode() async {
    if (_selectedNodeId != null) {
      await _prefs.setString('selectedNode', _selectedNodeId!);
    } else {
      await _prefs.remove('selectedNode');
    }
  }

  // -- bootstrap -----------------------------------------------------------

  /// Called once from main(). If the app was built with a baked-in primary
  /// subscription (--dart-define=STRATA_BOOTSTRAP_SUB_URL=...) and the user
  /// has no profiles yet, add it and fetch. Real URLs are never committed to
  /// the repository — see README "Your subscription".
  Future<void> bootstrap() async {
    const url = String.fromEnvironment('STRATA_BOOTSTRAP_SUB_URL');
    if (url.isEmpty) {
      if (activeProfile != null) await refreshActive();
      return;
    }
    if (_profiles.isEmpty) {
      await addProfile('Primary', url);
    } else {
      await refreshActive();
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _autoUpdateTimer?.cancel();
    _autoUpdateTimer = null;
    _autoHealthEpoch++;
    _autoHealthTimer?.cancel();
    for (final s in _coreSubs) {
      s.cancel();
    }
    _coreSubs = [];
    super.dispose();
  }
}

Profile? _profileFromJson(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    return Profile.fromJson(decoded);
  } on FormatException {
    return null;
  }
}

ProxyNode? _nodeFromJson(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    return ProxyNode.fromJson(decoded);
  } on FormatException {
    return null;
  }
}

/// Access [AppState] from any widget below the root. Rebuilds dependents on
/// every notifyListeners().
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
