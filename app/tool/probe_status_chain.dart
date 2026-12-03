/// End-to-end probe of the desktop core status chain against a real
/// sing-box binary (maintainer tool, not shipped).
///
/// Modes:
///   info   — log level info + clash api: both ready signals fire, status
///            flips to connected within ~1s.
///   silent — log level error + clash api stripped: NO ready signal ever
///            arrives. Regression case for the "tunnel is up but the UI
///            never says connected" bug: the start deadline must flip to
///            connected via the liveness fallback, not to error.
///
///   STRATA_SINGBOX_BIN=/path/to/sing-box dart run tool/probe_status_chain.dart info
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:strata/config.dart' as config;
import 'package:strata/core_contract.dart';
import 'package:strata/core_desktop.dart';
import 'package:strata/models.dart';

Future<void> main(List<String> args) async {
  final mode = args.isNotEmpty ? args[0] : 'info';
  final node = ProxyNode(
    id: 'probe-1',
    name: 'probe-node',
    protocol: ProxyProtocol.socks,
    server: '127.0.0.1',
    port: 1080,
    secret: '',
  ); // unreachable outbound is fine — startup does not dial

  final cfg = jsonDecode(config.buildSingboxConfigJson(
    [node],
    options: config.CoreOptions(
      tunEnabled: false, // no TUN in the probe environment
      logLevel: mode == 'silent' ? 'error' : 'info',
    ),
  )) as Map<String, dynamic>;
  if (mode == 'silent') cfg.remove('experimental'); // poll will never answer
  final json = const JsonEncoder.withIndent('  ').convert(cfg);

  final core = ProcessCore();
  final subs = <StreamSubscription<Object?>>[
    core.statusStream.listen((s) => _stamp('STATUS -> $s')),
    core.logStream.listen((l) => _stamp('core.${l.level}: ${l.message}')),
  ];

  _stamp('--- start() ($mode mode) ---');
  await core.start(json);
  await Future<void>.delayed(const Duration(seconds: 14));
  _stamp('--- final status: ${core.status} ---');
  final ok = mode == 'silent'
      ? core.status == CoreStatus.connected
      : core.status == CoreStatus.connected;
  _stamp(ok ? 'PROBE PASS' : 'PROBE FAIL');
  for (final s in subs) {
    await s.cancel();
  }
  await core.stop();
  exit(ok ? 0 : 1);
}

void _stamp(String message) {
  final now = DateTime.now().toIso8601String().substring(11, 23);
  stdout.writeln('[$now] $message');
}
