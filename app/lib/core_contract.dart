/// The core contract shared by every implementation and both worlds: pure
/// Dart types (no Flutter imports) so the desktop child-process core, the
/// speed-test backends and scripts/selfcheck.dart can all use them without
/// the framework.
///
/// Implementations: NativeProxyCore + LoopbackProxyCore (core.dart),
/// ProcessCore (core_desktop.dart); the per-platform pick happens in
/// core_setup.dart's createCore().
library;

/// Lifecycle of the proxy core, as reported on [ProxyCore.statusStream].
enum CoreStatus { disconnected, connecting, connected, disconnecting, error }

class CoreStats {
  const CoreStats({
    this.upBytes = 0,
    this.downBytes = 0,
    this.connections = 0,
    this.uptime = Duration.zero,
  });

  final int upBytes;
  final int downBytes;
  final int connections;
  final Duration uptime;
}

class CoreLogLine {
  const CoreLogLine(this.time, this.level, this.message);

  final DateTime time;
  final String level;
  final String message;
}

abstract class ProxyCore {
  CoreStatus get status;
  Stream<CoreStatus> get statusStream;
  Stream<CoreStats> get statsStream;
  Stream<CoreLogLine> get logStream;

  /// Starts the core with a full sing-box config JSON.
  Future<void> start(String configJson);
  Future<void> stop();
}
