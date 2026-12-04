/// Builds sing-box configurations from parsed nodes.
///
/// Targets the sing-box 1.14.x config schema, validated against 1.14.7
/// with `sing-box check` plus a live Reality connection test. The 1.12
/// DNS rework is not backwards compatible — every deviation from the old
/// 1.11 format carries a migration note at the site.
///
/// Supports the Hiddify-style anti-censorship chain: when the proxy server
/// itself is blocked, every outbound dials through WARP (wireguard) or
/// through a local Psiphon tunnel. Pure Dart: same file works in
/// `flutter test` and scripts/selfcheck.dart.
library;

import 'dart:convert';

import 'models.dart';

/// Options that map to app settings.
class CoreOptions {
  const CoreOptions({
    this.tunEnabled = true,
    this.mixedPort = 2080,
    this.allowLan = false,
    this.logLevel = 'info',
    this.unblocker = UnblockerMode.none,
    this.warp,
    this.psiphonPort = 7070,
    this.blockAds = false,
    this.regionBypass,
    this.appRoutingMode = AppRoutingMode.all,
    this.appPackages = const [],
    this.mobileNetworkCompatibility = false,
  });

  final bool tunEnabled;
  final int mixedPort;
  final bool allowLan;
  final String logLevel;

  /// Anti-censorship chain (see [UnblockerMode]).
  final UnblockerMode unblocker;

  /// Required when [unblocker] is warp / warpOnly.
  final WarpConfig? warp;

  /// Loopback SOCKS port where psiphon-tunnel-core is expected to listen.
  final int psiphonPort;

  /// Reject connections to ad/tracker domains (remote rule-set).
  final bool blockAds;

  /// Route traffic to these countries' domains/IPs directly, bypassing the
  /// proxy — 'ir', 'cn' or 'ru' (the Hiddify "bypass my region" staple).
  final String? regionBypass;
  final AppRoutingMode appRoutingMode;
  final List<String> appPackages;

  /// Prefer reliable TCP/IPv4 browsing on mobile proxies that cannot carry
  /// IPv6 or QUIC end to end. Desktop configurations keep their full routes.
  final bool mobileNetworkCompatibility;

  /// The tag of the outbound every proxy dials through, or null.
  String? get chainTag => switch (unblocker) {
        UnblockerMode.warp => warpTag,
        UnblockerMode.psiphon => psiphonTag,
        _ => null,
      };
}

/// Tag of the selector outbound the UI points at.
const String selectorTag = 'PROXY';
const String autoTag = 'auto';
const String warpTag = 'warp';
const String psiphonTag = 'psiphon';

/// The stable outbound tag for [node]: `name#id8` where id8 is a FNV-1a hash
/// of the node id (stable across runs and releases — Dart's `hashCode` is
/// not). Selection survives name collisions and list reshuffles: the tag is
/// derived from the node's identity, not its position. Pass this value as
/// `selectedTag` to pin a node.
String outboundTagFor(ProxyNode node) => '${node.name}#${_stableId8(node.id)}';

String _stableId8(String id) {
  var h = 0x811c9dc5; // FNV-1a 32-bit offset basis
  for (final c in id.codeUnits) {
    h = (h ^ (c & 0xff)) * 0x01000193 & 0xFFFFFFFF;
    h = (h ^ ((c >> 8) & 0xff)) * 0x01000193 & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// Full config as a pretty JSON string, ready to hand to the core (or to
/// `sing-box check` in integration tests).
String buildSingboxConfigJson(
  List<ProxyNode> nodes, {
  String? selectedTag,
  CoreOptions options = const CoreOptions(),
}) =>
    const JsonEncoder.withIndent('  ').convert(
      buildSingboxConfig(nodes, selectedTag: selectedTag, options: options),
    );

Map<String, dynamic> buildSingboxConfig(
  List<ProxyNode> nodes, {
  String? selectedTag,
  CoreOptions options = const CoreOptions(),
}) {
  final chainTag = options.chainTag;
  final warpOnly = options.unblocker == UnblockerMode.warpOnly;
  final dnsOnly = options.unblocker == UnblockerMode.dnsOnly;
  final skipNodes = warpOnly || dnsOnly;
  if (options.unblocker == UnblockerMode.warp ||
      options.unblocker == UnblockerMode.psiphon) {
    _requireChainCredentials(options);
  }
  if (warpOnly && options.warp == null) {
    throw ArgumentError('unblocker=warpOnly requires warp credentials');
  }

  // Node outbounds (skipped in warp-only and DNS-only modes).
  final outbounds = <Map<String, dynamic>>[];
  final endpoints = <Map<String, dynamic>>[];
  final tags = <String>[];
  final usedTags = <String>{};
  if (!skipNodes) {
    for (final node in nodes) {
      final outbound = nodeToOutbound(node);
      if (outbound == null) continue;
      // Tags are stable per node id (see [outboundTagFor]): a subscription
      // refresh must not reshuffle which colliding name keeps which node.
      var tag = outboundTagFor(node);
      var n = 2; // belt-and-braces: ids are unique, so this never triggers.
      while (!usedTags.add(tag)) {
        tag = '$tag $n';
        n++;
      }
      outbound['tag'] = tag;
      if (chainTag != null) outbound['detour'] = chainTag;
      if (node.protocol == ProxyProtocol.wireguard) {
        endpoints.add(outbound);
      } else {
        outbounds.add(outbound);
      }
      tags.add(tag);
    }
    if (tags.isEmpty) {
      throw ArgumentError.value(nodes, 'nodes', 'no usable outbounds');
    }
  }
  final selected = dnsOnly
      ? 'direct'
      : warpOnly
          ? warpTag
          : tags.contains(selectedTag)
              ? selectedTag
              : autoTag;

  final selector = <String, dynamic>{
    'type': 'selector',
    'tag': selectorTag,
    // The chain outbounds (warp/psiphon) are transports, not destinations —
    // they stay out of the selector.
    'outbounds': dnsOnly
        ? ['direct']
        : warpOnly
            ? [warpTag]
            : [...tags, autoTag],
    'default': selected,
    'interrupt_exist_connections': true,
  };

  final outboundsJson = <Map<String, dynamic>>[selector];
  if (!skipNodes) {
    outboundsJson.add({
      'type': 'urltest',
      'tag': autoTag,
      'outbounds': tags,
      'url': 'https://www.gstatic.com/generate_204',
      'interval': '3m',
      'tolerance': 50,
    });
  }
  outboundsJson
    ..addAll(outbounds)
    ..add({'type': 'direct', 'tag': 'direct'});

  // Chain outbounds exist only when their mode is active — a bare config
  // should not carry unused transports.
  if (options.unblocker == UnblockerMode.psiphon) {
    outboundsJson.add(_psiphonOutbound(options));
  }

  return {
    'log': {'level': options.logLevel, 'timestamp': true},
    'dns': {
      // 1.12 reworked DNS servers: each carries an explicit `type` and the
      // legacy `address` form is removed in 1.14 (FATAL on 1.14.7:
      // "legacy DNS server formats are deprecated ... removed in 1.14.0").
      'servers': [
        {
          'type': 'https',
          'tag': 'proxy-dns',
          'server': '1.1.1.1',
          'detour': selectorTag,
        },
        {'type': 'local', 'tag': 'local-dns'},
      ],
      // The legacy rule {outbound: any, server: local-dns} became
      // route.default_domain_resolver (see [_route]); independent_cache is
      // a no-op since 1.14 and slated for removal in 1.16.
      'final': 'proxy-dns',
      'strategy':
          options.mobileNetworkCompatibility ? 'ipv4_only' : 'prefer_ipv4',
    },
    'inbounds': [
      if (options.tunEnabled)
        {
          'type': 'tun',
          'tag': 'tun-in',
          'address': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
          'mtu': options.mobileNetworkCompatibility ? 1500 : 9000,
          'auto_route': true,
          'strict_route': true,
          'stack': 'mixed',
          if (options.appRoutingMode == AppRoutingMode.onlySelected &&
              options.appPackages.isNotEmpty)
            'include_package': options.appPackages,
          if (options.appRoutingMode == AppRoutingMode.bypassSelected &&
              options.appPackages.isNotEmpty)
            'exclude_package': options.appPackages,
        },
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': options.allowLan ? '0.0.0.0' : '127.0.0.1',
        'listen_port': options.mixedPort,
      },
    ],
    'outbounds': outboundsJson,
    if (endpoints.isNotEmpty ||
        options.unblocker == UnblockerMode.warp ||
        options.unblocker == UnblockerMode.warpOnly)
      'endpoints': [
        ...endpoints,
        if (options.unblocker == UnblockerMode.warp ||
            options.unblocker == UnblockerMode.warpOnly)
          _warpEndpoint(options.warp!),
      ],
    'route': _route(options, hasNodes: !warpOnly && tags.isNotEmpty),
    'experimental': {
      'clash_api': {
        'external_controller': '127.0.0.1:9090',
        'default_mode': 'rule',
      },
    },
  };
}

Map<String, dynamic> _route(CoreOptions options, {required bool hasNodes}) {
  final ruleSets = <Map<String, dynamic>>[];
  final rules = <Map<String, dynamic>>[
    if (options.mobileNetworkCompatibility)
      // Failed UDP/443 requests must fail promptly so Chromium retries HTTPS
      // over TCP instead of waiting on a proxy without working UDP relay.
      {'network': 'udp', 'port': 443, 'action': 'reject'},
    {'action': 'sniff'},
    {'protocol': 'dns', 'action': 'hijack-dns'},
  ];
  if (options.blockAds) {
    ruleSets.add(_geositeRuleSet('category-ads-all'));
    rules.add({
      'rule_set': ['geosite-category-ads-all'],
      'action': 'reject',
    });
  }
  final region = options.regionBypass;
  if (region != null && region.isNotEmpty && region != 'none') {
    final r = region.toLowerCase();
    ruleSets.add(_geositeRuleSet('category-$r'));
    ruleSets.add(_geoipRuleSet(r));
    rules.add({
      'rule_set': ['geosite-category-$r', 'geoip-$r'],
      'outbound': 'direct',
    });
  }
  rules.add({'ip_is_private': true, 'outbound': 'direct'});
  return {
    'rules': rules,
    if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
    // Required since 1.12: how the core resolves domain-shaped server
    // addresses (the replacement for the legacy dns rule {outbound: any}).
    'default_domain_resolver': {'server': 'local-dns'},
    'final': selectorTag,
    'auto_detect_interface': true,
  };
}

Map<String, dynamic> _geositeRuleSet(String category) => {
      'type': 'remote',
      'tag': 'geosite-$category',
      'format': 'binary',
      'url':
          'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-$category.srs',
      'download_detour': selectorTag,
    };

Map<String, dynamic> _geoipRuleSet(String code) => {
      'type': 'remote',
      'tag': 'geoip-$code',
      'format': 'binary',
      'url':
          'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-$code.srs',
      'download_detour': selectorTag,
    };

/// Minimal single-node config for a throughput speed test: one mixed
/// inbound on a private port, the node as the only outbound, route final →
/// node. The speed-test backend (lib/speedtest.dart) starts an ephemeral
/// core with this config once the platform bridge lands (docs/M1), then
/// downloads the test file through `127.0.0.1:<listenPort>` and measures the
/// bytes that actually arrive.
Map<String, dynamic> buildNodeTestConfig(
  ProxyNode node, {
  int listenPort = 2180,
}) {
  final outbound = nodeToOutbound(node);
  if (outbound == null) {
    throw ArgumentError.value(node, 'node', 'cannot build a test outbound');
  }
  return {
    'log': {'level': 'error', 'timestamp': false},
    'dns': {
      'servers': [
        {'type': 'local', 'tag': 'local-dns'},
      ],
    },
    'inbounds': [
      {
        'type': 'mixed',
        'tag': 'test-in',
        'listen': '127.0.0.1',
        'listen_port': listenPort,
      },
    ],
    'outbounds': [
      if (node.protocol != ProxyProtocol.wireguard) outbound,
      {'type': 'direct', 'tag': 'direct'},
    ],
    if (node.protocol == ProxyProtocol.wireguard) 'endpoints': [outbound],
    'route': {
      'rules': [
        {'action': 'sniff'},
      ],
      'default_domain_resolver': {'server': 'local-dns'},
      'final': outbound['tag'],
      'auto_detect_interface': true,
    },
  };
}

String buildNodeTestConfigJson(ProxyNode node, {int listenPort = 2180}) =>
    const JsonEncoder.withIndent('  ')
        .convert(buildNodeTestConfig(node, listenPort: listenPort));

Map<String, dynamic> _warpEndpoint(WarpConfig warp) => {
      'type': 'wireguard',
      'tag': warpTag,
      'address': warp.addresses,
      'private_key': warp.privateKey,
      'mtu': 1280,
      'peers': [
        {
          'address': WarpConfig.defaultEndpointHost,
          'port': WarpConfig.defaultEndpointPort,
          'public_key': warp.peerPublicKey,
          'allowed_ips': ['0.0.0.0/0', '::/0'],
          'reserved': warp.reserved,
        },
      ],
    };

Map<String, dynamic> _psiphonOutbound(CoreOptions options) {
  if (options.unblocker == UnblockerMode.psiphon) {
    return {
      'type': 'socks',
      'tag': psiphonTag,
      'server': '127.0.0.1',
      'server_port': options.psiphonPort,
      'version': '5',
    };
  }
  return {'type': 'direct', 'tag': psiphonTag};
}

void _requireChainCredentials(CoreOptions options) {
  if (options.unblocker == UnblockerMode.warp && options.warp == null) {
    throw ArgumentError(
      'unblocker=warp requires warp credentials — register a WARP account first',
    );
  }
  // psiphon needs no credentials here: the tunnel runs out-of-process and
  // the config just points at its local SOCKS port.
}

/// One node → one sing-box outbound. Returns null for nodes that cannot
/// possibly connect (missing host / port, or the credential their protocol
/// requires).
Map<String, dynamic>? nodeToOutbound(ProxyNode node) {
  if (node.server.isEmpty || node.port <= 0) return null;
  final base = <String, dynamic>{
    'tag': node.name,
    'server': node.server,
    'server_port': node.port,
  };
  var useTlsTransport = true;
  switch (node.protocol) {
    case ProxyProtocol.vless:
      // A malformed UUID aborts the whole config init (the core validates
      // credentials eagerly), so an unusable node skips itself here.
      if (node.secret.isEmpty || !_isValidUuid(node.secret)) return null;
      base['type'] = 'vless';
      base['uuid'] = node.secret;
      if (node.flow != null) base['flow'] = _normalizeFlow(node.flow);
    case ProxyProtocol.vmess:
      if (node.secret.isEmpty || !_isValidUuid(node.secret)) return null;
      base['type'] = 'vmess';
      base['uuid'] = node.secret;
      base['alter_id'] = node.alterId;
      base['security'] = node.vmessSecurity ?? 'auto';
    case ProxyProtocol.trojan:
      if (node.secret.isEmpty) return null;
      base['type'] = 'trojan';
      base['password'] = node.secret;
    case ProxyProtocol.shadowsocks:
      if (node.ssMethod == null || node.secret.isEmpty) return null;
      base['type'] = 'shadowsocks';
      base['method'] = node.ssMethod;
      base['password'] = node.secret;
    case ProxyProtocol.tuic:
      if (node.secret.isEmpty || !_isValidUuid(node.secret)) return null;
      base['type'] = 'tuic';
      base['uuid'] = node.secret;
      if (node.password != null) base['password'] = node.password;
      if (node.congestionControl != null) {
        base['congestion_control'] = node.congestionControl;
      }
      if (node.udpRelayMode != null) {
        base['udp_relay_mode'] = node.udpRelayMode;
      }
    case ProxyProtocol.hysteria2:
      base['type'] = 'hysteria2';
      if (node.secret.isNotEmpty) base['password'] = node.secret;
      if (node.obfsPassword != null) {
        base['obfs'] = {'type': 'salamander', 'password': node.obfsPassword};
      }
    case ProxyProtocol.anytls:
      if (node.secret.isEmpty) return null;
      base['type'] = 'anytls';
      base['password'] = node.secret;
    case ProxyProtocol.wireguard:
      if (node.secret.isEmpty || node.peerPublicKey == null) return null;
      base['type'] = 'wireguard';
      base['private_key'] = node.secret;
      base['address'] =
          node.localAddresses.isEmpty ? ['172.16.0.2/32'] : node.localAddresses;
      base['peers'] = [
        {
          'address': node.server,
          'port': node.port,
          'public_key': node.peerPublicKey,
          'allowed_ips': ['0.0.0.0/0', '::/0'],
          if (node.presharedKey != null) 'pre_shared_key': node.presharedKey,
          if (node.reserved.isNotEmpty) 'reserved': node.reserved,
        },
      ];
      base.remove('server');
      base.remove('server_port');
      base['mtu'] = node.mtu ?? 1280;
      useTlsTransport = false; // wireguard has no TLS/transport blocks.
    case ProxyProtocol.ssh:
      if (node.secret.isEmpty) return null;
      base['type'] = 'ssh';
      base['user'] = node.secret;
      if (node.password != null) base['password'] = node.password;
      if (node.privateKey != null) base['private_key'] = node.privateKey;
      useTlsTransport = false;
    case ProxyProtocol.socks:
      base['type'] = 'socks';
      base['version'] = '5';
      if (node.username != null) base['username'] = node.username;
      if (node.secret.isNotEmpty) base['password'] = node.secret;
      useTlsTransport = false;
  }
  // REALITY credentials are validated hard by the core ("invalid
  // public_key" aborts the whole config init on 1.14.7) — drop the node,
  // not the config.
  if (useTlsTransport && node.security == SecurityType.reality) {
    if (!_validRealityCredentials(node.realityPublicKey, node.realityShortId)) {
      return null;
    }
  }
  final tls = useTlsTransport ? _tlsBlock(node) : null;
  if (tls != null) base['tls'] = tls;
  final transport = useTlsTransport ? _transportBlock(node) : null;
  if (transport != null) base['transport'] = transport;
  return base;
}

/// uTLS fingerprints sing-box 1.14 accepts (each one verified with
/// `sing-box check` against 1.14.7). Panels hand out anything — "unsafe",
/// "hellochrome_120" — and a single unknown value aborts the config.
const Set<String> _utlsFingerprints = {
  'chrome',
  'firefox',
  'safari',
  'ios',
  'android',
  'edge',
  '360',
  'qq',
  'random',
  'randomized',
};

/// sing-box implements only the Xray `xtls-rprx-vision` flow; the
/// `-udp443` variant exists in Xray alone and aborts config init.
String? _normalizeFlow(String? flow) =>
    flow == 'xtls-rprx-vision-udp443' ? 'xtls-rprx-vision' : flow;

Map<String, dynamic>? _tlsBlock(ProxyNode node) {
  if (node.security == SecurityType.none) return null;
  // REALITY requires uTLS; links with an empty fp= fall back to chrome.
  // An unrecognized fingerprint keeps plain TLS on Go's default hello
  // (uTLS dropped) and REALITY on chrome.
  var fingerprint = node.fingerprint;
  if (fingerprint != null && !_utlsFingerprints.contains(fingerprint)) {
    fingerprint = null;
  }
  if (node.security == SecurityType.reality && fingerprint == null) {
    fingerprint = 'chrome';
  }
  final alpn = node.alpn
      ?.split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  return {
    'enabled': true,
    'server_name': node.sni ?? node.server,
    'insecure': node.allowInsecure,
    if (alpn != null && alpn.isNotEmpty) 'alpn': alpn,
    if (fingerprint != null)
      'utls': {'enabled': true, 'fingerprint': fingerprint},
    if (node.security == SecurityType.reality)
      'reality': {
        'enabled': true,
        'public_key': _normalizeBase64Url(node.realityPublicKey),
        'short_id': node.realityShortId ?? '',
      },
  };
}

/// sing-box decodes the REALITY public key with raw (unpadded) base64url — a
/// panel that hands out a padded key (`…=`) makes the core refuse the whole
/// config (found by scripts/smoke_core.dart against sing-box 1.11.15).
/// Normalizing here covers every import path (share link, manual form,
/// sing-box JSON) with one point of truth.
String _normalizeBase64Url(String? value) {
  var v = (value ?? '').trim();
  if (v.isEmpty) return '';
  // Whitespace-stripped base64url: the charset swap is safe to attempt — a
  // standard-alphabet key works for REALITY in practice via this mapping.
  v = v
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('+', '-')
      .replaceAll('/', '_');
  while (v.endsWith('=')) {
    v = v.substring(0, v.length - 1);
  }
  return v;
}

final RegExp _uuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

bool _isValidUuid(String v) => _uuidRe.hasMatch(v.trim());

/// REALITY credentials the core validates hard: public_key must decode to
/// exactly 32 bytes of raw base64url and short_id must be ≤ 8 bytes of hex.
bool _validRealityCredentials(String? publicKey, String? shortId) {
  final pk = _normalizeBase64Url(publicKey);
  if (pk.isEmpty) return false;
  try {
    final padded = pk + '=' * ((4 - pk.length % 4) % 4);
    if (base64Url.decode(padded).length != 32) return false;
  } on FormatException {
    return false;
  }
  final sid = (shortId ?? '').trim();
  return sid.length <= 16 && RegExp(r'^[0-9a-fA-F]*$').hasMatch(sid);
}

Map<String, dynamic>? _transportBlock(ProxyNode node) {
  switch (node.transport) {
    case TransportType.tcp:
      return null;
    case TransportType.ws:
      final headers = <String, dynamic>{};
      if (node.wsHostHeader != null) headers['Host'] = node.wsHostHeader;
      return {
        'type': 'ws',
        'path': node.wsPath ?? '/',
        if (headers.isNotEmpty) 'headers': headers,
      };
    case TransportType.grpc:
      return {'type': 'grpc', 'service_name': node.serviceName ?? ''};
    case TransportType.httpupgrade:
      return {
        'type': 'httpupgrade',
        'path': node.wsPath ?? '/',
        if (node.wsHostHeader != null) 'host': node.wsHostHeader,
      };
    case TransportType.h2:
      return {
        'type': 'http',
        'path': node.wsPath ?? '/',
        if (node.wsHostHeader != null) 'host': [node.wsHostHeader],
      };
  }
}
