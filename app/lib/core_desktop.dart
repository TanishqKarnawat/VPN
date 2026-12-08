/// Desktop core: the official sing-box release binary as a child process.
///
/// Milestone M1 of docs/PLATFORM_CORE.md ("Windows / Linux / macOS — child
/// process, ships first"). It implements the exact same [ProxyCore] contract
/// as [NativeProxyCore] (libbox on mobile) and [LoopbackProxyCore] (the demo
/// stand-in), so the UI never knows the difference. A core crash kills this
/// process only — the Flutter app survives, which is the point of running the
/// core out-of-process on desktops.
///
/// Wiring, per docs/PLATFORM_CORE.md:
/// - `start` writes the config JSON to `<core dir>/config.json` and spawns
///   `sing-box run -c <file> -D <dir>`. stdout/stderr stream into the log
///   channel; the "sing-box started" line (or the first successful Clash API
///   poll) flips the status to connected.
/// - Stats come from the Clash API the generated config already enables
///   (`experimental.clash_api.external_controller` = `127.0.0.1:9090`, see
///   lib/config.dart): `GET /connections` → downloadTotal/uploadTotal/peers.
/// - `stop` sends SIGTERM, escalates to SIGKILL after a grace period.
///
/// Pure dart:io — no Flutter imports — so scripts/selfcheck.dart can exercise
/// the binary lookup and this file stays lintable without the framework.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'core_contract.dart';

/// Runtime override for the core binary. `--dart-define` variants are baked
/// into the build; this is read on every start so a dev machine can point at
/// a freshly built sing-box without rebuilding the app.
const String singboxBinaryEnv = 'STRATA_SINGBOX_BIN';

/// Port of path_provider's `getApplicationSupportDirectory` for the three
/// desktop platforms, without pulling the plugin into the pure layer.
Directory coreSupportDir() {
  final home = Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '.';
  final String base;
  switch (Platform.operatingSystem) {
    case 'windows':
      base = Platform.environment['APPDATA'] ?? '$home/AppData/Roaming';
      return Directory('$base/strata');
    case 'macos':
      return Directory('$home/Library/Application Support/strata');
    default: // linux and anything unix-ish
      base = Platform.environment['XDG_DATA_HOME'] ?? '$home/.local/share';
      return Directory('$base/strata');
  }
}

/// The directory the core config and a bundled binary live in:
/// `<application support>/core/`.
Directory coreDir() => Directory('${coreSupportDir().path}/core');

/// Guard file holding the pid of the running core: `<core dir>/core.pid`.
/// Written on every spawn; the next start() reaps that process if it is
/// still alive — a core orphaned by a crash or a forced exit keeps the TUN
/// adapter (and the tunnel!) running with nobody owning it, which makes the
/// next start die with "The object already exists".
File corePidFile() => File('${coreDir().path}/core.pid');

/// Parsed pid from the guard file content, or null (missing / garbage).
int? parseCorePid(String? content) {
  if (content == null) return null;
  final pid = int.tryParse(content.trim());
  return (pid == null || pid <= 0) ? null : pid;
}

/// True when a tasklist/ps listing proves the process behind a pid is a
/// sing-box core. Pids get reused; this is what keeps the guard from ever
/// killing an unrelated process.
bool listingShowsSingbox(String listing) {
  final lower = listing.toLowerCase();
  return lower.contains('sing-box') || lower.contains('sing_box');
}

/// Probe: is [pid] alive right now, and is it a sing-box? Windows uses
/// tasklist, everything else ps. False on any failure — a dead probe must
/// never trigger a kill.
Future<bool> pidAlive(int pid) async {
  try {
    if (Platform.isWindows) {
      final result = await Process.run('tasklist', [
        '/FI',
        'PID eq $pid',
        '/FO',
        'CSV',
        '/NH',
      ]);
      return listingShowsSingbox(result.stdout.toString());
    }
    final result = await Process.run('ps', ['-p', '$pid', '-o', 'comm=']);
    return listingShowsSingbox(result.stdout.toString());
  } on Object {
    return false;
  }
}

/// Result of the orphan sweep before a fresh start.
class OrphanCleanup {
  const OrphanCleanup({
    this.pid,
    this.killed = false,
    this.wasAlive = false,
    this.note,
  });

  /// Pid found in the guard file, when there was one.
  final int? pid;

  /// True when a live orphan was terminated.
  final bool killed;

  /// True when the probe proved the orphan was alive before the kill
  /// attempt — the distinguisher between "killed" and "alive but untouchable".
  final bool wasAlive;

  /// Short explanation when nothing was killed (for the log).
  final String? note;
}

/// Kills a sing-box left running by a previous app instance, then removes
/// the guard file. Injectable [probe] and [killer] keep this unit-testable
/// without spawning real processes.
Future<OrphanCleanup> killOrphanedCore({
  File? pidFile,
  Future<bool> Function(int pid)? probe,
  Future<bool> Function(int pid)? killer,
}) async {
  final file = pidFile ?? corePidFile();
  final probeFn = probe ?? pidAlive;
  final killFn =
      killer ?? (int pid) async => Process.killPid(pid, ProcessSignal.sigkill);

  int? pid;
  try {
    pid = parseCorePid(file.existsSync() ? file.readAsStringSync() : null);
  } on Object {
    return const OrphanCleanup(note: 'pid guard file unreadable');
  }
  if (pid == null) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on Object {
      // ignore — housekeeping must never fail a start
    }
    return const OrphanCleanup(note: 'stale pid guard file removed');
  }

  bool alive = false;
  try {
    alive = await probeFn(pid);
  } on Object {
    alive = false;
  }
  if (!alive) {
    try {
      file.deleteSync();
    } on Object {
      // ignore
    }
    return OrphanCleanup(pid: pid, note: 'core from an earlier run is gone');
  }

  bool killed = false;
  try {
    killed = await killFn(pid);
  } on Object {
    killed = false;
  }
  try {
    file.deleteSync();
  } on Object {
    // ignore
  }
  return OrphanCleanup(
    pid: pid,
    killed: killed,
    wasAlive: true,
    note: killed ? null : 'could not kill the orphaned core',
  );
}

/// Locates a sing-box binary for the desktop core and the ephemeral
/// speed-test cores. Order:
/// 1. `$STRATA_SINGBOX_BIN`
/// 2. `<core dir>/sing-box(.exe)` — where the release packaging drops it
/// 3. `sing-box(.exe)` on `PATH`
/// 4. well-known install locations (brew, apt-style, scoop-style)
///
/// Returns an absolute path, or null; callers log why they fell back.
String? findSingboxBinary() {
  final exe = Platform.isWindows ? 'sing-box.exe' : 'sing-box';
  final env = Platform.environment[singboxBinaryEnv];
  if (env != null && File(env).existsSync()) return File(env).absolute.path;

  // Release archives can carry the core beside the desktop runner. Keep the
  // writable config and pid files in application support, not in the bundle.
  final exeDir = File(Platform.resolvedExecutable).parent;
  final appBundle = '${exeDir.path}/core/$exe';
  if (File(appBundle).existsSync()) return appBundle;
  if (Platform.isMacOS) {
    final resourcesBundle = '${exeDir.parent.path}/Resources/core/$exe';
    if (File(resourcesBundle).existsSync()) return resourcesBundle;
  }

  final bundled = '${coreDir().path}/$exe';
  if (File(bundled).existsSync()) return bundled;

  final pathVar = Platform.environment['PATH'] ?? '';
  final separator = Platform.isWindows ? ';' : ':';
  for (final dir in pathVar.split(separator)) {
    if (dir.isEmpty) continue;
    final candidate = '$dir/$exe';
    if (File(candidate).existsSync()) return candidate;
  }

  final home = Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '.';
  final extraDirs = <String>[
    if (Platform.isMacOS) ...['/opt/homebrew/bin', '/usr/local/bin'],
    if (Platform.isWindows)
      '${Platform.environment['LOCALAPPDATA'] ?? '$home/AppData/Local'}/Programs/sing-box',
    '/usr/local/bin',
    '/usr/bin',
    '$home/.local/bin',
  ];
  for (final dir in extraDirs) {
    final candidate = '$dir/$exe';
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

/// Poll cadence of the Clash API stats endpoint; 1 Hz like the mobile bridge.
const Duration statsInterval = Duration(seconds: 1);

/// How long `stop()` waits after SIGTERM before SIGKILL.
const Duration killGrace = Duration(seconds: 3);

/// How long a start may take before the readiness decision (see
/// [startTimeoutAction]) runs.
const Duration startTimeout = Duration(seconds: 10);

/// What the start-timeout timer should do when no ready signal has arrived
/// within [startTimeout].
enum StartTimeoutAction {
  /// A ready signal already arrived (or the state moved on) — do nothing.
  none,

  /// The core process is still alive: it accepted the config and started.
  /// Every startup failure (bad config, TUN access denied, missing driver)
  /// FATAL-exits within a second of spawn — verified against sing-box
  /// 1.14.x — so a process that is still running IS tunneling, even when
  /// its log lines and the Clash API are (still) unreadable to us. Marking
  /// connected here is what keeps the UI honest when a slow first launch
  /// (antivirus scanning a freshly installed exe, remote rule-set
  /// downloads through the new tunnel) outlives [startTimeout]: the
  /// alternative — reporting an error while the tunnel is actually up —
  /// is exactly the "VPN works but the app says it is not connected" bug.
  markConnectedByLiveness,

  /// The process is gone without the exit handler having run (belt and
  /// braces) — report a failed start.
  failStart,
}

/// Pure decision for the start-timeout timer. [processAlive] is the
/// spawn-handle still being set (it is cleared by the exit handler).
StartTimeoutAction startTimeoutAction({
  required bool connected,
  required CoreStatus status,
  required bool processAlive,
}) {
  if (connected || status != CoreStatus.connecting) {
    return StartTimeoutAction.none;
  }
  return processAlive
      ? StartTimeoutAction.markConnectedByLiveness
      : StartTimeoutAction.failStart;
}

/// The readiness line sing-box writes once every service is up, e.g.
/// `+0000 2026-12-03 15:23:12 INFO sing-box started (0.00s)`. Case-insensitive
/// on purpose — the log format has changed around this line before.
bool isCoreReadyLine(String line) =>
    line.toLowerCase().contains('sing-box started');

/// Child-process core. One instance owns one sing-box process; `start` while
/// running is a no-op, a crashed process surfaces as [CoreStatus.error].
class ProcessCore implements ProxyCore {
  final _statusCtrl = StreamController<CoreStatus>.broadcast();
  final _statsCtrl = StreamController<CoreStats>.broadcast();
  final _logCtrl = StreamController<CoreLogLine>.broadcast();

  Process? _process;
  Timer? _statsTimer;
  Timer? _startDeadline;
  StreamSubscription? _stdoutSub, _stderrSub;
  bool _stopping = false;
  bool _connected = false;
  DateTime? _startedAt;

  /// Set when a live orphan survived the pre-start sweep (see start()):
  /// the most likely cause of our own spawn failing with the TUN busy.
  bool orphanUnkillable = false;

  @override
  CoreStatus get status => _status;
  CoreStatus _status = CoreStatus.disconnected;

  @override
  Stream<CoreStatus> get statusStream => _statusCtrl.stream;

  @override
  Stream<CoreStats> get statsStream => _statsCtrl.stream;

  @override
  Stream<CoreLogLine> get logStream => _logCtrl.stream;

  void _setStatus(CoreStatus s) {
    _status = s;
    _statusCtrl.add(s);
  }

  void _log(String level, String message) {
    _logCtrl.add(CoreLogLine(DateTime.now(), level, message));
  }

  @override
  Future<void> start(String configJson) async {
    if (_status == CoreStatus.connecting ||
        _status == CoreStatus.connected ||
        _status == CoreStatus.disconnecting) {
      return;
    }
    _setStatus(CoreStatus.connecting);
    final bin = findSingboxBinary();
    if (bin == null) {
      _fail(
        'sing-box binary not found — install it (github.com/SagerNet/sing-box'
        '/releases), drop it into ${coreDir().path}, or set $singboxBinaryEnv',
      );
      return;
    }
    // Reap a core orphaned by an earlier run before spawning ours: it keeps
    // the TUN adapter busy, which would fail our start with
    // "The object already exists" (see core_failure.dart's tunConflict).
    final orphan = await killOrphanedCore();
    if (orphan.killed) {
      _log(
        'warn',
        'killed orphaned core (pid ${orphan.pid}) from an earlier run — it '
            'still held the TUN adapter',
      );
    } else if (orphan.pid != null && orphan.note != null) {
      _log('warn', 'core guard: ${orphan.note}');
    }
    // A live orphan we could not kill (e.g. an elevated core from an earlier
    // run vs. this non-elevated instance) will make our own spawn fail with
    // the TUN adapter busy — say exactly that instead of a generic error.
    orphanUnkillable = orphan.wasAlive && !orphan.killed;
    try {
      final dir = coreDir();
      await dir.create(recursive: true);
      final configFile = File('${dir.path}/config.json');
      await configFile.writeAsString(configJson);
      _log('info', 'starting core: $bin run -c ${configFile.path}');
      _process = await Process.start(bin, [
        'run',
        '-c',
        configFile.path,
        '-D',
        dir.path,
      ]);
      // Remember the child so the next start — possibly from a future app
      // run — can reap it if this process dies without stop().
      try {
        corePidFile().writeAsStringSync('${_process!.pid}');
      } on Object {
        // ignore — the job-object reaper in the Windows runner covers this;
        // on other platforms a manual cleanup is always possible.
      }
    } on Object catch (e) {
      _fail(
        orphanUnkillable
            ? 'core failed to launch: $e — a sing-box from an earlier run '
                'could not be stopped and still holds the TUN adapter; '
                'restart Strata as administrator (or end sing-box.exe in '
                'Task Manager) and retry'
            : 'core failed to launch: $e',
      );
      return;
    }

    _stopping = false;
    _connected = false;
    _startedAt = DateTime.now();
    // allowMalformed + cancelOnError:false: a single non-UTF-8 byte (node
    // names come straight from subscriptions) must never throw away the
    // output stream — that would silence the readiness line, the failure
    // signatures AND the in-app log feed at once.
    _stdoutSub = _process!.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_onCoreLine, cancelOnError: false, onError: _onStreamError);
    _stderrSub = _process!.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_onCoreLine, cancelOnError: false, onError: _onStreamError);
    // The exit handler owns the post-exit transition; nothing to cancel —
    // a Future cannot be aborted, so just chain it.
    _process!.exitCode.then(_onProcessExit);
    _startDeadline = Timer(startTimeout, () {
      switch (startTimeoutAction(
        connected: _connected,
        status: _status,
        processAlive: _process != null,
      )) {
        case StartTimeoutAction.none:
          break;
        case StartTimeoutAction.markConnectedByLiveness:
          // No log line, no Clash API answer — but the process is running,
          // so the tunnel is up (any startup failure would have exited by
          // now, see [startTimeoutAction]). Never report an error while the
          // tunnel is serving traffic.
          _log(
            'warn',
            'no ready signal in ${startTimeout.inSeconds}s but the core '
                'process is running — marking connected (slow first start, '
                'often antivirus or first-time rule-set downloads)',
          );
          _markConnected();
        case StartTimeoutAction.failStart:
          _fail(
            'core did not report ready within '
            '${startTimeout.inSeconds}s (check the logs — often a config error)',
          );
      }
    });
    _statsTimer = Timer.periodic(statsInterval, (_) => _pollStats());
  }

  /// A stream error (decode glitch, pipe closed mid-line) is logged and
  /// swallowed — the other signal (Clash API poll, start-timeout liveness
  /// fallback) still decides the state.
  void _onStreamError(Object e, StackTrace st) {
    _log('warn', 'core output stream error: $e');
  }

  /// sing-box writes its lifecycle log to stderr; the started line is the
  /// readiness signal even when the Clash API is not reachable.
  void _onCoreLine(String line) {
    if (line.isEmpty) return;
    final level = line.contains('[error]') || line.contains('FATAL')
        ? 'error'
        : line.contains('[warn]') || line.contains('[warning]')
            ? 'warn'
            : 'info';
    _log(level, line);
    if (!_connected &&
        isCoreReadyLine(line) &&
        _status == CoreStatus.connecting) {
      _markConnected();
    }
  }

  void _markConnected() {
    _connected = true;
    _startDeadline?.cancel();
    _startDeadline = null;
    if (_status != CoreStatus.connected) _setStatus(CoreStatus.connected);
  }

  /// Clash API: `GET /connections` → totals + live connection count. Failing
  /// polls are skipped (the next tick retries) — only the start deadline
  /// turns persistent silence into an error.
  Future<void> _pollStats() async {
    if (_process == null || _stopping) return;
    final client = HttpClient();
    client.connectionTimeout = const Duration(milliseconds: 700);
    try {
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:9090/connections'),
      );
      final response = await request.close();
      // A bound-but-stalled endpoint must not wedge this tick forever — the
      // next tick retries with a fresh client.
      final body = await response
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(const Duration(seconds: 2));
      final map = jsonDecode(body) as Map<String, dynamic>;
      if (!_connected) _markConnected();
      _statsCtrl.add(
        CoreStats(
          upBytes: (map['uploadTotal'] as num?)?.toInt() ?? 0,
          downBytes: (map['downloadTotal'] as num?)?.toInt() ?? 0,
          connections: (map['connections'] as List?)?.length ?? 0,
          uptime: DateTime.now().difference(_startedAt ?? DateTime.now()),
        ),
      );
    } on Object {
      // Not up yet, or clash_api disabled in the config — keep going until
      // the start deadline decides.
    } finally {
      client.close(force: true);
    }
  }

  void _onProcessExit(int code) {
    _clearPidFile();
    _teardown();
    if (_stopping) {
      _setStatus(CoreStatus.disconnected);
    } else if (!_connected && code != 0) {
      _fail('core exited during start (code $code)');
    } else {
      _log('warn', 'core exited unexpectedly (code $code)');
      _setStatus(code == 0 ? CoreStatus.disconnected : CoreStatus.error);
    }
  }

  void _fail(String message) {
    _log('error', message);
    _setStatus(CoreStatus.error);
  }

  /// Removes the guard file — but only while it still names OUR child, so
  /// two concurrent instances can never erase each other's guard.
  void _clearPidFile() {
    final process = _process;
    if (process == null) return;
    try {
      final file = corePidFile();
      if (file.existsSync() &&
          file.readAsStringSync().trim() == '${process.pid}') {
        file.deleteSync();
      }
    } on Object {
      // ignore
    }
  }

  void _teardown() {
    _statsTimer?.cancel();
    _statsTimer = null;
    _startDeadline?.cancel();
    _startDeadline = null;
    _stdoutSub?.cancel();
    _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    _process = null;
  }

  @override
  Future<void> stop() async {
    final process = _process;
    if (process == null || _stopping) return;
    _stopping = true;
    if (_status != CoreStatus.disconnecting) {
      _setStatus(CoreStatus.disconnecting);
    }
    process.kill();
    // SIGTERM is enough for a well-behaved core; escalate so a hung tunnel
    // can never wedge the UI.
    var exited = false;
    try {
      await process.exitCode.timeout(killGrace);
      exited = true;
    } on TimeoutException {
      exited = false;
    }
    if (!exited) {
      process.kill(ProcessSignal.sigkill);
      _log('warn', 'core ignored SIGTERM — killed');
    }
    // _onProcessExit finishes the transition; the belt-and-braces fallback
    // below only runs if the exit event never arrives.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (_status != CoreStatus.disconnected && _process == null) {
      _teardown();
      _setStatus(CoreStatus.disconnected);
    }
  }
}
