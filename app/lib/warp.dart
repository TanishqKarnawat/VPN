/// Cloudflare WARP account registration — the wgcf flow (project
/// github.com/ViRb3/wgcf), which is the same public API shape Hiddify uses
/// for its built-in Warp. Pure Dart; runs on every platform.
///
/// Response shape may drift upstream; parsing is defensive and every field
/// has a documented fallback. When offline, users can paste wgcf-generated
/// credentials into the manual warp form instead (store.importWarpJson).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'models.dart';

class WarpAccount {
  const WarpAccount({this.id, this.token, required this.config, this.license});

  /// Device id (for updates / deletion).
  final String? id;

  /// Bearer token used for the license PUT.
  final String? token;
  final WarpConfig config;

  /// Warp+ license bound to this account, if any.
  final String? license;

  Map<String, dynamic> toJson() => {
        'id': id,
        'token': token,
        'config': config.toJson(),
        'license': license,
      };

  factory WarpAccount.fromJson(Map<String, dynamic> json) => WarpAccount(
        id: json['id'] as String?,
        token: json['token'] as String?,
        config: WarpConfig.fromJson(
          (json['config'] as Map?)?.cast<String, dynamic>() ?? const {},
        ),
        license: json['license'] as String?,
      );
}

class WarpApiException implements Exception {
  WarpApiException(this.message);
  final String message;
  @override
  String toString() => 'WarpApiException: $message';
}

/// Registers a fresh WARP account and optionally binds a Warp+ license.
/// [baseUrl] is injectable so tests can point at a canned server.
Future<WarpAccount> registerWarpAccount({
  String? license,
  Duration timeout = const Duration(seconds: 20),
  String baseUrl = 'https://api.cloudflareclient.com',
}) async {
  final client = HttpClient();
  try {
    client.connectionTimeout = timeout;
    final body = jsonEncode({
      'fcm_token': '',
      'install_id': '',
      'tos': DateTime.now().toUtc().toIso8601String(),
      'model': 'Strata',
      'serial_number': _randomSerial(),
      'locale': 'en_US',
      'warp_enabled': true,
    });
    final request = await client
        .postUrl(Uri.parse('$baseUrl/v0a2158/reg'))
        .timeout(timeout);
    request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    request.headers.set(HttpHeaders.userAgentHeader, 'okhttp/3.12.1');
    // Version string follows the wgcf client convention (a<api>/<build>).
    request.headers.set('CF-Client-Version', 'a8.19/2215.2209171153.1');
    request.add(utf8.encode(body));
    final response = await request.close().timeout(timeout);
    final text = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw WarpApiException('register: HTTP ${response.statusCode}');
    }
    var account = parseWarpRegistration(text);
    if (license != null && license.trim().isNotEmpty) {
      account = await _bindLicense(
        client,
        account,
        license.trim(),
        timeout,
        baseUrl,
      );
    }
    return account;
  } on WarpApiException {
    rethrow;
  } catch (e) {
    throw WarpApiException('network: $e');
  } finally {
    client.close(force: true);
  }
}

Future<WarpAccount> _bindLicense(
  HttpClient client,
  WarpAccount account,
  String license,
  Duration timeout,
  String baseUrl,
) async {
  final id = account.id;
  final token = account.token;
  if (id == null || token == null) {
    throw WarpApiException(
      'license update: missing id/token from registration',
    );
  }
  final request = await client
      .putUrl(Uri.parse('$baseUrl/v0a2158/reg/$id'))
      .timeout(timeout);
  request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
  request.headers.set(HttpHeaders.userAgentHeader, 'okhttp/3.12.1');
  request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
  request.add(
    utf8.encode(
      jsonEncode({
        'fcm_token': '',
        'install_id': '',
        'tos': DateTime.now().toUtc().toIso8601String(),
        'model': 'Strata',
        'serial_number': _randomSerial(),
        'locale': 'en_US',
        'warp_enabled': true,
        'license': license,
      }),
    ),
  );
  final response = await request.close().timeout(timeout);
  final text = await response.transform(utf8.decoder).join().timeout(timeout);
  if (response.statusCode != 200) {
    throw WarpApiException('license update: HTTP ${response.statusCode}');
  }
  final updated = parseWarpRegistration(text);
  return WarpAccount(
    id: account.id,
    token: account.token,
    config: updated.config,
    license: license,
  );
}

/// Parses the registration/update response. Fields mirror the wgcf client;
/// anything missing falls back to documented defaults rather than throwing.
WarpAccount parseWarpRegistration(String body) {
  final dynamic root;
  try {
    root = jsonDecode(body);
  } on FormatException {
    throw WarpApiException('registration response is not JSON');
  }
  if (root is! Map) {
    throw WarpApiException('registration response is not an object');
  }
  final config = root['config'];
  if (config is! Map) {
    throw WarpApiException('response missing warp config block');
  }
  final interface = (config['interface'] as Map?)?.cast<String, dynamic>();
  final addresses = (interface?['addresses'] as Map?)?.cast<String, dynamic>();
  final privateKey = interface?['private_key']?.toString();
  if (privateKey == null || privateKey.isEmpty) {
    throw WarpApiException('warp response missing private_key');
  }
  final peers = (config['peers'] as List?) ?? const [];
  final peerPublicKey = peers.isEmpty
      ? WarpConfig.defaultPeerPublicKey
      : ((peers.first as Map)['public_key']?.toString() ??
          WarpConfig.defaultPeerPublicKey);
  // client_id is base64 of the 3 reserved bytes.
  final reserved = <int>[0, 0, 0];
  final clientId = config['client_id']?.toString();
  if (clientId != null && clientId.isNotEmpty) {
    try {
      final bytes = base64.decode(base64.normalize(clientId));
      if (bytes.isNotEmpty) {
        reserved
          ..clear()
          ..addAll(bytes.take(3));
      }
    } on FormatException {
      // keep [0,0,0]
    }
  }
  return WarpAccount(
    id: root['id']?.toString(),
    token: root['token']?.toString(),
    license: root['account'] is Map
        ? ((root['account'] as Map)['license']?.toString())
        : null,
    config: WarpConfig(
      privateKey: privateKey,
      peerPublicKey: peerPublicKey,
      addressV4: addresses?['v4']?.toString() ?? '172.16.0.2/32',
      addressV6: addresses?['v6']?.toString() ?? '2606:4700:110::/128',
      reserved: reserved,
    ),
  );
}

String _randomSerial() {
  final rnd = Random.secure();
  final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int b) => b.toRadixString(16).padLeft(2, '0');
  final h = bytes.map(hex).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
