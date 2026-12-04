/// Bounded HTTPS validation for Auto mode. TCP delay alone can rank a blocked
/// proxy as healthy, especially on networks that accept the server socket but
/// reject the proxy handshake.
library;

import 'dart:async';

typedef WorkingProxy = ({String tag, int delay, int index});

Future<WorkingProxy?> findWorkingProxy(
  List<String> candidates,
  Future<int?> Function(String tag) probe, {
  int start = 0,
  int maxCandidates = 256,
  int batchSize = 8,
  bool Function()? cancelled,
}) async {
  if (candidates.isEmpty || maxCandidates <= 0 || batchSize <= 0) return null;
  final count =
      maxCandidates < candidates.length ? maxCandidates : candidates.length;
  for (var offset = 0; offset < count; offset += batchSize) {
    if (cancelled?.call() ?? false) return null;
    final size = (count - offset) < batchSize ? count - offset : batchSize;
    final results = await Future.wait([
      for (var j = 0; j < size; j++)
        probe(candidates[(start + offset + j) % candidates.length]),
    ]);
    if (cancelled?.call() ?? false) return null;
    WorkingProxy? best;
    for (var j = 0; j < size; j++) {
      final delay = results[j];
      if (delay == null || delay <= 0) continue;
      final index = (start + offset + j) % candidates.length;
      if (best == null || delay < best.delay) {
        best = (tag: candidates[index], delay: delay, index: index);
      }
    }
    if (best != null) return best;
  }
  return null;
}
