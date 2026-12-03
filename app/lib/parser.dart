/// Subscription fetching, share-link parsing and panel header metadata.
///
/// Pure Dart (dart:io + dart:convert only) so it runs under a plain `dart`
/// VM without any Flutter binding. Everything here is defensive by design:
/// subscription bodies in the wild contain odd encodings, raw unicode hosts,
/// spaces inside ALPN values and empty fingerprint params.
library;

import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import 'models.dart';

/// Result of fetching a remote subscription.
class FetchResult {
  const FetchResult({this.body, required this.statusCode, this.error});

  final String? body;
  final int statusCode;
  final String? error;

  bool get ok => body != null && statusCode >= 200 && statusCode < 300;
}

/// Fetches a subscription over HTTP(S) with dart:io (no extra dependency).
/// [userAgent] overrides the fetch UA — some panels block default client
/// UAs (the singcast trick).
Future<FetchResult> fetchSubscription(
  Uri url, {
  Duration timeout = const Duration(seconds: 20),
  String userAgent = 'Strata/0.1',
}) async {
  final client = HttpClient();
  try {
    client.connectionTimeout = timeout;
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.userAgentHeader, userAgent);
    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    return FetchResult(body: body, statusCode: response.statusCode);
  } catch (e) {
    return const FetchResult(body: null, statusCode: 0, error: 'fetch failed');
  } finally {
    client.close(force: true);
  }
}

/// Metadata panels put in comment headers of the subscription body.
class SubscriptionMeta {
  const SubscriptionMeta({this.title, this.updateIntervalHours});

  final String? title;
  final int? updateIntervalHours;
}

/// Parses `#profile-title: ...` / `#profile-update-interval: N` headers
/// (plain or `base64:` prefixed values).
SubscriptionMeta parseSubscriptionMeta(String body) {
  String? title;
  int? interval;
  for (final raw in LineSplitter.split(body)) {
    final line = raw.trim();
    if (!line.startsWith('#')) continue;
    final idx = line.indexOf(':');
    if (idx <= 0) continue;
    final key = line.substring(1, idx).trim().toLowerCase();
    final value = line.substring(idx + 1).trim();
    if (key == 'profile-title') {
      if (value.toLowerCase().startsWith('base64:')) {
        final encoded = value.substring(7).trim();
        title = _maybeBase64(encoded) ?? encoded;
      } else {
        title = value;
      }
    } else if (key == 'profile-update-interval') {
      final hours = int.tryParse(value.split(RegExp(r'\s')).first);
      if (hours != null && hours > 0) interval = hours;
    }
  }
  return SubscriptionMeta(title: title, updateIntervalHours: interval);
}

/// Splits a subscription body into share-link lines. Handles both plain
/// lists and base64-encoded bodies (the two formats every panel ships).
List<String> subscriptionLines(String body) {
  final text = body.trim();
  if (text.isEmpty) return const [];
  if (text.contains('://')) return _linkLines(text);
  final compact = text.replaceAll(RegExp(r'\s+'), '');
  if (RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(compact)) {
    final decoded = _maybeBase64(compact);
    if (decoded != null && decoded.contains('://')) return _linkLines(decoded);
  }
  return _linkLines(text);
}

List<String> _linkLines(String text) {
  const schemes = [
    'vless://',
    'vmess://',
    'trojan://',
    'ss://',
    'tuic://',
    'hysteria2://',
    'hy2://',
    'anytls://',
    'wireguard://',
    'wg://',
    'ssh://',
    'socks5h://',
    'socks5://',
    'socks://',
  ];
  final links = <String>[];
  for (final raw in LineSplitter.split(text)) {
    final line = raw.trim();
    for (final s in schemes) {
      if (line.toLowerCase().startsWith(s)) {
        links.add(line);
        break;
      }
    }
  }
  return links;
}

/// Parses every supported link in a subscription body. Bad lines are
/// skipped, duplicates (same protocol+server+port+credential) are collapsed.
/// Also accepts Clash YAML profiles and sing-box config JSON — whichever
/// shape the body actually is.
List<ProxyNode> parseSubscription(String body) {
  final links = subscriptionLines(body);
  if (links.isNotEmpty) {
    final nodes = _parseLinks(links);
    if (nodes.isNotEmpty) return nodes;
  }
  // Not a share-link list (or none of the links parsed): try panel formats.
  final clash = parseClashProxies(body);
  if (clash.isNotEmpty) return clash;
  return parseSingboxOutbounds(body);
}

List<ProxyNode> _parseLinks(List<String> links) {
  final nodes = <ProxyNode>[];
  final seen = <String>{};
  for (final link in links) {
    final node = parseShareLink(link);
    if (node == null) continue;
    if (!seen.add(node.id)) continue;
    nodes.add(node);
  }
  return nodes;
}

/// Parses one share link; returns null for schemes we do not support yet.
ProxyNode? parseShareLink(String link) {
  final trimmed = link.trim();
  final lower = trimmed.toLowerCase();
  try {
    if (lower.startsWith('vless://')) return _parseVless(Uri.parse(trimmed));
    if (lower.startsWith('trojan://')) return _parseTrojan(Uri.parse(trimmed));
    if (lower.startsWith('ss://')) return _parseShadowsocks(trimmed);
    if (lower.startsWith('vmess://')) return _parseVmess(trimmed);
    if (lower.startsWith('tuic://')) return _parseTuic(Uri.parse(trimmed));
    if (lower.startsWith('hysteria2://') || lower.startsWith('hy2://')) {
      return _parseHysteria2(Uri.parse(trimmed));
    }
    if (lower.startsWith('anytls://')) return _parseAnytls(Uri.parse(trimmed));
    if (lower.startsWith('wireguard://') || lower.startsWith('wg://')) {
      return _parseWireguard(trimmed);
    }
    if (lower.startsWith('ssh://')) return _parseSsh(Uri.parse(trimmed));
    if (lower.startsWith('socks://') ||
        lower.startsWith('socks5://') ||
        lower.startsWith('socks5h://')) {
      return _parseSocks(Uri.parse(trimmed));
    }
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  return null;
}

// ---------------------------------------------------------------------------
// vless / trojan (URI shaped)
// ---------------------------------------------------------------------------

ProxyNode _parseVless(Uri uri) {
  final q = _lowerKeys(uri);
  final uuid = uri.userInfo;
  if (uuid.isEmpty || uri.host.isEmpty) {
    throw const FormatException('vless: missing uuid or host');
  }
  return ProxyNode(
    id: _identity('vless', uri),
    name: _name(uri),
    protocol: ProxyProtocol.vless,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 443,
    secret: uuid,
    flow: _blank(q['flow']),
    security: _security(q['security']),
    sni: _blank(q['sni'] ?? q['peer']),
    fingerprint: _blank(q['fp']),
    realityPublicKey: _blank(q['pbk']),
    realityShortId: _blank(q['sid']),
    realitySpiderX: _blank(q['spx']),
    allowInsecure: _truthy(q['allowinsecure']) || _truthy(q['insecure']),
    transport: _transport(q['type']),
    wsPath: _blank(q['path']),
    wsHostHeader: _blank(q['host']),
    serviceName: _blank(q['servicename']),
    alpn: _alpn(q['alpn']),
  );
}

ProxyNode _parseTrojan(Uri uri) {
  final q = _lowerKeys(uri);
  if (uri.userInfo.isEmpty || uri.host.isEmpty) {
    throw const FormatException('trojan: missing password or host');
  }
  return ProxyNode(
    id: _identity('trojan', uri),
    name: _name(uri),
    protocol: ProxyProtocol.trojan,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 443,
    secret: Uri.decodeComponent(uri.userInfo),
    security: SecurityType.tls, // trojan is always TLS
    sni: _blank(q['sni'] ?? q['peer']),
    fingerprint: _blank(q['fp']),
    allowInsecure: _truthy(q['allowinsecure']) || _truthy(q['insecure']),
    transport: _transport(q['type']),
    wsPath: _blank(q['path']),
    wsHostHeader: _blank(q['host']),
    serviceName: _blank(q['servicename']),
    alpn: _alpn(q['alpn']),
  );
}

// ---------------------------------------------------------------------------
// vmess (base64 JSON legacy + URI form)
// ---------------------------------------------------------------------------

ProxyNode _parseVmess(String link) {
  final payload = link.substring('vmess://'.length).trim();
  // New-style URI form used by some panels: vmess://uuid@host:port?...#name
  if (payload.contains('@')) {
    final uri = Uri.parse(link);
    final q = _lowerKeys(uri);
    if (uri.host.isEmpty) throw const FormatException('vmess: missing host');
    return ProxyNode(
      id: _identity('vmess', uri),
      name: _name(uri),
      protocol: ProxyProtocol.vmess,
      server: uri.host,
      port: uri.port > 0 ? uri.port : 443,
      secret: uri.userInfo,
      alterId: int.tryParse(q['aid'] ?? q['alterid'] ?? '0') ?? 0,
      vmessSecurity: _blank(q['encryption']) ?? 'auto',
      security: _security(q['security']),
      sni: _blank(q['sni']),
      fingerprint: _blank(q['fp']),
      allowInsecure: _truthy(q['allowinsecure']) || _truthy(q['insecure']),
      transport: _transport(q['type']),
      wsPath: _blank(q['path']),
      wsHostHeader: _blank(q['host']),
      serviceName: _blank(q['servicename']),
      alpn: _alpn(q['alpn']),
    );
  }
  // Legacy form: base64-encoded JSON (v2rayN style).
  final decoded = _maybeBase64(payload);
  if (decoded == null) {
    throw const FormatException('vmess: undecodable payload');
  }
  final json = jsonDecode(decoded);
  if (json is! Map) {
    throw const FormatException('vmess: payload is not an object');
  }
  String s(String key) => json[key]?.toString() ?? '';
  final tls = s('tls').toLowerCase();
  return ProxyNode(
    id: 'vmess|${s('add')}|${s('port')}|${s('id')}',
    name: s('ps').trim().isEmpty ? s('add') : s('ps').trim(),
    protocol: ProxyProtocol.vmess,
    server: s('add'),
    port: int.tryParse(s('port')) ?? 0,
    secret: s('id'),
    alterId: int.tryParse(s('aid')) ?? 0,
    vmessSecurity: s('scy').isEmpty
        ? (s('security').isEmpty ? 'auto' : s('security'))
        : s('scy'),
    security: _security(tls),
    sni: _blank(s('sni')),
    fingerprint: _blank(s('fp')),
    transport: _transport(s('net')),
    wsPath: _blank(s('path')),
    wsHostHeader: _blank(s('host')),
    alpn: _alpn(s('alpn')),
  );
}

// ---------------------------------------------------------------------------
// shadowsocks (SIP002 + legacy base64)
// ---------------------------------------------------------------------------

ProxyNode _parseShadowsocks(String link) {
  final payload = link.substring('ss://'.length);
  final hashAt = payload.indexOf('#');
  final main = hashAt >= 0 ? payload.substring(0, hashAt) : payload;
  final rawName = hashAt >= 0 ? payload.substring(hashAt + 1) : '';
  final name =
      rawName.trim().isEmpty ? null : Uri.decodeComponent(rawName.trim());

  // Drop plugin-style query (unsupported for now): ss://cred@host?plugin=...#n
  final qAt = main.indexOf('?');
  final target = qAt >= 0 ? main.substring(0, qAt) : main;

  String method;
  String password;
  String host;
  int port;

  final at = target.lastIndexOf('@');
  if (at > 0) {
    // SIP002: base64(method:password)@host:port — credential may also be plain.
    final cred = _maybeBase64(target.substring(0, at)) ??
        Uri.decodeComponent(target.substring(0, at));
    final colon = cred.indexOf(':');
    if (colon <= 0) throw const FormatException('ss: expected method:password');
    method = cred.substring(0, colon);
    password = cred.substring(colon + 1);
    final hp = target.lastIndexOf(':');
    if (hp <= at) throw const FormatException('ss: missing port');
    host = _stripBrackets(target.substring(at + 1, hp));
    port = int.tryParse(target.substring(hp + 1)) ?? 0;
  } else {
    // Legacy: base64(method:password@host:port)
    final decoded = _maybeBase64(target);
    if (decoded == null) throw const FormatException('ss: undecodable payload');
    final at2 = decoded.lastIndexOf('@');
    if (at2 <= 0) throw const FormatException('ss: legacy decode failed');
    final colon = decoded.indexOf(':');
    if (colon <= 0 || colon >= at2) {
      throw const FormatException('ss: expected method:password');
    }
    method = decoded.substring(0, colon);
    password = decoded.substring(colon + 1, at2);
    final hp = decoded.lastIndexOf(':');
    if (hp <= at2) throw const FormatException('ss: missing port');
    host = _stripBrackets(decoded.substring(at2 + 1, hp));
    port = int.tryParse(decoded.substring(hp + 1)) ?? 0;
  }

  if (host.isEmpty || port <= 0) {
    throw const FormatException('ss: bad host/port');
  }
  return ProxyNode(
    id: 'ss|$host|$port|$method|$password',
    name: (name == null || name.isEmpty) ? host : name,
    protocol: ProxyProtocol.shadowsocks,
    server: host,
    port: port,
    secret: password,
    ssMethod: method,
  );
}

// ---------------------------------------------------------------------------
// tuic / hysteria2 / anytls / wireguard / ssh / socks (URI shaped)
// ---------------------------------------------------------------------------

ProxyNode _parseTuic(Uri uri) {
  final q = _lowerKeys(uri);
  if (uri.host.isEmpty || uri.userInfo.isEmpty) {
    throw const FormatException('tuic: missing uuid or host');
  }
  // tuic://uuid:password@host:port — password may be absent.
  final sep = uri.userInfo.indexOf(':');
  final uuid = sep > 0 ? uri.userInfo.substring(0, sep) : uri.userInfo;
  final pass =
      sep > 0 ? Uri.decodeComponent(uri.userInfo.substring(sep + 1)) : null;
  return ProxyNode(
    id: _identity('tuic', uri),
    name: _name(uri),
    protocol: ProxyProtocol.tuic,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 443,
    secret: uuid,
    password: _blank(pass),
    security: SecurityType.tls, // TUIC v5 is always TLS.
    sni: _blank(q['sni']),
    allowInsecure: _truthy(q['allow_insecure']) || _truthy(q['insecure']),
    alpn: _alpn(q['alpn']),
    congestionControl: _blank(
      q['congestion_control'] ?? q['congestioncontroller'],
    ),
    udpRelayMode: _blank(q['udp_relay_mode']),
  );
}

ProxyNode _parseHysteria2(Uri uri) {
  final q = _lowerKeys(uri);
  if (uri.host.isEmpty) throw const FormatException('hysteria2: missing host');
  return ProxyNode(
    id: _identity('hysteria2', uri),
    name: _name(uri),
    protocol: ProxyProtocol.hysteria2,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 443,
    secret: Uri.decodeComponent(uri.userInfo), // auth password (may be empty)
    security: SecurityType.tls, // hysteria2 is always TLS.
    sni: _blank(q['sni']),
    allowInsecure: _truthy(q['insecure']) || _truthy(q['allow_insecure']),
    alpn: _alpn(q['alpn']),
    obfsPassword: q['obfs'] != null && q['obfs'] != ''
        ? _blank(q['obfs-password'])
        : null,
  );
}

ProxyNode _parseAnytls(Uri uri) {
  final q = _lowerKeys(uri);
  if (uri.userInfo.isEmpty || uri.host.isEmpty) {
    throw const FormatException('anytls: missing password or host');
  }
  return ProxyNode(
    id: _identity('anytls', uri),
    name: _name(uri),
    protocol: ProxyProtocol.anytls,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 443,
    secret: Uri.decodeComponent(uri.userInfo),
    security: SecurityType.tls,
    sni: _blank(q['sni']),
    allowInsecure: _truthy(q['insecure']) || _truthy(q['allow_insecure']),
    alpn: _alpn(q['alpn']),
    fingerprint: _blank(q['fp']),
  );
}

ProxyNode _parseWireguard(String link) {
  // wireguard://<base64 private key>@host:port/?publickey=...&address=...
  // (v2rayN / Hiddify style). Addresses may repeat or arrive comma separated.
  final uri = Uri.parse(link);
  final q = _lowerKeys(uri);
  if (uri.userInfo.isEmpty || uri.host.isEmpty) {
    throw const FormatException('wireguard: missing key or endpoint');
  }
  final addresses = <String>[
    ...?q['address']
        ?.split(',')
        .map(_wireguardAddress)
        .where((a) => a.isNotEmpty),
  ];
  final mtu = int.tryParse(q['mtu'] ?? '');
  return ProxyNode(
    id: 'wg|${uri.host}|${uri.port}|${uri.userInfo}',
    name: _name(uri),
    protocol: ProxyProtocol.wireguard,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 51820,
    secret: Uri.decodeComponent(uri.userInfo).trim(),
    peerPublicKey: _blank(q['publickey'] ?? q['peer']),
    presharedKey: _blank(q['presharedkey']),
    localAddresses: addresses,
    reserved: _reserved(q['reserved']),
    mtu: (mtu != null && mtu > 0) ? mtu : null,
  );
}

/// "172.16.0.2/32" as-is; bare IP gets a /32 (v4) or /128 (v6) prefix.
String _wireguardAddress(String raw) {
  final a = raw.trim();
  if (a.isEmpty) return a;
  if (a.contains('/')) return a;
  return a.contains(':') ? '$a/128' : '$a/32';
}

/// WARP-style reserved: "0,1,2" or base64 of 3 bytes ("AAEDE").
List<int> _reserved(String? v) {
  final t = v?.trim();
  if (t == null || t.isEmpty) return const [];
  if (t.contains(',')) {
    return t
        .split(',')
        .map((e) => int.tryParse(e.trim()) ?? 0)
        .where((e) => e >= 0 && e <= 255)
        .toList();
  }
  try {
    final bytes = base64.decode(base64.normalize(t));
    if (bytes.length <= 3) return bytes;
  } on FormatException {
    // fall through
  }
  return const [];
}

ProxyNode _parseSsh(Uri uri) {
  final q = _lowerKeys(uri);
  if (uri.host.isEmpty || uri.userInfo.isEmpty) {
    throw const FormatException('ssh: missing user or host');
  }
  final sep = uri.userInfo.indexOf(':');
  final user = sep > 0 ? uri.userInfo.substring(0, sep) : uri.userInfo;
  final pass =
      sep > 0 ? Uri.decodeComponent(uri.userInfo.substring(sep + 1)) : null;
  return ProxyNode(
    id: _identity('ssh', uri),
    name: _name(uri),
    protocol: ProxyProtocol.ssh,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 22,
    secret: Uri.decodeComponent(user),
    password: _blank(pass),
    privateKey: _blank(q['private_key'] ?? q['privatekey']),
  );
}

ProxyNode _parseSocks(Uri uri) {
  if (uri.host.isEmpty) throw const FormatException('socks: missing host');
  // socks://user:pass@host — a lone segment is the username, not a password.
  final sep = uri.userInfo.indexOf(':');
  final user = (sep > 0 ? uri.userInfo.substring(0, sep) : uri.userInfo).trim();
  final pass =
      sep > 0 ? Uri.decodeComponent(uri.userInfo.substring(sep + 1)) : null;
  return ProxyNode(
    id: _identity('socks', uri),
    name: _name(uri),
    protocol: ProxyProtocol.socks,
    server: uri.host,
    port: uri.port > 0 ? uri.port : 1080,
    secret: pass == null || pass.isEmpty ? '' : Uri.decodeComponent(pass),
    username: user.isEmpty ? null : Uri.decodeComponent(user),
  );
}

// ---------------------------------------------------------------------------
// share-link export (the reverse of parsing)
// ---------------------------------------------------------------------------

/// Renders a node back into a standard share link, so any node can be
/// copied or re-imported elsewhere (v2rayN / Hiddify / Singcast compatible).
/// Returns null for nodes that cannot round-trip.
String? exportShareLink(ProxyNode node) {
  if (node.server.isEmpty || node.port <= 0) return null;
  final name = Uri.encodeComponent(node.name);
  final params = <String>[];
  void add(String k, String? v) {
    if (v != null && v.isNotEmpty) {
      params.add('$k=${Uri.encodeQueryComponent(v)}');
    }
  }

  switch (node.protocol) {
    case ProxyProtocol.vless:
      add('encryption', 'none');
      add('flow', node.flow);
      add(
          'security',
          switch (node.security) {
            SecurityType.reality => 'reality',
            SecurityType.tls => 'tls',
            _ => 'none',
          });
      add('sni', node.sni);
      add('fp', node.fingerprint);
      if (node.security == SecurityType.reality) {
        add('pbk', node.realityPublicKey);
        add('sid', node.realityShortId);
        add('spx', node.realitySpiderX);
      }
      add('type', node.transport.name);
      add('path', node.wsPath);
      add('host', node.wsHostHeader);
      add('servicename', node.serviceName);
      add('alpn', node.alpn);
      if (node.allowInsecure) add('allowInsecure', '1');
      return 'vless://${node.secret}@${_hostForLink(node.server)}:${node.port}'
          '?${params.join('&')}#$name';

    case ProxyProtocol.trojan:
      add('security', 'tls');
      add('sni', node.sni);
      add('fp', node.fingerprint);
      add('type', node.transport.name);
      add('path', node.wsPath);
      add('host', node.wsHostHeader);
      add('alpn', node.alpn);
      if (node.allowInsecure) add('allowInsecure', '1');
      return 'trojan://${Uri.encodeComponent(node.secret)}@${_hostForLink(node.server)}:${node.port}'
          '?${params.join('&')}#$name';

    case ProxyProtocol.shadowsocks:
      if (node.ssMethod == null) return null;
      final cred = base64.encode(
        utf8.encode('${node.ssMethod}:${node.secret}'),
      );
      return 'ss://$cred@${_hostForLink(node.server)}:${node.port}#$name';

    case ProxyProtocol.vmess:
      // Legacy v2rayN-style base64 JSON — the most widely accepted form.
      final vm = jsonEncode({
        'v': '2',
        'ps': node.name,
        'add': node.server,
        'port': '${node.port}',
        'id': node.secret,
        'aid': '${node.alterId}',
        'scy': node.vmessSecurity ?? 'auto',
        'net': node.transport.name,
        'type': 'none',
        'host': node.wsHostHeader ?? '',
        'path': node.wsPath ?? '',
        'tls': node.security == SecurityType.none ? '' : 'tls',
        'sni': node.sni ?? '',
        'alpn': node.alpn ?? '',
      });
      return 'vmess://${base64.encode(utf8.encode(vm))}';

    case ProxyProtocol.tuic:
      if (node.secret.isEmpty) return null;
      final cred = node.password == null || node.password!.isEmpty
          ? node.secret
          : '${node.secret}:${node.password}';
      add('congestion_control', node.congestionControl);
      add('udp_relay_mode', node.udpRelayMode);
      add('sni', node.sni);
      add('alpn', node.alpn);
      if (node.allowInsecure) add('allow_insecure', '1');
      return 'tuic://$cred@${_hostForLink(node.server)}:${node.port}'
          '?${params.join('&')}#$name';

    case ProxyProtocol.hysteria2:
      final auth =
          node.secret.isEmpty ? '' : '${Uri.encodeComponent(node.secret)}@';
      if (node.obfsPassword != null) {
        add('obfs', 'salamander');
        add('obfs-password', node.obfsPassword);
      }
      add('sni', node.sni);
      add('alpn', node.alpn);
      if (node.allowInsecure) add('insecure', '1');
      return 'hysteria2://$auth${_hostForLink(node.server)}:${node.port}'
          '?${params.join('&')}#$name';

    case ProxyProtocol.anytls:
      if (node.secret.isEmpty) return null;
      add('sni', node.sni);
      add('fp', node.fingerprint);
      add('alpn', node.alpn);
      if (node.allowInsecure) add('insecure', '1');
      return 'anytls://${Uri.encodeComponent(node.secret)}@'
          '${_hostForLink(node.server)}:${node.port}?${params.join('&')}#$name';

    case ProxyProtocol.wireguard:
      if (node.secret.isEmpty || node.peerPublicKey == null) return null;
      add('publickey', node.peerPublicKey);
      add('presharedkey', node.presharedKey);
      if (node.localAddresses.isNotEmpty) {
        add('address', node.localAddresses.join(','));
      }
      if (node.reserved.isNotEmpty) add('reserved', node.reserved.join(','));
      add('mtu', node.mtu?.toString());
      return 'wireguard://${Uri.encodeComponent(node.secret)}@'
          '${_hostForLink(node.server)}:${node.port}?${params.join('&')}#$name';

    case ProxyProtocol.ssh:
      if (node.secret.isEmpty) return null;
      final pass = node.password == null || node.password!.isEmpty
          ? ''
          : ':${Uri.encodeComponent(node.password!)}';
      add('private_key', node.privateKey);
      return 'ssh://${Uri.encodeComponent(node.secret)}$pass@'
          '${_hostForLink(node.server)}:${node.port}#$name';

    case ProxyProtocol.socks:
      final user = node.username ?? '';
      final pass =
          node.secret.isEmpty ? '' : ':${Uri.encodeComponent(node.secret)}';
      if (user.isEmpty && pass.isEmpty) return null;
      return 'socks5://$user$pass@${_hostForLink(node.server)}:${node.port}#$name';
  }
}

/// IPv6 hosts must be bracketed inside a URI authority.
String _hostForLink(String host) => host.contains(':') ? '[$host]' : host;

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

/// Lower-cased view of the query so `security` / `Security` both work.
Map<String, String> _lowerKeys(Uri uri) {
  final out = <String, String>{};
  uri.queryParameters.forEach((k, v) => out[k.toLowerCase()] = v);
  return out;
}

/// Fragment name. Uri.fragment keeps the percent-encoding, so decode here.
String _name(Uri uri) {
  final f = Uri.decodeComponent(uri.fragment).trim();
  return f.isEmpty ? uri.host : f;
}

String _identity(String scheme, Uri uri) =>
    '$scheme|${uri.host}|${uri.port > 0 ? uri.port : 443}|${uri.userInfo}';

String? _blank(String? v) {
  final t = v?.trim();
  return (t == null || t.isEmpty) ? null : t;
}

bool _truthy(String? v) {
  final t = v?.toLowerCase().trim();
  return t == '1' || t == 'true' || t == 'yes';
}

/// Normalises ALPN values that arrive with stray spaces: "h2, http/1.1".
String? _alpn(String? v) {
  final t = v?.trim();
  if (t == null || t.isEmpty) return null;
  return t.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).join(',');
}

SecurityType _security(String? v) {
  switch ((v ?? '').toLowerCase().trim()) {
    case 'tls':
      return SecurityType.tls;
    case 'reality':
      return SecurityType.reality;
    default:
      return SecurityType.none;
  }
}

TransportType _transport(String? v) {
  switch ((v ?? 'tcp').toLowerCase().trim()) {
    case 'ws':
      return TransportType.ws;
    case 'grpc':
      return TransportType.grpc;
    case 'httpupgrade':
      return TransportType.httpupgrade;
    case 'h2':
    case 'http':
      return TransportType.h2;
    default:
      return TransportType.tcp;
  }
}

String _stripBrackets(String h) =>
    h.startsWith('[') && h.endsWith(']') ? h.substring(1, h.length - 1) : h;

/// Decodes base64 (adding missing padding); null when the input is not
/// plausibly base64 or does not decode to UTF-8 text.
String? _maybeBase64(String v) {
  final compact = v.replaceAll(RegExp(r'\s+'), '');
  if (compact.length < 8) return null;
  if (!RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(compact)) return null;
  try {
    return utf8.decode(base64.decode(base64.normalize(compact)));
  } on FormatException {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Clash YAML profiles
// ---------------------------------------------------------------------------

/// Parses the `proxies:` section of a Clash / Clash Meta profile into nodes.
/// Covers the proxy types Hiddify / Kumo / singcast accept: ss, vmess, vless,
/// trojan, hysteria2, tuic, anytls, wireguard, ssh, socks5. Unknown types and
/// malformed entries are skipped. Returns [] when the body is not Clash YAML.
List<ProxyNode> parseClashProxies(String body) {
  final text = body.trim();
  if (!RegExp(
    r'^\s*(proxies:|port:|mixed-port:|proxy-groups:)',
    multiLine: true,
  ).hasMatch(text)) {
    return const [];
  }
  dynamic doc;
  try {
    doc = loadYaml(text);
  } on YamlException {
    return const [];
  }
  if (doc is! Map) return const [];
  final proxies = doc['proxies'];
  if (proxies is! List) return const [];
  final nodes = <ProxyNode>[];
  final seen = <String>{};
  for (final raw in proxies) {
    if (raw is! Map) continue;
    final node = _clashToNode(
      Map<String, dynamic>.from(raw.map((k, v) => MapEntry(k.toString(), v))),
    );
    if (node == null || !seen.add(node.id)) continue;
    nodes.add(node);
  }
  return nodes;
}

ProxyNode? _clashToNode(Map<String, dynamic> m) {
  final type = (m['type']?.toString() ?? '').toLowerCase();
  final server = m['server']?.toString() ?? '';
  final port = m['port'] is int
      ? m['port'] as int
      : int.tryParse(m['port']?.toString() ?? '') ?? 0;
  final name = m['name']?.toString() ?? server;
  if (server.isEmpty || port <= 0) return null;
  String s(String k) => m[k]?.toString() ?? '';
  final insecure =
      m['skip-cert-verify'] == true || s('skip-cert-verify') == 'true';
  final transport = switch (s('network')) {
    'ws' => TransportType.ws,
    'grpc' => TransportType.grpc,
    'http' => TransportType.h2,
    'httpupgrade' => TransportType.httpupgrade,
    _ => TransportType.tcp,
  };
  String? wsPath;
  String? wsHost;
  String? serviceName;
  if (m['ws-opts'] is Map) {
    final ws = Map<String, dynamic>.from(
      (m['ws-opts'] as Map).map((k, v) => MapEntry(k.toString(), v)),
    );
    wsPath = ws['path']?.toString();
    if (ws['headers'] is Map) {
      wsHost = (ws['headers'] as Map)['Host']?.toString();
    }
  }
  if (m['grpc-opts'] is Map) {
    final g = Map<String, dynamic>.from(
      (m['grpc-opts'] as Map).map((k, v) => MapEntry(k.toString(), v)),
    );
    serviceName = g['grpc-service-name']?.toString();
  }
  List<String> alpnList() =>
      (m['alpn'] as List?)?.map((e) => e.toString()).toList() ?? const [];
  final reality = m['reality-opts'] is Map
      ? Map<String, dynamic>.from(
          (m['reality-opts'] as Map).map((k, v) => MapEntry(k.toString(), v)),
        )
      : null;

  switch (type) {
    case 'ss':
      final cipher = s('cipher');
      final password = s('password');
      if (cipher.isEmpty || password.isEmpty) return null;
      return ProxyNode(
        id: 'ss|$server|$port|$cipher|$password',
        name: name,
        protocol: ProxyProtocol.shadowsocks,
        server: server,
        port: port,
        secret: password,
        ssMethod: cipher,
      );
    case 'vmess':
      final uuid = s('uuid');
      if (uuid.isEmpty) return null;
      return ProxyNode(
        id: 'vmess|$server|$port|$uuid',
        name: name,
        protocol: ProxyProtocol.vmess,
        server: server,
        port: port,
        secret: uuid,
        alterId: m['alterId'] is int ? m['alterId'] as int : 0,
        vmessSecurity: s('cipher').isEmpty ? 'auto' : s('cipher'),
        security: m['tls'] == true ? SecurityType.tls : SecurityType.none,
        sni: _blank(s('servername')),
        fingerprint: _blank(s('client-fingerprint')),
        allowInsecure: insecure,
        transport: transport,
        wsPath: _blank(wsPath),
        wsHostHeader: _blank(wsHost),
        serviceName: _blank(serviceName),
        alpn: alpnList().isNotEmpty ? alpnList().join(',') : null,
      );
    case 'vless':
      final uuid = s('uuid');
      if (uuid.isEmpty) return null;
      final realityPk = reality?['public-key']?.toString();
      return ProxyNode(
        id: 'vless|$server|$port|$uuid',
        name: name,
        protocol: ProxyProtocol.vless,
        server: server,
        port: port,
        secret: uuid,
        flow: _blank(s('flow')),
        security: realityPk != null
            ? SecurityType.reality
            : m['tls'] == true
                ? SecurityType.tls
                : SecurityType.none,
        sni: _blank(s('servername')),
        fingerprint: _blank(s('client-fingerprint')),
        realityPublicKey: _blank(realityPk),
        realityShortId: _blank(reality?['short-id']?.toString()),
        allowInsecure: insecure,
        transport: transport,
        wsPath: _blank(wsPath),
        wsHostHeader: _blank(wsHost),
        serviceName: _blank(serviceName),
        alpn: alpnList().isNotEmpty ? alpnList().join(',') : null,
      );
    case 'trojan':
      final password = s('password');
      if (password.isEmpty) return null;
      return ProxyNode(
        id: 'trojan|$server|$port|$password',
        name: name,
        protocol: ProxyProtocol.trojan,
        server: server,
        port: port,
        secret: password,
        security: SecurityType.tls,
        sni: _blank(s('sni')),
        allowInsecure: insecure,
        transport: transport,
        wsPath: _blank(wsPath),
        wsHostHeader: _blank(wsHost),
        serviceName: _blank(serviceName),
        alpn: alpnList().isNotEmpty ? alpnList().join(',') : null,
      );
    case 'hysteria2':
      return ProxyNode(
        id: 'hysteria2|$server|$port|${s('password')}',
        name: name,
        protocol: ProxyProtocol.hysteria2,
        server: server,
        port: port,
        secret: s('password'),
        security: SecurityType.tls,
        sni: _blank(s('sni')),
        allowInsecure: insecure,
        alpn: alpnList().isNotEmpty ? alpnList().join(',') : null,
        obfsPassword: s('obfs-password').isEmpty ? null : s('obfs-password'),
      );
    case 'tuic':
      final uuid = s('uuid');
      if (uuid.isEmpty) return null;
      return ProxyNode(
        id: 'tuic|$server|$port|$uuid',
        name: name,
        protocol: ProxyProtocol.tuic,
        server: server,
        port: port,
        secret: uuid,
        password: s('password').isEmpty ? null : s('password'),
        security: SecurityType.tls,
        sni: _blank(s('sni')),
        allowInsecure: insecure,
        alpn: alpnList().isNotEmpty ? alpnList().join(',') : null,
        congestionControl: _blank(s('congestion-controller')),
        udpRelayMode: _blank(s('udp-relay-mode')),
      );
    case 'anytls':
      final password = s('password');
      if (password.isEmpty) return null;
      return ProxyNode(
        id: 'anytls|$server|$port|$password',
        name: name,
        protocol: ProxyProtocol.anytls,
        server: server,
        port: port,
        secret: password,
        security: SecurityType.tls,
        sni: _blank(s('sni')),
        allowInsecure: insecure,
        alpn: alpnList().isNotEmpty ? alpnList().join(',') : null,
      );
    case 'wireguard':
      final privateKey = s('private-key');
      final peerKey = s('public-key');
      if (privateKey.isEmpty || peerKey.isEmpty) return null;
      final reserved = (m['reserved'] as List?)
          ?.map((e) => e is int ? e : int.tryParse(e.toString()) ?? 0)
          .toList();
      final addresses = <String>[
        if (s('ip').isNotEmpty) _wireguardAddress(s('ip')),
        if (s('ipv6').isNotEmpty) _wireguardAddress(s('ipv6')),
      ];
      return ProxyNode(
        id: 'wg|$server|$port|$privateKey',
        name: name,
        protocol: ProxyProtocol.wireguard,
        server: server,
        port: port,
        secret: privateKey,
        peerPublicKey: peerKey,
        presharedKey: s('preshared-key').isEmpty ? null : s('preshared-key'),
        localAddresses: addresses,
        reserved: reserved ?? const [],
        mtu: m['mtu'] is int ? m['mtu'] as int : null,
      );
    case 'ssh':
      final user = s('username');
      if (user.isEmpty) return null;
      return ProxyNode(
        id: 'ssh|$server|$port|$user',
        name: name,
        protocol: ProxyProtocol.ssh,
        server: server,
        port: port,
        secret: user,
        password: s('password').isEmpty ? null : s('password'),
        privateKey: s('private-key').isEmpty ? null : s('private-key'),
      );
    case 'socks5':
      final user = s('username');
      final password = s('password');
      if (user.isEmpty && password.isEmpty) return null;
      return ProxyNode(
        id: 'socks|$server|$port|$user|$password',
        name: name,
        protocol: ProxyProtocol.socks,
        server: server,
        port: port,
        secret: password,
        username: user.isEmpty ? null : user,
      );
    default:
      return null;
  }
}

// ---------------------------------------------------------------------------
// sing-box config JSON import
// ---------------------------------------------------------------------------

/// Extracts proxy outbounds from a full sing-box config JSON (the format
/// every panel and client exports). Selector / urltest / direct / block /
/// dns outbounds are ignored. Returns [] when the body is not sing-box JSON.
List<ProxyNode> parseSingboxOutbounds(String body) {
  final text = body.trim();
  if (!text.startsWith('{')) return const [];
  dynamic doc;
  try {
    doc = jsonDecode(text);
  } on FormatException {
    return const [];
  }
  if (doc is! Map || doc['outbounds'] is! List) return const [];
  final nodes = <ProxyNode>[];
  final seen = <String>{};
  for (final raw in doc['outbounds'] as List) {
    if (raw is! Map) continue;
    final m = Map<String, dynamic>.from(
      raw.map((k, v) => MapEntry(k.toString(), v)),
    );
    final node = _singboxOutboundToNode(m);
    if (node == null || !seen.add(node.id)) continue;
    nodes.add(node);
  }
  return nodes;
}

ProxyNode? _singboxOutboundToNode(Map<String, dynamic> m) {
  final type = m['type']?.toString() ?? '';
  final server = m['server']?.toString() ?? '';
  final port = m['server_port'] is int
      ? m['server_port'] as int
      : int.tryParse(m['server_port']?.toString() ?? '') ?? 0;
  final tag = m['tag']?.toString() ?? server;
  if (server.isEmpty || port <= 0) return null;

  final tls = m['tls'] is Map
      ? Map<String, dynamic>.from(
          (m['tls'] as Map).map((k, v) => MapEntry(k.toString(), v)),
        )
      : null;
  final reality = tls?['reality'] is Map
      ? Map<String, dynamic>.from(
          ((tls!['reality'] as Map)).map((k, v) => MapEntry(k.toString(), v)),
        )
      : null;
  final alpn = (tls?['alpn'] as List?)?.map((e) => e.toString()).join(',');
  final transport = m['transport'] is Map
      ? Map<String, dynamic>.from(
          (m['transport'] as Map).map((k, v) => MapEntry(k.toString(), v)),
        )
      : null;
  TransportType tt = TransportType.tcp;
  String? wsPath;
  String? wsHost;
  String? serviceName;
  if (transport != null) {
    tt = switch (transport['type']?.toString()) {
      'ws' => TransportType.ws,
      'grpc' => TransportType.grpc,
      'httpupgrade' => TransportType.httpupgrade,
      'http' => TransportType.h2,
      _ => TransportType.tcp,
    };
    wsPath = transport['path']?.toString();
    final host = transport['host'];
    if (host is List && host.isNotEmpty) {
      wsHost = host.first.toString();
    } else if (host is String) {
      wsHost = host;
    }
    serviceName = transport['service_name']?.toString();
  }

  switch (type) {
    case 'vless':
      final uuid = m['uuid']?.toString() ?? '';
      if (uuid.isEmpty) return null;
      return ProxyNode(
        id: 'vless|$server|$port|$uuid',
        name: tag,
        protocol: ProxyProtocol.vless,
        server: server,
        port: port,
        secret: uuid,
        flow: _blank(m['flow']?.toString()),
        security: reality != null
            ? SecurityType.reality
            : tls != null
                ? SecurityType.tls
                : SecurityType.none,
        sni: _blank(tls?['server_name']?.toString()),
        fingerprint: _blank((tls?['utls'] as Map?)?['fingerprint']?.toString()),
        realityPublicKey: _blank(reality?['public_key']?.toString()),
        realityShortId: _blank(reality?['short_id']?.toString()),
        allowInsecure: tls?['insecure'] == true,
        transport: tt,
        wsPath: _blank(wsPath),
        wsHostHeader: _blank(wsHost),
        serviceName: _blank(serviceName),
        alpn: _blank(alpn),
      );
    case 'vmess':
      final uuid = m['uuid']?.toString() ?? '';
      if (uuid.isEmpty) return null;
      return ProxyNode(
        id: 'vmess|$server|$port|$uuid',
        name: tag,
        protocol: ProxyProtocol.vmess,
        server: server,
        port: port,
        secret: uuid,
        alterId: m['alter_id'] is int ? m['alter_id'] as int : 0,
        vmessSecurity: m['security']?.toString() ?? 'auto',
        security: tls != null ? SecurityType.tls : SecurityType.none,
        sni: _blank(tls?['server_name']?.toString()),
        fingerprint: _blank((tls?['utls'] as Map?)?['fingerprint']?.toString()),
        allowInsecure: tls?['insecure'] == true,
        transport: tt,
        wsPath: _blank(wsPath),
        wsHostHeader: _blank(wsHost),
        serviceName: _blank(serviceName),
        alpn: _blank(alpn),
      );
    case 'trojan':
      final password = m['password']?.toString() ?? '';
      if (password.isEmpty) return null;
      return ProxyNode(
        id: 'trojan|$server|$port|$password',
        name: tag,
        protocol: ProxyProtocol.trojan,
        server: server,
        port: port,
        secret: password,
        security: tls != null ? SecurityType.tls : SecurityType.none,
        sni: _blank(tls?['server_name']?.toString()),
        allowInsecure: tls?['insecure'] == true,
        transport: tt,
        wsPath: _blank(wsPath),
        wsHostHeader: _blank(wsHost),
        serviceName: _blank(serviceName),
        alpn: _blank(alpn),
      );
    case 'shadowsocks':
      final method = m['method']?.toString() ?? '';
      final password = m['password']?.toString() ?? '';
      if (method.isEmpty || password.isEmpty) return null;
      return ProxyNode(
        id: 'ss|$server|$port|$method|$password',
        name: tag,
        protocol: ProxyProtocol.shadowsocks,
        server: server,
        port: port,
        secret: password,
        ssMethod: method,
      );
    case 'tuic':
      final uuid = m['uuid']?.toString() ?? '';
      if (uuid.isEmpty) return null;
      return ProxyNode(
        id: 'tuic|$server|$port|$uuid',
        name: tag,
        protocol: ProxyProtocol.tuic,
        server: server,
        port: port,
        secret: uuid,
        password: _blank(m['password']?.toString()),
        security: SecurityType.tls,
        sni: _blank(tls?['server_name']?.toString()),
        allowInsecure: tls?['insecure'] == true,
        alpn: _blank(alpn),
        congestionControl: _blank(m['congestion_control']?.toString()),
        udpRelayMode: _blank(m['udp_relay_mode']?.toString()),
      );
    case 'hysteria2':
      final obfs = m['obfs'] is Map
          ? Map<String, dynamic>.from(
              (m['obfs'] as Map).map((k, v) => MapEntry(k.toString(), v)),
            )
          : null;
      return ProxyNode(
        id: 'hysteria2|$server|$port|${m['password']?.toString() ?? ''}',
        name: tag,
        protocol: ProxyProtocol.hysteria2,
        server: server,
        port: port,
        secret: m['password']?.toString() ?? '',
        security: SecurityType.tls,
        sni: _blank(tls?['server_name']?.toString()),
        allowInsecure: tls?['insecure'] == true,
        alpn: _blank(alpn),
        obfsPassword: _blank(obfs?['password']?.toString()),
      );
    case 'anytls':
      final password = m['password']?.toString() ?? '';
      if (password.isEmpty) return null;
      return ProxyNode(
        id: 'anytls|$server|$port|$password',
        name: tag,
        protocol: ProxyProtocol.anytls,
        server: server,
        port: port,
        secret: password,
        security: SecurityType.tls,
        sni: _blank(tls?['server_name']?.toString()),
        allowInsecure: tls?['insecure'] == true,
        alpn: _blank(alpn),
      );
    case 'wireguard':
      final privateKey = m['private_key']?.toString() ?? '';
      final peerKey = m['peer_public_key']?.toString() ?? '';
      if (privateKey.isEmpty || peerKey.isEmpty) return null;
      return ProxyNode(
        id: 'wg|$server|$port|$privateKey',
        name: tag,
        protocol: ProxyProtocol.wireguard,
        server: server,
        port: port,
        secret: privateKey,
        peerPublicKey: peerKey,
        presharedKey: _blank(m['pre_shared_key']?.toString()),
        localAddresses: (m['local_address'] as List?)
                ?.map((e) => e.toString())
                .where((e) => e.isNotEmpty)
                .toList() ??
            const [],
        reserved: (m['reserved'] as List?)
                ?.map((e) => e is int ? e : int.tryParse(e.toString()) ?? 0)
                .toList() ??
            const [],
        mtu: m['mtu'] is int ? m['mtu'] as int : null,
      );
    case 'ssh':
      final user = m['user']?.toString() ?? '';
      if (user.isEmpty) return null;
      return ProxyNode(
        id: 'ssh|$server|$port|$user',
        name: tag,
        protocol: ProxyProtocol.ssh,
        server: server,
        port: port,
        secret: user,
        password: _blank(m['password']?.toString()),
        privateKey: _blank(m['private_key']?.toString()),
      );
    case 'socks':
      final user = m['username']?.toString() ?? '';
      final password = m['password']?.toString() ?? '';
      if (user.isEmpty && password.isEmpty) return null;
      return ProxyNode(
        id: 'socks|$server|$port|$user|$password',
        name: tag,
        protocol: ProxyProtocol.socks,
        server: server,
        port: port,
        secret: password,
        username: user.isEmpty ? null : user,
      );
    default:
      return null;
  }
}
