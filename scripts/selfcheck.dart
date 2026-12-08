/// Standalone self-check for the pure-Dart core (models / parser / config /
/// latency). Runs with a plain `dart` VM — no Flutter, no pubspec needed:
///
///   dart /home/z/my-project/scripts/selfcheck.dart
///
/// It exercises the exact files the Flutter app ships, so a green run here
/// means the parsing + config-generation pipeline is correct.
import 'dart:convert';
import 'dart:io';

import '../app/lib/clash_api.dart';
import '../app/lib/config.dart';
import '../app/lib/core_contract.dart';
import '../app/lib/core_desktop.dart';
import '../app/lib/core_failure.dart';
import '../app/lib/models.dart';
import '../app/lib/parser.dart';
import '../app/lib/speedtest.dart';
import '../app/lib/warp.dart';

var _failures = 0;

void check(String label, bool condition) {
  if (condition) {
    stdout.writeln('  ok    $label');
  } else {
    _failures++;
    stdout.writeln('  FAIL  $label');
  }
}

Future<void> main() async {
  stdout.writeln('selfcheck: parser');

  // Shape taken from the user's real subscription (values replaced with
  // documentation ranges so no real credentials appear anywhere in the repo).
  // pbk is a valid 32-byte raw-base64url key: since the 1.14 migration the
  // config builder drops nodes whose REALITY credentials cannot decode.
  final reality = parseShareLink(
    'vless://00000000-1111-4e99-9a95-444444444444@203.0.113.10:443?encryption=none'
    '&flow=xtls-rprx-vision&fp=&pbk=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8'
    '&security=reality&sid=aabbccdd0011&sni=yahoo.com&type=tcp#Tanishq%20Karnawat%20-%200001',
  );
  check('reality node parsed', reality != null);
  check('reality fields', () {
    if (reality == null) return false;
    return reality.protocol == ProxyProtocol.vless &&
        reality.security == SecurityType.reality &&
        reality.flow == 'xtls-rprx-vision' &&
        reality.sni == 'yahoo.com' &&
        reality.fingerprint == null && // fp= empty
        reality.realityShortId == 'aabbccdd0011' &&
        reality.name == 'Tanishq Karnawat - 0001';
  }());

  final ws = parseShareLink(
    'vless://00000000-3333-4e99-9a95-555555555555@198.51.100.20:80?path=/dev-ws-path'
    '&security=none&encryption=none&host=digi--v2raycncfs.example.org.&type=ws#Tanishq%20Karnawat%20-%200002',
  );
  check(
    'ws no-tls node parsed',
    ws != null &&
        ws.transport == TransportType.ws &&
        ws.security == SecurityType.none,
  );

  final tlsAlpn = parseShareLink(
    'vless://00000000-0000-0001-0000-000000000000@198.51.100.4:443?security=tls'
    '&alpn=h2,%20http/1.1&fp=chrome&sni=edge.example#TLS-ALPN',
  );
  check('alpn normalised (space stripped)', tlsAlpn?.alpn == 'h2,http/1.1');

  // id must be a real UUID: the core validates vmess credentials eagerly
  // since 1.14, and the builder drops malformed ones instead of failing the
  // whole config.
  final vmessPayload = base64.encode(
    utf8.encode(
      '{"v":"2","ps":"VM","add":"198.51.100.9","port":"8443",'
      '"id":"00000000-2222-4e99-9a95-333333333333","aid":"0","scy":"auto",'
      '"net":"ws","host":"vm.example","path":"/vws","tls":"tls"}',
    ),
  );
  final vmess = parseShareLink('vmess://$vmessPayload');
  check(
    'vmess legacy parsed',
    vmess != null && vmess.port == 8443 && vmess.security == SecurityType.tls,
  );

  final trojan = parseShareLink(
    'trojan://pw@203.0.113.5:443?sni=tr.example#T1',
  );
  check('trojan parsed (always TLS)', trojan?.security == SecurityType.tls);

  final ss = parseShareLink(
    'ss://${base64.encode(utf8.encode('aes-256-gcm:s3cret'))}@203.0.113.7:8388#SS',
  );
  check('ss SIP002 parsed', ss?.ssMethod == 'aes-256-gcm');

  final bad = parseShareLink('vless://@:0');
  check('garbage link rejected', bad == null);
  final hyst = parseShareLink('hysteria2://pw@203.0.113.9:443#H');
  check(
    'hysteria2 link parses (auth + TLS + default port)',
    hyst != null &&
        hyst.protocol == ProxyProtocol.hysteria2 &&
        hyst.secret == 'pw' &&
        hyst.security == SecurityType.tls &&
        hyst.port == 443,
  );

  stdout.writeln('selfcheck: subscription body');
  final meta = parseSubscriptionMeta(
    '#profile-title: base64:R2l0SHViIHwgVGFuaXNocSBLYXJuYXdhdA==\n#profile-update-interval: 1\n',
  );
  check('panel meta title decoded', meta.title == 'GitHub | Tanishq Karnawat');
  check('panel meta interval', meta.updateIntervalHours == 1);

  // REALITY credentials must satisfy the hard validation the config builder
  // applies since the 1.14 migration (public_key = 32 bytes of raw base64url,
  // short_id = hex): a junk fixture would make the node drop itself.
  final dupLink = 'vless://u1@203.0.113.10:443?security=reality'
      '&pbk=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8&sid=0123abcd&type=tcp#A';
  final nodes = parseSubscription(
    '#comment\n$dupLink\n$dupLink\nnot a link\nhttps://nope\n',
  );
  check('dedupe + junk skip', nodes.length == 1);

  final b64body = base64.encode(
    utf8.encode('$dupLink\ntrojan://pw@198.51.100.3:443#C'),
  );
  final b64Nodes = parseSubscription(b64body);
  check('base64 whole-body subscription', b64Nodes.length == 2);

  stdout.writeln('selfcheck: sing-box config');
  final cfg = buildSingboxConfig([
    reality!,
    ws!,
    tlsAlpn!,
    vmess!,
  ], selectedTag: outboundTagFor(reality));
  final selector = (cfg['outbounds'] as List).first as Map<String, dynamic>;
  check(
    'selector default = selected node',
    selector['default'] == outboundTagFor(reality),
  );
  check(
    'selector lists all nodes + auto',
    (selector['outbounds'] as List).length == 5,
  );

  final realityOut = ((cfg['outbounds'] as List)
      .map((o) => o as Map<String, dynamic>)
      .firstWhere((o) => o['tag'] == outboundTagFor(reality)));
  final tls = realityOut['tls'] as Map<String, dynamic>;
  check(
    'reality outbound has reality block',
    (tls['reality'] as Map)['enabled'] == true,
  );
  check(
    'utls fingerprint defaults to chrome',
    (tls['utls'] as Map)['fingerprint'] == 'chrome',
  );

  final wsOut = (cfg['outbounds'] as List)
      .map((o) => o as Map<String, dynamic>)
      .firstWhere((o) => o['tag'] == outboundTagFor(ws));
  check('ws transport block', (wsOut['transport'] as Map)['type'] == 'ws');
  check('no tls block on no-tls ws node', wsOut.containsKey('tls') == false);

  final json = buildSingboxConfigJson([reality, ws], selectedTag: null);
  check('pretty JSON round-trips', jsonDecode(json) is Map<String, dynamic>);

  // Duplicate tag handling: 2 nodes named the same -> selector, auto,
  // Same, Same 2, direct = 5 unique tags.
  final a = parseShareLink(
    'vless://00000000-4444-4e99-9a95-666666666666@203.0.113.1:443?security=tls#Same',
  )!;
  final b = parseShareLink(
    'vless://00000000-5555-4e99-9a95-777777777777@203.0.113.2:443?security=tls#Same',
  )!;
  final cfg2 = buildSingboxConfig([a, b]);
  final tags =
      (cfg2['outbounds'] as List).map((o) => (o as Map)['tag']).toSet();
  check('duplicate names made unique (5 tags total)', tags.length == 5);

  stdout.writeln('selfcheck: model round-trip');
  final back = ProxyNode.fromJson(reality.toJson());
  check(
    'ProxyNode json round-trip',
    back.id == reality.id && back.security == SecurityType.reality,
  );

  stdout.writeln('selfcheck: unblocker chains (Hiddify-style)');
  const warpCreds = WarpConfig(
    privateKey: 'cHJpdmF0ZWtleQ==',
    peerPublicKey: WarpConfig.defaultPeerPublicKey,
    addressV4: '172.16.0.2/32',
    addressV6: '2606:4700:110:8f2f::/128',
    reserved: [1, 2, 3],
  );
  final warpCfg = buildSingboxConfig(
    [reality, ws],
    options: const CoreOptions(unblocker: UnblockerMode.warp, warp: warpCreds),
  );
  Map<String, dynamic> byTag(Map<String, dynamic> c, String tag) =>
      (c['outbounds'] as List)
          .map((o) => o as Map<String, dynamic>)
          .firstWhere((o) => o['tag'] == tag);
  final warpOb = (warpCfg['endpoints'] as List).single as Map;
  final warpPeer = (warpOb['peers'] as List).single as Map;
  check('warp endpoint is wireguard', warpOb['type'] == 'wireguard');
  check(
    'warp endpoints',
    warpPeer['address'] == 'engage.cloudflareclient.com' &&
        warpPeer['port'] == 2408,
  );
  check(
    'proxies dial through warp',
    byTag(warpCfg, outboundTagFor(reality))['detour'] == warpTag &&
        byTag(warpCfg, outboundTagFor(ws))['detour'] == warpTag,
  );
  check(
    'warp not selectable in selector',
    !(byTag(warpCfg, selectorTag)['outbounds'] as List).contains(warpTag),
  );
  var threw = false;
  try {
    buildSingboxConfig([
      reality,
    ], options: const CoreOptions(unblocker: UnblockerMode.warp));
  } on ArgumentError {
    threw = true;
  }
  check('warp without credentials rejected', threw);

  final warpOnlyCfg = buildSingboxConfig(
    [reality],
    options: const CoreOptions(
      unblocker: UnblockerMode.warpOnly,
      warp: warpCreds,
    ),
  );
  final woTags =
      (warpOnlyCfg['outbounds'] as List).map((o) => (o as Map)['tag']).toList();
  check(
    'warp-only: selector routes to warp, no proxy outbounds',
    woTags.contains(reality.name) == false &&
        (byTag(warpOnlyCfg, selectorTag)['default'] == warpTag),
  );

  final psiphonCfg = buildSingboxConfig(
    [reality],
    options: const CoreOptions(
      unblocker: UnblockerMode.psiphon,
      psiphonPort: 7070,
    ),
  );
  final pOb = byTag(psiphonCfg, psiphonTag);
  check(
    'psiphon chain: local socks outbound',
    pOb['type'] == 'socks' &&
        pOb['server'] == '127.0.0.1' &&
        pOb['server_port'] == 7070 &&
        byTag(psiphonCfg, outboundTagFor(reality))['detour'] == psiphonTag,
  );

  final dnsOnlyCfg = buildSingboxConfig([
    reality,
  ], options: const CoreOptions(unblocker: UnblockerMode.dnsOnly));
  final doTags =
      (dnsOnlyCfg['outbounds'] as List).map((o) => (o as Map)['tag']).toList();
  final dnsMap = dnsOnlyCfg['dns'] as Map<String, dynamic>;
  // 1.12+ typed DNS servers: the DoH endpoint is {type: https, server:
  // 1.1.1.1}; the legacy {address: url} form is gone (removed in 1.14).
  final dohServers = (dnsMap['servers'] as List)
      .map((s) => s as Map<String, dynamic>)
      .where((s) => s['type'] == 'https' && s['server'] == '1.1.1.1');
  check(
    'dns-only (1.1.1.1): no proxies, selector=direct, DoH present',
    !doTags.contains(reality.name) &&
        doTags.contains('direct') &&
        (byTag(dnsOnlyCfg, selectorTag)['outbounds'] as List).join(',') ==
            'direct' &&
        dohServers.isNotEmpty &&
        dnsMap['final'] == 'proxy-dns',
  );

  stdout.writeln('selfcheck: routing rules');
  final adsCfg = buildSingboxConfig([
    reality,
  ], options: const CoreOptions(blockAds: true, regionBypass: 'ir'));
  final route = adsCfg['route'] as Map<String, dynamic>;
  final ruleTags = ((route['rule_set'] as List)
      .map((r) => (r as Map)['tag'] as String)
      .toSet());
  check(
    'rule sets present (ads + ir geosite/geoip)',
    ruleTags.containsAll([
      'geosite-category-ads-all',
      'geosite-category-ir',
      'geoip-ir',
    ]),
  );
  check(
    'ads reject rule',
    (route['rules'] as List)
        .map((r) => r as Map)
        .any((r) => r['rule_set'] != null && r['action'] == 'reject'),
  );
  check(
    'region bypass rule is direct',
    (route['rules'] as List).map((r) => r as Map).any((r) {
      final rs = r['rule_set'];
      return rs is List && rs.contains('geoip-ir') && r['outbound'] == 'direct';
    }),
  );

  stdout.writeln('selfcheck: protocols, panel imports, speedtest');
  // -- new share-link schemes ----------------------------------------------
  final tuic = parseShareLink(
    'tuic://00000000-6666-4e99-9a95-888888888888:secret-pass@203.0.113.20:8443'
    '?congestion_control=bbr&udp_relay_mode=native&sni=cdn.example.com&alpn=h3#TUIC%20node',
  )!;
  check(
    'tuic link parses (uuid:pass, cc, udp mode, sni)',
    tuic.protocol == ProxyProtocol.tuic &&
        tuic.secret == '00000000-6666-4e99-9a95-888888888888' &&
        tuic.password == 'secret-pass' &&
        tuic.congestionControl == 'bbr' &&
        tuic.udpRelayMode == 'native' &&
        tuic.sni == 'cdn.example.com' &&
        tuic.security == SecurityType.tls,
  );
  final hy2obfs = parseShareLink(
    'hy2://auth-pass@203.0.113.21:8443?obfs=salamander&obfs-password=obfsX'
    '&insecure=1&sni=hy.example.com#H2%20obfs',
  )!;
  check(
    'hysteria2 obfs link parses',
    hy2obfs.protocol == ProxyProtocol.hysteria2 &&
        hy2obfs.secret == 'auth-pass' &&
        hy2obfs.obfsPassword == 'obfsX' &&
        hy2obfs.allowInsecure &&
        hy2obfs.sni == 'hy.example.com',
  );
  final anytls = parseShareLink('anytls://p4ss@203.0.113.22:443?sni=a.com#AT')!;
  check(
    'anytls link parses',
    anytls.protocol == ProxyProtocol.anytls && anytls.secret == 'p4ss',
  );
  final wg = parseShareLink(
    'wireguard://cHJpdmF0ZWtleTEyMzQ=@engage.example.com:51820/'
    '?publickey=cGVlcmtleQ%3D%3D&address=10.7.0.2%2Cfd00::2&reserved=AAED'
    '&mtu=1420#WG%20node',
  )!;
  check(
    'wireguard link parses (keys, addresses, reserved, mtu)',
    wg.protocol == ProxyProtocol.wireguard &&
        wg.secret == 'cHJpdmF0ZWtleTEyMzQ=' &&
        wg.peerPublicKey == 'cGVlcmtleQ==' &&
        wg.localAddresses.join(',') == '10.7.0.2/32,fd00::2/128' &&
        wg.reserved.join(',') == '0,1,3' &&
        wg.mtu == 1420,
  );
  final ssh = parseShareLink(
    'ssh://root:p4ss@203.0.113.23:2222?private_key=KEYPEM#SSH%20node',
  )!;
  check(
    'ssh link parses (user:pass, key)',
    ssh.protocol == ProxyProtocol.ssh &&
        ssh.secret == 'root' &&
        ssh.password == 'p4ss' &&
        ssh.privateKey == 'KEYPEM' &&
        ssh.port == 2222,
  );
  final socks = parseShareLink('socks5://bob:pw@203.0.113.24:1080#S5')!;
  check(
    'socks5 link parses',
    socks.protocol == ProxyProtocol.socks &&
        socks.username == 'bob' &&
        socks.secret == 'pw',
  );

  // -- outbound/endpoint generation for the new protocols -------------------
  final wgCfg = buildSingboxConfig([wg]);
  final wgOut = (wgCfg['endpoints'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((e) => e['tag'] == outboundTagFor(wg));
  final wgPeer = (wgOut['peers'] as List).single as Map<String, dynamic>;
  check(
    'wireguard endpoint emitted',
    wgOut['type'] == 'wireguard' &&
        wgOut['private_key'] == wg.secret &&
        wgPeer['public_key'] == 'cGVlcmtleQ==' &&
        (wgOut['address'] as List).length == 2 &&
        (wgPeer['reserved'] as List).join(',') == '0,1,3' &&
        wgOut['mtu'] == 1420 &&
        wgOut['tls'] == null,
  );
  final hy2Out = byTag(
    buildSingboxConfig([hy2obfs]),
    outboundTagFor(hy2obfs),
  );
  check(
    'hysteria2 outbound with salamander obfs',
    hy2Out['type'] == 'hysteria2' &&
        ((hy2Out['obfs'] as Map)['password'] == 'obfsX'),
  );
  final tuicOut = byTag(buildSingboxConfig([tuic]), outboundTagFor(tuic));
  check(
    'tuic outbound emitted with tls',
    tuicOut['type'] == 'tuic' &&
        tuicOut['uuid'] == '00000000-6666-4e99-9a95-888888888888' &&
        tuicOut['congestion_control'] == 'bbr' &&
        (tuicOut['tls'] as Map)['enabled'] == true,
  );
  final sshOut = byTag(buildSingboxConfig([ssh]), outboundTagFor(ssh));
  check(
    'ssh outbound emitted (user/password, no tls)',
    sshOut['type'] == 'ssh' &&
        sshOut['user'] == 'root' &&
        sshOut['password'] == 'p4ss' &&
        sshOut['tls'] == null,
  );

  // -- clash yaml import -----------------------------------------------------
  const clashBody = '''
port: 7890
proxies:
  - name: "Re VLESS"
    type: vless
    server: 203.0.113.30
    port: 443
    uuid: 00000000-1111-4e99-9a95-444444444444
    flow: xtls-rprx-vision
    tls: true
    servername: yahoo.com
    client-fingerprint: chrome
    reality-opts:
      public-key: PublicKey_Base64url_0123456789abcdefABCDE
      short-id: aabbccdd0011
    network: tcp
  - name: "HY2"
    type: hysteria2
    server: 203.0.113.31
    port: 8443
    password: h2pw
    obfs: salamander
    obfs-password: obfsY
    skip-cert-verify: true
  - name: "WG"
    type: wireguard
    server: 203.0.113.32
    port: 51820
    private-key: cHJpdmF0ZWtleTEyMzQ=
    public-key: cGVlcmtleQ==
    ip: 10.7.0.2
    reserved: [0, 1, 3]
  - name: "UNSUPPORTED http"
    type: http
    server: 203.0.113.33
    port: 8080
''';
  final clashNodes = parseSubscription(clashBody);
  check(
    'clash yaml import (3 usable of 4, reality + obfs + wg)',
    clashNodes.length == 3 &&
        clashNodes[0].protocol == ProxyProtocol.vless &&
        clashNodes[0].security == SecurityType.reality &&
        clashNodes[0].realityPublicKey ==
            'PublicKey_Base64url_0123456789abcdefABCDE' &&
        clashNodes[1].protocol == ProxyProtocol.hysteria2 &&
        clashNodes[1].obfsPassword == 'obfsY' &&
        clashNodes[1].allowInsecure &&
        clashNodes[2].protocol == ProxyProtocol.wireguard &&
        clashNodes[2].reserved.join(',') == '0,1,3',
  );

  // -- sing-box json import ---------------------------------------------------
  final singboxBody = buildSingboxConfigJson([reality, tuic]);
  final roundNodes = parseSubscription(singboxBody);
  check(
    'sing-box json import round-trip (2 proxy outbounds)',
    roundNodes.length == 2 &&
        roundNodes.any((n) => n.protocol == ProxyProtocol.vless) &&
        roundNodes.any((n) => n.protocol == ProxyProtocol.tuic),
  );

  // -- per-node test config ---------------------------------------------------
  final testCfg = buildNodeTestConfig(wg, listenPort: 2183);
  final testEndpoints =
      (testCfg['endpoints'] as List).map((e) => (e as Map)['tag']).toList();
  final tuicTestCfg = buildNodeTestConfig(tuic, listenPort: 2184);
  final tuicTestOuts =
      (tuicTestCfg['outbounds'] as List).map((o) => (o as Map)['tag']).toList();
  check(
    'per-node test config (single inbound+outbound/endpoint, route→node)',
    ((testCfg['inbounds'] as List).first as Map)['listen_port'] == 2183 &&
        testEndpoints.contains(wg.name) &&
        testCfg['route']['final'] == wg.name &&
        tuicTestOuts.contains(tuic.name) &&
        tuicTestCfg['route']['final'] == tuic.name,
  );

  // -- speedtest selection ----------------------------------------------------
  final nFast = ProxyNode(
    id: 'a|1',
    name: 'fast-decent',
    protocol: ProxyProtocol.vless,
    server: '203.0.113.1',
    port: 443,
    secret: '00000000-7777-4e99-9a95-999999999999',
  );
  final nSlowPing = ProxyNode(
    id: 'b|2',
    name: 'slow-reachable',
    protocol: ProxyProtocol.vless,
    server: '203.0.113.2',
    port: 443,
    secret: '00000000-8888-4e99-9a95-aaaaaaaaaaaa',
  );
  final nFastHighPing = ProxyNode(
    id: 'c|3',
    name: 'fast-far',
    protocol: ProxyProtocol.vless,
    server: '203.0.113.3',
    port: 443,
    secret: '00000000-9999-4e99-9a95-bbbbbbbbbbbb',
  );
  final trio = [nFast, nSlowPing, nFastHighPing];
  const pings = {'a|1': 80, 'b|2': 120, 'c|3': 400};
  const speeds = {'a|1': 45.0, 'b|2': 12.0, 'c|3': 90.0};
  check(
    'pickFastest ping mode',
    pickFastestTag(
          nodes: trio,
          mode: AutoSelectionMode.ping,
          pings: pings,
          speeds: speeds,
        ) ==
        'a|1',
  );
  check(
    'pickFastest speed mode ignores ping',
    pickFastestTag(
          nodes: trio,
          mode: AutoSelectionMode.speed,
          pings: pings,
          speeds: speeds,
        ) ==
        'c|3',
  );
  check(
    'pickFastest hybrid: speed among ping-decent half',
    pickFastestTag(
          nodes: trio,
          mode: AutoSelectionMode.hybrid,
          pings: pings,
          speeds: speeds,
        ) ==
        'a|1',
  );
  final orchResults = await const SpeedTestOrchestrator().run(
    nodes: trio,
    pings: const {'a|1': 80},
    backend: const LoopbackSpeedTestBackend(),
    config: const SpeedTestConfig(prefilter: 2, concurrency: 2),
  );
  check(
    'orchestrator: ping-prefilter to top-2, ranked descending',
    orchResults.length == 2 &&
        orchResults[0].mbps >= orchResults[1].mbps &&
        orchResults.any((r) => r.nodeId == 'a|1'),
  );
  // selection drives the emitted config: speed mode pins the measured best.
  final autoCfg = buildSingboxConfig(
    trio,
    selectedTag: null,
    options: const CoreOptions(),
  );
  final selOutbounds =
      (byTag(autoCfg, selectorTag)['outbounds'] as List).join(',');
  check(
    'selector lists nodes + auto group',
    selOutbounds == '${trio.map(outboundTagFor).join(',')},auto',
  );

  stdout.writeln('selfcheck: share-link export');
  final exported = exportShareLink(reality);
  final reimported = exported == null ? null : parseShareLink(exported);
  check(
    'reality export round-trip',
    reimported != null &&
        reimported.realityPublicKey == reality.realityPublicKey &&
        reimported.sni == reality.sni &&
        reimported.flow == reality.flow,
  );
  final ssNode = parseShareLink(
    'ss://${base64.encode(utf8.encode('aes-256-gcm:s3cret'))}@203.0.113.7:8388#SS',
  )!;
  final ssBack = parseShareLink(exportShareLink(ssNode)!);
  check(
    'ss export round-trip',
    ssBack?.ssMethod == 'aes-256-gcm' && ssBack?.secret == 's3cret',
  );

  stdout.writeln('selfcheck: warp registration parsing');
  const cannedWarp = '''
{"id":"00000000-0000-0000-0000-000000000abc","token":"tok_123",
 "config":{"client_id":"AQID",
  "interface":{"addresses":{"v4":"172.16.0.2/32","v6":"2606:4700:110:8f2f::/128"},
               "private_key":"cHJpdmF0ZWtleQ=="},
  "peers":[{"public_key":"bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
            "endpoint":{"host":"engage.cloudflareclient.com","ports":[2408]}}]}}''';
  final acct = parseWarpRegistration(cannedWarp);
  check(
    'warp response parsed',
    acct.config.privateKey == 'cHJpdmF0ZWtleQ==' &&
        acct.config.addressV4 == '172.16.0.2/32' &&
        acct.config.reserved.length == 3 &&
        acct.token == 'tok_123',
  );
  check(
    'warp reserved bytes = client_id',
    acct.config.reserved[0] == 1 && acct.config.reserved[2] == 3,
  );
  var warpThrew = false;
  try {
    parseWarpRegistration('{"config": {"interface": {}}}');
  } on WarpApiException {
    warpThrew = true;
  }
  check('missing private key is a clear error', warpThrew);

  stdout.writeln('selfcheck: clash api client (live dashboard)');
  const clashCanned = '''
{
  "uploadTotal": 5432,
  "downloadTotal": 987654,
  "connections": [
    {"id": "c1", "network": "tcp", "upload": 100, "download": 2048,
     "start": "2026-12-03T09:15:04.999Z",
     "chains": ["Tanishq Karnawat - 0001#0a1b2c3d"],
     "rule": "Final", "rulePayload": "",
     "metadata": {"network": "tcp", "type": "tun", "sourceIP": "172.19.0.1",
       "sourcePort": "41234", "destinationIP": "203.0.113.10",
       "destinationPort": "443", "host": "ads.example.com"}},
    {"id": "", "metadata": {}}
  ]
}
''';
  final clashSnap = ClashConnectionsSnapshot.fromJson(
    jsonDecode(clashCanned) as Map<String, dynamic>,
  );
  check(
    'connections snapshot parses (totals + rows, id-less dropped)',
    clashSnap.uploadTotal == 5432 &&
        clashSnap.downloadTotal == 987654 &&
        clashSnap.connections.length == 1 &&
        clashSnap.connections[0].displayHost == 'ads.example.com' &&
        clashSnap.connections[0].destination == '203.0.113.10:443' &&
        clashSnap.connections[0].chains.length == 1,
  );
  // End-to-end against a real loopback HTTP server: fetch + close actions.
  {
    final server = await HttpServer.bind('127.0.0.1', 0);
    final port = server.port; // invalid to read after close()
    final hit = <String>[];
    server.listen((req) async {
      hit.add('${req.method} ${req.uri.path}');
      final resp = req.response..statusCode = hit.length == 1 ? 200 : 204;
      if (hit.length == 1) resp.write(clashCanned);
      await resp.close();
    });
    final client = ClashApiClient(port: server.port);
    final live = await client.fetchConnections();
    final closedOne = await client.closeConnection('c1');
    final closedAll = await client.closeAllConnections();
    client.dispose();
    await server.close(force: true);
    check(
      'clash client fetch + close actions over HTTP',
      live != null &&
          live.connections.length == 1 &&
          closedOne &&
          closedAll &&
          hit.join('|') ==
              'GET /connections|DELETE /connections/c1'
                  '|DELETE /connections',
    );
    check(
      'dead core answers null/false instead of throwing',
      await ClashApiClient(port: port).fetchConnections() == null,
    );
  }

  stdout.writeln('selfcheck: core failure hints (Home banner)');
  final tunFail = classifyCoreFailure(const [
    'FATAL configure tun interface: Access is denied.',
    'core exited during start (code 1)',
  ]);
  check(
    'tun access denied → adminRequired hint',
    tunFail?.kind == CoreFailureKind.adminRequired,
  );
  check(
    'wintun driver → wintunDriver hint',
    classifyCoreFailure(const [
          'FATAL create interface: The wintun driver is not loaded.',
        ])?.kind ==
        CoreFailureKind.wintunDriver,
  );
  check(
    'non-tun access denied stays unclassified',
    classifyCoreFailure(const ['FATAL write config.json: access is denied']) ==
        null,
  );
  check(
    'tun address already exists → tunConflict hint',
    classifyCoreFailure(const [
          'FATAL start service: start inbound/tun[tun-in]: configure tun '
              'interface: set ipv4 address: The object already exists.',
        ])?.kind ==
        CoreFailureKind.tunConflict,
  );
  check(
    'guard helpers: pid parse + listing match',
    parseCorePid(' 4242\n') == 4242 &&
        parseCorePid('abc') == null &&
        listingShowsSingbox('"sing-box.exe","4242","Console"') &&
        !listingShowsSingbox('"chrome.exe","4242"'),
  );
  check(
    'failure beyond the 30-line tail ignored',
    classifyCoreFailure(<String>[
          'FATAL configure tun interface: Access is denied.',
          for (var i = 0; i < 60; i++) 'noise $i',
        ]) ==
        null,
  );

  stdout.writeln('selfcheck: desktop core readiness (connected bug)');
  // "App doesn't show its connected but somehow its there": the start
  // deadline used to report an error while the core process was still alive
  // and tunneling. Alive past the deadline == config accepted + tunnel up —
  // every startup failure FATAL-exits within a second of spawn.
  check(
    'start deadline: alive core marks connected, never errors',
    startTimeoutAction(
          connected: false,
          status: CoreStatus.connecting,
          processAlive: true,
        ) ==
        StartTimeoutAction.markConnectedByLiveness,
  );
  check(
    'start deadline: dead core still reports the failed start',
    startTimeoutAction(
          connected: false,
          status: CoreStatus.connecting,
          processAlive: false,
        ) ==
        StartTimeoutAction.failStart,
  );
  check(
    'start deadline: settled states are left alone',
    startTimeoutAction(
              connected: true,
              status: CoreStatus.connected,
              processAlive: true,
            ) ==
            StartTimeoutAction.none &&
        startTimeoutAction(
              connected: false,
              status: CoreStatus.error,
              processAlive: false,
            ) ==
            StartTimeoutAction.none,
  );
  check(
    'readiness line detected in every log format',
    isCoreReadyLine('INFO sing-box started (0.00s)') &&
        isCoreReadyLine('+0000 2026-12-03 INFO sing-box started (1.14.7)') &&
        isCoreReadyLine('SING-BOX STARTED') &&
        !isCoreReadyLine('INFO inbound/mixed[mixed-in]: tcp server started') &&
        !isCoreReadyLine('FATAL configure tun interface: Access is denied.'),
  );
  check(
    'orphan sweep: alive-but-unkillable is distinguishable',
    () {
      final result = OrphanCleanup(pid: 7, killed: false, wasAlive: true);
      return result.wasAlive && !result.killed;
    }(),
  );

  if (_failures == 0) {
    stdout.writeln('ALL CHECKS PASSED');
  } else {
    stdout.writeln('$_failures CHECK(S) FAILED');
    exitCode = 1;
  }
}
