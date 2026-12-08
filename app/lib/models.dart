/// Data models shared by the parser, config builder and UI.
///
/// Pure Dart on purpose (no Flutter imports) so parsing and config
/// generation can be exercised outside the framework — see
/// /home/z/.../scripts/selfcheck.dart and app/test/.
library;

/// Wire protocol of a node.
enum ProxyProtocol {
  vless,
  vmess,
  trojan,
  shadowsocks,
  tuic,
  hysteria2,
  anytls,
  wireguard,
  ssh,
  socks,
}

/// Transport-level security.
enum SecurityType { none, tls, reality }

/// How the stream is carried over the wire.
enum TransportType { tcp, ws, grpc, httpupgrade, h2 }

/// One proxy node parsed from a subscription or share link.
class ProxyNode {
  const ProxyNode({
    required this.id,
    required this.name,
    required this.protocol,
    required this.server,
    required this.port,
    required this.secret,
    this.flow,
    this.security = SecurityType.none,
    this.sni,
    this.fingerprint,
    this.realityPublicKey,
    this.realityShortId,
    this.realitySpiderX,
    this.allowInsecure = false,
    this.transport = TransportType.tcp,
    this.wsPath,
    this.wsHostHeader,
    this.serviceName,
    this.alpn,
    this.alterId = 0,
    this.vmessSecurity,
    this.ssMethod,
    this.username,
    this.password,
    this.privateKey,
    this.peerPublicKey,
    this.presharedKey,
    this.localAddresses = const [],
    this.reserved = const [],
    this.mtu,
    this.congestionControl,
    this.udpRelayMode,
    this.obfsPassword,
  });

  /// Stable identity used for dedupe and selection. Two links that point at
  /// the same server with the same credential collapse into one node.
  final String id;

  /// Display name (fragment / remark).
  final String name;

  final ProxyProtocol protocol;

  /// Hostname or IP.
  final String server;

  /// VLESS/VMess UUID, Trojan password or Shadowsocks password.
  final String secret;
  final int port;

  /// VLESS only: xtls-rprx-vision flow control.
  final String? flow;

  final SecurityType security;

  /// TLS / REALITY server name.
  final String? sni;

  /// uTLS fingerprint (chrome, firefox, ...). Empty in some links — the
  /// config builder substitutes "chrome" for REALITY, which requires uTLS.
  final String? fingerprint;

  final String? realityPublicKey;
  final String? realityShortId;
  final String? realitySpiderX;

  final bool allowInsecure;

  final TransportType transport;

  /// WebSocket / HTTP-upgrade / h2 path.
  final String? wsPath;

  /// Host header (CDN fronting) for ws / httpupgrade / h2.
  final String? wsHostHeader;

  /// gRPC service name.
  final String? serviceName;

  /// Comma separated ALPN list, e.g. "h2,http/1.1" (may contain spaces).
  final String? alpn;

  /// VMess only.
  final int alterId;
  final String? vmessSecurity;

  /// Shadowsocks only.
  final String? ssMethod;

  /// SOCKS / SSH username (the password lives in [password] or [secret]).
  final String? username;

  /// Secondary credential: TUIC password, SOCKS / SSH password.
  final String? password;

  /// SSH private key (PEM text). TUIC/WireGuard keys live in [secret] /
  /// [peerPublicKey]; the SSH username lives in [secret].
  final String? privateKey;

  /// WireGuard peer public key (the interface private key lives in [secret]).
  final String? peerPublicKey;

  /// WireGuard optional pre-shared key.
  final String? presharedKey;

  /// WireGuard interface addresses, e.g. ["172.16.0.2/32"].
  final List<String> localAddresses;

  /// WireGuard / WARP "reserved" bytes (client_id), 0-3 entries.
  final List<int> reserved;

  /// WireGuard MTU override.
  final int? mtu;

  /// TUIC congestion controller ("cubic", "bbr").
  final String? congestionControl;

  /// TUIC UDP relay mode ("native", "quic").
  final String? udpRelayMode;

  /// Hysteria2 obfs (salamander) password.
  final String? obfsPassword;

  /// Two-letter badge shown in the node list.
  String get protocolTag => switch (protocol) {
        ProxyProtocol.vless => 'VL',
        ProxyProtocol.vmess => 'VM',
        ProxyProtocol.trojan => 'TR',
        ProxyProtocol.shadowsocks => 'SS',
        ProxyProtocol.tuic => 'TU',
        ProxyProtocol.hysteria2 => 'H2',
        ProxyProtocol.anytls => 'AT',
        ProxyProtocol.wireguard => 'WG',
        ProxyProtocol.ssh => 'SH',
        ProxyProtocol.socks => 'S5',
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'protocol': protocol.name,
        'server': server,
        'port': port,
        'secret': secret,
        if (flow != null) 'flow': flow,
        'security': security.name,
        if (sni != null) 'sni': sni,
        if (fingerprint != null) 'fingerprint': fingerprint,
        if (realityPublicKey != null) 'realityPublicKey': realityPublicKey,
        if (realityShortId != null) 'realityShortId': realityShortId,
        if (realitySpiderX != null) 'realitySpiderX': realitySpiderX,
        'allowInsecure': allowInsecure,
        'transport': transport.name,
        if (wsPath != null) 'wsPath': wsPath,
        if (wsHostHeader != null) 'wsHostHeader': wsHostHeader,
        if (serviceName != null) 'serviceName': serviceName,
        if (alpn != null) 'alpn': alpn,
        'alterId': alterId,
        if (vmessSecurity != null) 'vmessSecurity': vmessSecurity,
        if (ssMethod != null) 'ssMethod': ssMethod,
        if (username != null) 'username': username,
        if (password != null) 'password': password,
        if (privateKey != null) 'privateKey': privateKey,
        if (peerPublicKey != null) 'peerPublicKey': peerPublicKey,
        if (presharedKey != null) 'presharedKey': presharedKey,
        'localAddresses': localAddresses,
        'reserved': reserved,
        if (mtu != null) 'mtu': mtu,
        if (congestionControl != null) 'congestionControl': congestionControl,
        if (udpRelayMode != null) 'udpRelayMode': udpRelayMode,
        if (obfsPassword != null) 'obfsPassword': obfsPassword,
      };

  factory ProxyNode.fromJson(Map<String, dynamic> json) => ProxyNode(
        id: json['id'] as String,
        name: json['name'] as String,
        protocol: _enumOf(
          ProxyProtocol.values,
          json['protocol'],
          ProxyProtocol.vless,
        ),
        server: json['server'] as String,
        port: json['port'] as int,
        secret: json['secret'] as String,
        flow: json['flow'] as String?,
        security:
            _enumOf(SecurityType.values, json['security'], SecurityType.none),
        sni: json['sni'] as String?,
        fingerprint: json['fingerprint'] as String?,
        realityPublicKey: json['realityPublicKey'] as String?,
        realityShortId: json['realityShortId'] as String?,
        realitySpiderX: json['realitySpiderX'] as String?,
        allowInsecure: json['allowInsecure'] as bool? ?? false,
        transport: _enumOf(
          TransportType.values,
          json['transport'],
          TransportType.tcp,
        ),
        wsPath: json['wsPath'] as String?,
        wsHostHeader: json['wsHostHeader'] as String?,
        serviceName: json['serviceName'] as String?,
        alpn: json['alpn'] as String?,
        alterId: json['alterId'] as int? ?? 0,
        vmessSecurity: json['vmessSecurity'] as String?,
        ssMethod: json['ssMethod'] as String?,
        username: json['username'] as String?,
        password: json['password'] as String?,
        privateKey: json['privateKey'] as String?,
        peerPublicKey: json['peerPublicKey'] as String?,
        presharedKey: json['presharedKey'] as String?,
        localAddresses: (json['localAddresses'] as List<dynamic>?)
                ?.map((e) => e as String)
                .toList() ??
            const [],
        reserved: (json['reserved'] as List<dynamic>?)
                ?.map((e) => e as int)
                .toList() ??
            const [],
        mtu: json['mtu'] as int?,
        congestionControl: json['congestionControl'] as String?,
        udpRelayMode: json['udpRelayMode'] as String?,
        obfsPassword: json['obfsPassword'] as String?,
      );

  static T _enumOf<T extends Enum>(List<T> values, Object? raw, T fallback) {
    final name = raw?.toString();
    for (final v in values) {
      if (v.name == name) return v;
    }
    return fallback;
  }
}

/// A remote subscription the app refreshes over HTTP.
class Profile {
  const Profile({
    required this.id,
    required this.name,
    required this.url,
    this.lastUpdated,
    this.nodeCount = 0,
  });

  final String id;
  final String name;
  final String url;
  final DateTime? lastUpdated;
  final int nodeCount;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'lastUpdated': lastUpdated?.toIso8601String(),
        'nodeCount': nodeCount,
      };

  factory Profile.fromJson(Map<String, dynamic> json) => Profile(
        id: json['id'] as String,
        name: json['name'] as String,
        url: json['url'] as String,
        lastUpdated: json['lastUpdated'] == null
            ? null
            : DateTime.tryParse(json['lastUpdated'] as String),
        nodeCount: json['nodeCount'] as int? ?? 0,
      );
}

/// Anti-censorship chain mode, in the spirit of Hiddify's "broken switch":
/// when the proxy server itself is blocked, dial it through an unblocker.
enum UnblockerMode {
  /// Direct connection (default).
  none,

  /// Register a Cloudflare WARP tunnel and dial every proxy through it.
  warp,

  /// WARP as the only hop — no proxy outbound at all.
  warpOnly,

  /// 1.1.1.1-app-style DNS-only mode: the TUN intercepts plain DNS and
  /// resolves everything through Cloudflare DoH (https://1.1.1.1/dns-query)
  /// while all other traffic stays direct. No proxy involved.
  dnsOnly,

  /// Dial through a local Psiphon tunnel (psiphon-tunnel-core exposing a
  /// SOCKS5 port on loopback; see docs/PLATFORM_CORE.md).
  psiphon,
}

/// Android VPN app routing. Only one package list may be active at a time.
enum AppRoutingMode { all, onlySelected, bypassSelected }

/// Cloudflare WARP wireguard credentials (wgcf-style account).
class WarpConfig {
  const WarpConfig({
    required this.privateKey,
    required this.peerPublicKey,
    required this.addressV4,
    required this.addressV6,
    this.reserved = const [0, 0, 0],
  });

  /// The known public key of the WARP edge peer (same constant wgcf and
  /// Hiddify use).
  static const String defaultPeerPublicKey =
      'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=';
  static const String defaultEndpointHost = 'engage.cloudflareclient.com';
  static const int defaultEndpointPort = 2408;

  final String privateKey;
  final String peerPublicKey;

  /// e.g. 172.16.0.2/32
  final String addressV4;

  /// e.g. 2606:4700:110:.../128
  final String addressV6;

  /// WARP's 3 "reserved" bytes (client_id) — required for the handshake.
  final List<int> reserved;

  List<String> get addresses {
    final v4 = addressV4.trim();
    final v6 = addressV6.trim();
    return [
      if (v4.isNotEmpty) v4.contains('/') ? v4 : '$v4/32',
      if (v6.isNotEmpty) v6.contains('/') ? v6 : '$v6/128',
    ];
  }

  Map<String, dynamic> toJson() => {
        'privateKey': privateKey,
        'peerPublicKey': peerPublicKey,
        'addressV4': addressV4,
        'addressV6': addressV6,
        'reserved': reserved,
      };

  factory WarpConfig.fromJson(Map<String, dynamic> json) => WarpConfig(
        privateKey: json['privateKey'] as String,
        peerPublicKey: json['peerPublicKey'] as String? ?? defaultPeerPublicKey,
        addressV4: json['addressV4'] as String? ?? '172.16.0.2/32',
        addressV6: json['addressV6'] as String? ?? '2606:4700:110::/128',
        reserved: (json['reserved'] as List<dynamic>?)
                ?.map((e) => e as int)
                .toList() ??
            const [0, 0, 0],
      );
}
