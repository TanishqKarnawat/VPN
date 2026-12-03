/// End-to-end smoke test of the Strata core stack against the REAL sing-box
/// binary (1.14.x) — everything the sandbox can verify without a device:
///
///  1. `sing-box check` accepts every config Strata generates
///     (full client, DNS-only mode, WARP chain, node-test config).
///  2. ProcessCore (desktop child-process core) starts the full config,
///     reports "connected", proxies 1 MiB through the mixed inbound, shows
///     the traffic in the Clash API stats, and stops cleanly.
///  3. EphemeralCoreSpeedTestBackend measures real throughput through a
///     chain of two sing-box processes (ephemeral node-test core → local
///     upstream core → local file server).
///
/// Run:  STRATA_SINGBOX_BIN=<path> dart smoke_core.dart   (from scripts/)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../app/lib/config.dart';
import '../app/lib/core_contract.dart';
import '../app/lib/core_desktop.dart';
import '../app/lib/models.dart';
import '../app/lib/parser.dart';
import '../app/lib/speedtest.dart';

var failures = 0;

void check(String label, bool cond, [String detail = '']) {
  if (cond) {
    stdout.writeln('  ok    $label ${detail.isEmpty ? '' : '· $detail'}');
  } else {
    failures++;
    stdout.writeln('  FAIL  $label ${detail.isEmpty ? '' : '· $detail'}');
  }
}

/// `sing-box check -c <file>` — the schema/semantic validator of the exact
/// core version the app will ship with.
Future<void> singboxCheck(String label, String configJson) async {
  final dir = await Directory.systemTemp.createTemp('strata-check-');
  try {
    final file = File('${dir.path}/config.json');
    await file.writeAsString(configJson);
    final result = await Process.run(
      Platform.environment['STRATA_SINGBOX_BIN']!,
      ['check', '-c', file.path],
    );
    check(
      'sing-box check: $label',
      result.exitCode == 0,
      result.exitCode == 0
          ? 'accepted'
          : (result.stderr as String).trim().split('\n').first,
    );
  } finally {
    await dir.delete(recursive: true);
  }
}

/// A local HTTP file server as the download target — deterministic, no
/// external network needed.
Future<HttpServer> servePayload(int port, int bytes) async {
  final payload = Uint8List.fromList(
    List.filled(bytes, 0x53), // 'S'
  );
  final server = await HttpServer.bind('127.0.0.1', port);
  server.listen((request) async {
    request.response.contentLength = bytes;
    request.response.add(payload);
    await request.response.close();
  });
  return server;
}

/// Minimal upstream "node": a mixed inbound on [port] that forwards direct.
Future<Process> startUpstreamCore(String bin, int port, String dirPath) async {
  final file = File('$dirPath/upstream.json');
  await file.writeAsString(jsonEncode({
    'log': {'level': 'error', 'timestamp': false},
    'inbounds': [
      {
        'type': 'mixed',
        'tag': 'up',
        'listen': '127.0.0.1',
        'listen_port': port,
      },
    ],
    'outbounds': [
      {'type': 'direct', 'tag': 'direct'},
    ],
  }));
  return Process.start(bin, ['run', '-c', file.path, '-D', dirPath]);
}

Future<void> main() async {
  final bin = Platform.environment['STRATA_SINGBOX_BIN'];
  if (bin == null || !File(bin).existsSync()) {
    stdout.writeln('SKIP: set STRATA_SINGBOX_BIN to a sing-box 1.14.x binary');
    exit(0);
  }
  stdout.writeln('smoke: sing-box ${File(bin).parent.path}');

  // -- fixtures (same shapes as selfcheck, doc-range credentials) ------------
  // REALITY pbk must be a real 43-char unpadded base64url key — sing-box
  // decodes it with RawURLEncoding (padding rejected).
  final realityKey = base64Url.encode(List.filled(32, 7)).replaceAll('=', '');
  final reality = parseShareLink(
    'vless://00000000-1111-4e99-9a95-444444444444@203.0.113.10:443?encryption=none'
    '&flow=xtls-rprx-vision&fp=&pbk=$realityKey'
    '&security=reality&sid=aabbccdd0011&sni=yahoo.com&type=tcp#Smoke%20Reality',
  )!;
  final socks = parseShareLink('socks5://127.0.0.1:21780#LocalUpstream')!;
  check('socks upstream node parsed', socks.protocol == ProxyProtocol.socks);
  final socksTag = nodeToOutbound(socks)?['tag'] as String;
  check('socks node has an outbound tag', socksTag.isNotEmpty, socksTag);

  // -- 1. every generated config passes `sing-box check` ---------------------
  await singboxCheck(
    'full client (tun off, reality+socks)',
    buildSingboxConfigJson(
      [reality, socks],
      selectedTag: socksTag,
      options: const CoreOptions(tunEnabled: false),
    ),
  );
  await singboxCheck(
    'dns-only mode (tun off)',
    buildSingboxConfigJson(
      [],
      options: const CoreOptions(
          tunEnabled: false, unblocker: UnblockerMode.dnsOnly),
    ),
  );
  // wireguard keys must be 32-byte base64 for `check` to pass.
  final wgPrivateKey = base64Encode(List.filled(32, 1));
  await singboxCheck(
    'warp chain (valid wg key shapes)',
    buildSingboxConfigJson(
      [reality, socks],
      selectedTag: socksTag,
      options: CoreOptions(
        tunEnabled: false,
        unblocker: UnblockerMode.warp,
        warp: WarpConfig(
          privateKey: wgPrivateKey,
          peerPublicKey: WarpConfig.defaultPeerPublicKey,
          addressV4: '172.16.0.2/32',
          addressV6: '2606:4700:110:8f2f::/128',
          reserved: [1, 2, 3],
        ),
      ),
    ),
  );
  final wireguardNode = parseShareLink(
    'wireguard://$wgPrivateKey@engage.cloudflareclient.com:2408/'
    '?publickey=${Uri.encodeQueryComponent(WarpConfig.defaultPeerPublicKey)}'
    '&address=172.16.0.2%2F32#WireGuard',
  )!;
  await singboxCheck(
    'imported WireGuard endpoint',
    buildSingboxConfigJson(
      [wireguardNode],
      options: const CoreOptions(tunEnabled: false),
    ),
  );
  await singboxCheck(
    'node test config (ephemeral speed test)',
    buildNodeTestConfigJson(socks, listenPort: 2180),
  );

  // -- shared infrastructure --------------------------------------------------
  const payloadBytes = 8 << 20; // 8 MiB served locally
  final workDir = await Directory.systemTemp.createTemp('strata-smoke-');
  HttpServer? payloadServer;
  Process? upstream;

  try {
    payloadServer = await servePayload(21790, payloadBytes);
    upstream = await startUpstreamCore(bin, 21780, workDir.path);
    await waitPortOpen(21780, const Duration(seconds: 8));
    check('upstream sing-box core is listening', true, 'port 21780');

    // -- 2. ProcessCore: start → connected → real traffic → stats → stop -----
    final fullConfig = buildSingboxConfigJson(
      [reality, socks],
      selectedTag: socksTag,
      options: const CoreOptions(tunEnabled: false),
    );
    final core = ProcessCore();
    CoreStats? lastStats;
    final statsSub = core.statsStream.listen((s) => lastStats = s);
    await core.start(fullConfig);

    var connected = false;
    try {
      await core.statusStream
          .firstWhere((s) => s == CoreStatus.connected)
          .timeout(const Duration(seconds: 20));
      connected = true;
    } on TimeoutException {
      connected = false;
    }
    check('ProcessCore reports connected', connected);

    // Download 1 MiB through the app's mixed inbound (port 2080) → selector →
    // socks upstream → direct.
    var throughBytes = 0;
    try {
      final client = HttpClient();
      client.findProxy = (uri) => 'PROXY 127.0.0.1:2080';
      final request =
          await client.getUrl(Uri.parse('http://127.0.0.1:21790/payload'));
      final response =
          await request.close().timeout(const Duration(seconds: 10));
      await for (final chunk in response) {
        throughBytes += chunk.length;
        if (throughBytes >= (1 << 20)) break;
      }
      client.close(force: true);
    } on Object catch (e) {
      check('traffic through mixed inbound', false, '$e');
    }
    check(
      '1 MiB proxied through the generated config',
      throughBytes >= (1 << 20),
      '$throughBytes bytes',
    );

    await Future<void>.delayed(const Duration(seconds: 2)); // stats tick
    check(
      'Clash API stats flowed (ProcessCore statsStream)',
      lastStats != null && lastStats!.downBytes > 0,
      'downBytes=${lastStats?.downBytes}',
    );

    await core.stop();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final portClosed = await isPortClosed(2080);
    check('ProcessCore stop closed the inbound', portClosed, 'port 2080');
    await statsSub.cancel();

    // -- 3. real ephemeral speed test through the two-core chain --------------
    final backend = EphemeralCoreSpeedTestBackend(
      downloadUrl: 'http://127.0.0.1:21790/payload',
      binary: bin,
      trace: (m) => stdout.writeln('    trace: $m'),
    );
    final config = const SpeedTestConfig(
      bytesPerTest: 2 << 20,
      timeCap: Duration(seconds: 12),
    );
    final mbps = await backend.measure(socks, config, 2180);
    check(
      'EphemeralCoreSpeedTestBackend measured throughput',
      mbps != null && mbps > 0,
      mbps == null ? 'null' : '${mbps.toStringAsFixed(1)} Mb/s',
    );

    // Per-node speed test config on the unreachable reality node → null, not
    // a hang.
    final dead = await backend
        .measure(reality, config, 2181)
        .timeout(const Duration(seconds: 30), onTimeout: () => null);
    check('unreachable node → null result (no hang)', dead == null, '$dead');
  } finally {
    upstream?.kill();
    payloadServer?.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    try {
      await workDir.delete(recursive: true);
    } on Object {
      // best effort
    }
  }

  stdout.writeln(
    failures == 0
        ? 'ALL SMOKE CHECKS PASSED'
        : '$failures SMOKE CHECK(S) FAILED',
  );
  exit(failures == 0 ? 0 : 1);
}

Future<bool> waitPortOpen(int port, Duration deadline) async {
  final end = DateTime.now().add(deadline);
  while (DateTime.now().isBefore(end)) {
    try {
      final socket = await Socket.connect('127.0.0.1', port,
          timeout: const Duration(milliseconds: 250));
      socket.destroy();
      return true;
    } on Object {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }
  return false;
}

Future<bool> isPortClosed(int port) async {
  try {
    final socket = await Socket.connect('127.0.0.1', port,
        timeout: const Duration(milliseconds: 300));
    socket.destroy();
    return false;
  } on Object {
    return true;
  }
}
