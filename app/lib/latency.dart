/// TCP handshake latency — the same rough measure every client uses for its
/// node list ("delay" is not ICMP ping; it measures connect time to the
/// server, before any proxy traffic flows).
///
/// Pure Dart (dart:io). Works on Android, iOS, macOS, Windows and Linux.
library;

import 'dart:async';
import 'dart:io';

import 'models.dart';

class LatencyTester {
  LatencyTester({this.timeout = const Duration(seconds: 5)});

  final Duration timeout;

  /// Returns elapsed connect time in ms, or null on failure/timeout.
  Future<int?> measure(ProxyNode node) async {
    final watch = Stopwatch()..start();
    try {
      final socket = await Socket.connect(
        node.server,
        node.port,
        timeout: timeout,
      );
      watch.stop();
      socket.destroy();
      return watch.elapsedMilliseconds;
    } catch (_) {
      return null;
    }
  }

  /// Measures every node with a bounded worker pool (a 5665-node
  /// subscription must not test sequentially). Reports each result as it
  /// lands so the UI can stream numbers in.
  Future<void> measureAll(
    Iterable<ProxyNode> nodes, {
    required void Function(String id, int? ms) onResult,
    int concurrency = 32,
  }) async {
    final list = nodes.toList();
    var index = 0;
    Future<void> worker() async {
      while (index < list.length) {
        final i = index++;
        final ms = await measure(list[i]);
        onResult(list[i].id, ms);
      }
    }

    final workers = <Future<void>>[];
    for (var i = 0; i < concurrency && i < list.length; i++) {
      workers.add(worker());
    }
    await Future.wait(workers);
  }
}
