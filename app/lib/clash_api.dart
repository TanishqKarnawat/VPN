/// Clash REST client for the API the generated config already exposes
/// (`experimental.clash_api.external_controller` = `127.0.0.1:9090`, see
/// config.dart). `ProcessCore` polls `GET /connections` for aggregate stats;
/// this client adds the per-connection view and the close actions for the
/// Live dashboard tab.
///
/// Pure Dart (dart:io + dart:convert — no Flutter), same as parser.dart and
/// core_desktop.dart, so scripts/selfcheck.dart exercises it too. All
/// endpoints fail soft: an unreachable core returns null/false instead of
/// throwing, because the caller polls once a second and a connect-in-progress
/// is a normal state, not an error.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One row of the Clash API `GET /connections` response. Fields mirror the
/// clash_api JSON sing-box emits (metadata.destinationPort is a string there).
class ClashConnection {
  const ClashConnection({
    required this.id,
    required this.network,
    required this.inboundType,
    required this.source,
    required this.destination,
    required this.host,
    required this.upload,
    required this.download,
    required this.start,
    required this.chains,
    required this.rule,
    required this.rulePayload,
  });

  final String id;

  /// 'tcp' or 'udp'.
  final String network;

  /// Inbound that produced the connection ('tun', 'mixed', …).
  final String inboundType;

  /// `ip:port` of the local peer (the app making the request).
  final String source;

  /// `ip:port` of the remote server the traffic actually goes to.
  final String destination;

  /// Sniffed domain, empty when the connection never sniffed one.
  final String host;

  final int upload;
  final int download;
  final DateTime start;

  /// Outbound path. sing-box lists it innermost-first: [selected node,
  /// transport…]; display as-is rather than claiming a direction.
  final List<String> chains;

  /// Matched rule ('RuleSet/…', 'IpIsPrivate', 'Final', …).
  final String rule;

  /// Payload the rule matched on (domain / IP / port), empty when none.
  final String rulePayload;

  Duration get age => DateTime.now().difference(start);

  /// What the row title shows: the sniffed host, else the destination.
  String get displayHost => host.isNotEmpty ? host : destination;

  static ClashConnection? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final meta = json['metadata'];
    String metaStr(String key) =>
        meta is Map<String, dynamic> ? (meta[key] ?? '').toString() : '';
    final started = DateTime.tryParse((json['start'] ?? '').toString());
    return ClashConnection(
      id: id,
      network: (json['network'] ?? metaStr('network')).toString(),
      inboundType: metaStr('type'),
      source: '${metaStr('sourceIP')}:${metaStr('sourcePort')}',
      destination: '${metaStr('destinationIP')}:${metaStr('destinationPort')}',
      host: metaStr('host'),
      upload: (json['upload'] as num?)?.toInt() ?? 0,
      download: (json['download'] as num?)?.toInt() ?? 0,
      start: started ?? DateTime.now(),
      chains: [
        if (json['chains'] is List)
          for (final c in json['chains'] as List)
            if (c != null) c.toString(),
      ],
      rule: (json['rule'] ?? '').toString(),
      rulePayload: (json['rulePayload'] ?? '').toString(),
    );
  }
}

/// Snapshot of `GET /connections`: totals plus the live connection rows.
class ClashConnectionsSnapshot {
  const ClashConnectionsSnapshot({
    this.uploadTotal = 0,
    this.downloadTotal = 0,
    this.connections = const [],
  });

  final int uploadTotal;
  final int downloadTotal;
  final List<ClashConnection> connections;

  static ClashConnectionsSnapshot fromJson(Map<String, dynamic> json) =>
      ClashConnectionsSnapshot(
        uploadTotal: (json['uploadTotal'] as num?)?.toInt() ?? 0,
        downloadTotal: (json['downloadTotal'] as num?)?.toInt() ?? 0,
        connections: [
          if (json['connections'] is List)
            for (final c in json['connections'] as List)
              if (c is Map<String, dynamic>)
                if (ClashConnection.fromJson(c) case final conn?) conn,
        ],
      );
}

/// Polls and drives the core's clash_api. One instance owns one keep-alive
/// [HttpClient]; [dispose] releases it. The default endpoint matches the
/// config builder's fixed `external_controller`.
class ClashApiClient {
  ClashApiClient({
    this.host = '127.0.0.1',
    this.port = 9090,
    this.requestTimeout = const Duration(milliseconds: 800),
    HttpClient? client,
  }) : _client = client;

  final String host;
  final int port;
  final Duration requestTimeout;

  HttpClient? _client;
  bool _disposed = false;

  HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = requestTimeout
    ..idleTimeout = const Duration(seconds: 15);

  Uri _uri(String path) => Uri.parse('http://$host:$port$path');

  /// Latest connections snapshot, or null when the core is unreachable or
  /// answered garbage (connecting / clash_api disabled / crash in progress).
  Future<ClashConnectionsSnapshot?> fetchConnections() => _getJson(
        '/connections',
        ClashConnectionsSnapshot.fromJson,
      );

  /// The selector's current outbound, which can change independently of the
  /// UI's last choice (for example after a network change or API switch).
  Future<String?> fetchSelectedProxy() =>
      _getJson<String?>('/proxies/PROXY', (json) {
        final now = json['now'];
        return now is String && now.isNotEmpty ? now : null;
      });

  /// Tags in the core's Auto group, in subscription order. The core omits
  /// unsupported nodes, so callers must use this list rather than the feed.
  Future<List<String>?> fetchAutoCandidates() => _getJson('/proxies', (json) {
        final proxies = json['proxies'];
        if (proxies is! Map) return <String>[];
        final group = proxies['auto'];
        if (group is! Map || group['all'] is! List) return <String>[];
        return (group['all'] as List).whereType<String>().toList();
      }, timeout: const Duration(seconds: 5));

  /// A successful HTTPS response through this outbound proves more than a
  /// TCP handshake to its server. Null means the node did not pass.
  Future<int?> probeProxy(
    String tag, {
    String url = 'https://www.cloudflare.com/cdn-cgi/trace',
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final path = '/proxies/${Uri.encodeComponent(tag)}/delay?'
        'url=${Uri.encodeQueryComponent(url)}&timeout=${timeout.inMilliseconds}';
    final result = await _getJson(
      path,
      (json) => (json['delay'] as num?)?.toInt(),
      timeout: timeout + const Duration(seconds: 2),
    );
    return result != null && result > 0 ? result : null;
  }

  Future<bool> selectProxy(String tag) async {
    if (_disposed) return false;
    try {
      final request =
          await _http.putUrl(_uri('/proxies/PROXY')).timeout(requestTimeout);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'name': tag}));
      final response = await request.close().timeout(requestTimeout);
      await response.drain<void>().timeout(requestTimeout);
      return response.statusCode >= 200 && response.statusCode < 300;
    } on Object {
      return false;
    }
  }

  Future<bool> closeConnection(String id) =>
      _delete('/connections/${Uri.encodeComponent(id)}');

  /// Closes every live connection (the selector switch keeps the tunnel up).
  Future<bool> closeAllConnections() => _delete('/connections');

  Future<T?> _getJson<T>(String path, T Function(Map<String, dynamic>) parse,
      {Duration? timeout}) async {
    if (_disposed) return null;
    final limit = timeout ?? requestTimeout;
    try {
      final response =
          await _http.getUrl(_uri(path)).then((r) => r.close()).timeout(limit);
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join().timeout(limit);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      return parse(decoded);
    } on Object {
      // Core not up yet, port closed, or malformed body — normal while
      // connecting; the next poll retries.
      return null;
    }
  }

  Future<bool> _delete(String path) async {
    if (_disposed) return false;
    try {
      final response = await _http
          .deleteUrl(_uri(path))
          .then((r) => r.close())
          .timeout(requestTimeout);
      await response.drain<void>().timeout(requestTimeout);
      return response.statusCode >= 200 && response.statusCode < 300;
    } on Object {
      return false;
    }
  }

  void dispose() {
    _disposed = true;
    _client?.close(force: true);
    _client = null;
  }
}
