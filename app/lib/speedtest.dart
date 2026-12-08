/// Throughput speed test + fastest-node selection.
///
/// The headline feature none of the reference clients have: Hiddify can
/// *display* download speed and *sort* by it, but its Auto group (and every
/// urltest group in the official clients) still selects by delay only.
/// Strata ranks by measured throughput.
///
/// Pipeline (Kumo-style measurement, Hiddify-scale subscriptions):
/// 1. **Ping prefilter** — with 5,665 nodes a full download sweep would move
///    gigabytes; only the `SpeedTestConfig.prefilter` lowest-latency nodes
///    get a real download test (falls back to list order when no pings).
/// 2. **Measure** — each candidate gets an ephemeral single-node core
///    (`config.buildNodeTestConfig`, one mixed inbound on a private port)
///    and a capped download through it; bytes actually received over the
///    wall-clock window → Mb/s. Bounded worker pool, like the latency test.
/// 3. **Rank** — results sorted descending, streamed to the UI as they land.
///
/// Pure Dart (no Flutter imports) so it runs in `dart` and `flutter test`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'config.dart' show buildNodeTestConfigJson;
import 'core_desktop.dart' show findSingboxBinary;
import 'models.dart';

/// How the Auto selector picks a node when the user has not pinned one.
enum AutoSelectionMode {
  /// Lowest measured latency (what every other client's urltest does).
  ping,

  /// Highest measured throughput (requires a speed test to have run).
  speed,

  /// Speed among the ping-decent half — fast nodes that are also reachable
  /// quickly. Falls back to speed, then ping.
  hybrid,
}

/// Knobs of the throughput test. Defaults keep a 20-node sweep under
/// ~90 seconds even on a 4 MiB/s link: 8 MiB cap per node, 8 s wall cap.
class SpeedTestConfig {
  const SpeedTestConfig({
    this.prefilter = 20,
    this.bytesPerTest = 8 << 20,
    this.timeCap = const Duration(seconds: 8),
    this.concurrency = 2,
    this.listenPortBase = 2180,
  });

  /// How many lowest-latency nodes advance to the download stage.
  final int prefilter;

  /// Download size cap per node (the test also stops at [timeCap]).
  final int bytesPerTest;

  /// Wall-clock cap per node, so a dead-slow node cannot stall the sweep.
  final Duration timeCap;

  /// Parallel download tests (each on its own ephemeral inbound port).
  final int concurrency;

  /// First port used for ephemeral mixed inbounds (concurrency adds offsets).
  final int listenPortBase;
}

/// One measured node. [mbps] is megabits per second of *received* payload.
class SpeedTestResult {
  const SpeedTestResult({
    required this.nodeId,
    required this.mbps,
    required this.at,
  });

  final String nodeId;
  final double mbps;
  final DateTime at;

  Map<String, dynamic> toJson() => {
        'nodeId': nodeId,
        'mbps': mbps,
        'at': at.toIso8601String(),
      };

  factory SpeedTestResult.fromJson(Map<String, dynamic> json) =>
      SpeedTestResult(
        nodeId: json['nodeId'] as String,
        mbps: (json['mbps'] as num).toDouble(),
        at: DateTime.tryParse(json['at'] as String) ?? DateTime.now(),
      );
}

/// Where the measurement actually happens. The loopback implementation is a
/// deterministic stand-in so the whole pipeline runs before the platform
/// core bridge (M1) lands; the real backend starts an ephemeral core with
/// `buildNodeTestConfig` and downloads through it — see docs/PLATFORM_CORE.md.
abstract class SpeedTestBackend {
  /// Returns Mb/s for [node], or null when the test failed.
  Future<double?> measure(ProxyNode node, SpeedTestConfig config, int port);
}

class LoopbackSpeedTestBackend implements SpeedTestBackend {
  const LoopbackSpeedTestBackend();

  @override
  Future<double?> measure(
    ProxyNode node,
    SpeedTestConfig config,
    int port,
  ) async {
    // Deterministic pseudo-throughput from the node id: stable across runs
    // and platforms, so rankings are reproducible in tests.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final sum = node.id.codeUnits.fold<int>(0, (a, c) => a + c);
    return 3.0 + (sum % 97) * 1.2;
  }
}

/// Test download served by Cloudflare's speed endpoint; the per-node cap in
/// [SpeedTestConfig.bytesPerTest] cuts the response well before 25 MiB on
/// anything but the fastest links.
const String defaultSpeedTestUrl =
    'https://speed.cloudflare.com/__down?bytes=26214400';

/// Default download endpoints tried in order when [EphemeralCoreSpeedTestBackend]
/// uses the built-in target — shared proxy exit IPs often hit HTTP 429 on
/// Cloudflare's speed endpoint, so CacheFly serves as a clean fallback.
const List<String> defaultSpeedTestUrls = [
  defaultSpeedTestUrl,
  'https://cachefly.cachefly.net/10mb.test',
];

/// The real measurement, milestone M1: for each candidate start an ephemeral
/// sing-box child process with the minimal single-node config
/// (`buildNodeTestConfigJson` — one mixed inbound on the private [port]), and
/// once the inbound accepts connections, pull the capped download *through*
/// `127.0.0.1:<port>` and count the bytes that actually arrive over the
/// wall-clock window.
///
/// Desktop (Windows/Linux/macOS) runs the official sing-box binary found by
/// [findSingboxBinary]. On mobile this returns null until the libbox
/// ephemeral-core path lands with the Android bridge (docs/PLATFORM_CORE.md),
/// so callers keep the loopback stand-in there.
class EphemeralCoreSpeedTestBackend implements SpeedTestBackend {
  const EphemeralCoreSpeedTestBackend({
    this.downloadUrl = defaultSpeedTestUrl,
    this.downloadUrls,
    this.binary,
    this.trace,
  });

  final String downloadUrl;

  /// Optional ordered list of candidate download URLs. When null, a custom
  /// [downloadUrl] uses only that URL, while the default uses
  /// [defaultSpeedTestUrls].
  final List<String>? downloadUrls;

  /// Overrides the binary lookup (tests / embedded builds).
  final String? binary;

  /// Optional diagnostic sink: stage transitions and swallowed failures land
  /// here (the smoke test prints them; the app can wire it to the log screen).
  final void Function(String message)? trace;

  @override
  Future<double?> measure(
    ProxyNode node,
    SpeedTestConfig config,
    int port,
  ) async {
    final bin = binary ?? findSingboxBinary();
    if (bin == null) {
      trace?.call('no sing-box binary found');
      return null;
    }
    final workDir = await Directory.systemTemp.createTemp('strata-node-test-');
    Process? process;
    try {
      final configFile = File('${workDir.path}/config.json');
      await configFile.writeAsString(
        buildNodeTestConfigJson(node, listenPort: port),
      );
      process = await Process.start(
        bin,
        ['run', '-c', configFile.path, '-D', workDir.path],
      );
      // Surface core startup errors instead of failing silently at a stage
      // boundary. The subscription is intentionally fire-and-forget — it
      // dies with the process in the finally below.
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.isNotEmpty) trace?.call('core: $line');
      });
      if (!await _waitPortOpen(port, const Duration(seconds: 6))) {
        trace?.call('mixed inbound $port never opened within 6s');
        return null;
      }
      trace?.call('inbound $port open, downloading');
      final result = await _downloadThrough(config, port);
      trace?.call(
        result == null ? 'download returned null' : 'download: $result Mb/s',
      );
      return result;
    } on Object catch (e) {
      // Any failure (dead node, blocked port, proxy refused) is a null
      // result — the orchestrator already handles unmeasured nodes.
      trace?.call('measure($port) failed: $e');
      return null;
    } finally {
      process?.kill();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      try {
        await workDir.delete(recursive: true);
      } on Object {
        // Windows may still hold the config file open briefly; the OS
        // cleans the temp dir eventually, so this stays best-effort.
      }
    }
  }

  /// Polls the mixed inbound until it accepts TCP, or [deadline] passes.
  Future<bool> _waitPortOpen(int port, Duration deadline) async {
    final end = DateTime.now().add(deadline);
    while (DateTime.now().isBefore(end)) {
      try {
        final socket = await Socket.connect(
          '127.0.0.1',
          port,
          timeout: const Duration(milliseconds: 250),
        );
        socket.destroy();
        return true;
      } on Object {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    return false;
  }

  /// GETs from the candidate URLs through the node, capped by the config's
  /// byte and wall-clock limits. Returns Mb/s — bits per microsecond is
  /// exactly that.
  Future<double?> _downloadThrough(SpeedTestConfig config, int port) async {
    final urls = downloadUrls ??
        (downloadUrl == defaultSpeedTestUrl
            ? defaultSpeedTestUrls
            : [downloadUrl]);
    for (final url in urls) {
      final result = await _downloadSingleUrl(url, config, port);
      if (result != null) return result;
    }
    return null;
  }

  Future<double?> _downloadSingleUrl(
    String url,
    SpeedTestConfig config,
    int port,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    client.findProxy = (uri) => 'PROXY 127.0.0.1:$port';
    final watch = Stopwatch();
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 8));
      final response = await request.close().timeout(
            const Duration(seconds: 10),
          );
      if (response.statusCode != 200) {
        trace?.call('download $url returned HTTP ${response.statusCode}');
        return null;
      }
      watch.start();
      var bytes = 0;
      final readDeadline = config.timeCap + const Duration(seconds: 5);
      await for (final chunk in response.timeout(readDeadline)) {
        bytes += chunk.length;
        if (bytes >= config.bytesPerTest || watch.elapsed >= config.timeCap) {
          break;
        }
      }
      watch.stop();
      // A sample only counts when the node actually delivered a meaningful
      // chunk of the cap — an error page or a stalled open must not rank a
      // node. There is deliberately no minimum DURATION: fast links finish
      // quickly and that is the entire point of the test (found by
      // scripts/smoke_core.dart — a 500 ms floor discarded every fast node).
      if (bytes < config.bytesPerTest ~/ 4 || bytes < 64 * 1024) {
        trace?.call('download $url too small ($bytes bytes)');
        return null;
      }
      if (watch.elapsedMicroseconds <= 0) return null;
      return bytes * 8 / watch.elapsedMicroseconds;
    } on Object catch (e) {
      trace?.call('download $url failed: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Runs the three-stage pipeline over [nodes].
class SpeedTestOrchestrator {
  const SpeedTestOrchestrator();

  Future<List<SpeedTestResult>> run({
    required List<ProxyNode> nodes,
    required Map<String, int?> pings,
    required SpeedTestBackend backend,
    SpeedTestConfig config = const SpeedTestConfig(),
    void Function(String nodeId, double mbps)? onResult,
  }) async {
    final candidates = _prefilter(nodes, pings, config.prefilter);
    final results = <SpeedTestResult>[];
    var index = 0;
    Future<void> worker(int slot) async {
      while (index < candidates.length) {
        final i = index++;
        final node = candidates[i];
        final mbps = await backend.measure(
          node,
          config,
          config.listenPortBase + slot,
        );
        if (mbps != null) {
          final r = SpeedTestResult(
            nodeId: node.id,
            mbps: mbps,
            at: DateTime.now(),
          );
          results.add(r);
          onResult?.call(node.id, mbps);
        }
      }
    }

    final workers = <Future<void>>[];
    for (var slot = 0; slot < config.concurrency; slot++) {
      workers.add(worker(slot));
    }
    await Future.wait(workers);
    results.sort((a, b) => b.mbps.compareTo(a.mbps));
    return results;
  }

  /// Lowest-ping first; unknown-ping nodes trail after the known ones so a
  /// partially tested list still gets fully exercised.
  List<ProxyNode> _prefilter(
    List<ProxyNode> nodes,
    Map<String, int?> pings,
    int limit,
  ) {
    final known = <ProxyNode>[];
    final unknown = <ProxyNode>[];
    for (final n in nodes) {
      (pings[n.id] != null ? known : unknown).add(n);
    }
    known.sort(
      (a, b) => (pings[a.id] ?? 1 << 31).compareTo(pings[b.id] ?? 1 << 31),
    );
    final ordered = [...known, ...unknown];
    return ordered.length <= limit ? ordered : ordered.sublist(0, limit);
  }
}

/// Picks the node [AutoSelectionMode] prefers, or null when there is no
/// usable data. Pure function — tested against hand-built tables.
String? pickFastestTag({
  required List<ProxyNode> nodes,
  required AutoSelectionMode mode,
  required Map<String, int?> pings,
  required Map<String, double> speeds,
}) {
  switch (mode) {
    case AutoSelectionMode.ping:
      ProxyNode? best;
      for (final n in nodes) {
        final p = pings[n.id];
        if (p == null) continue;
        if (best == null || p < (pings[best.id] ?? 1 << 31)) best = n;
      }
      return best?.id;
    case AutoSelectionMode.speed:
      ProxyNode? best;
      for (final n in nodes) {
        final s = speeds[n.id];
        if (s == null) continue;
        if (best == null || s > (speeds[best.id] ?? -1)) best = n;
      }
      return best?.id;
    case AutoSelectionMode.hybrid:
      // Keep nodes whose ping is in the better half of measured pings, then
      // take the fastest of those. A fast node with terrible reachability
      // loses to a slightly slower but responsive one.
      final both = nodes
          .where((n) => pings[n.id] != null && speeds[n.id] != null)
          .toList();
      if (both.isEmpty) return null;
      final sortedPings = both.map((n) => pings[n.id]!).toList()..sort();
      final median = sortedPings[sortedPings.length ~/ 2];
      final decent =
          both.where((n) => (pings[n.id] ?? 1 << 31) <= median).toList();
      ProxyNode? best;
      for (final n in decent) {
        if (best == null || (speeds[n.id] ?? -1) > (speeds[best.id] ?? -1)) {
          best = n;
        }
      }
      return best?.id;
  }
}
