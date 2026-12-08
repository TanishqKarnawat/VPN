/// Tests for the feature additions: unblocker chains (WARP / Warp-only /
/// Psiphon), routing rules, WARP registration parsing and share-link export.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:strata/config.dart';
import 'package:strata/models.dart';
import 'package:strata/parser.dart';
import 'package:strata/speedtest.dart';
import 'package:strata/store.dart';
import 'package:strata/warp.dart';

// A REALITY public key the builder accepts: 32 bytes of raw base64url (see
// config_test.dart).
const _realityPublicKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';

ProxyNode _realityNode() => parseShareLink(
      'vless://00000000-0000-0000-0000-000000000001@203.0.113.10:443?encryption=none&flow=xtls-rprx-vision&fp='
      '&pbk=$_realityPublicKey&security=reality&sid=abc&sni=yahoo.com&type=tcp#RE-Node',
    )!;

ProxyNode _wsNode() => parseShareLink(
      'vless://00000000-0000-0000-0000-000000000002@198.51.100.2:80?path=/ws&security=none&host=cdn.example&type=ws#WS-Node',
    )!;

const _warpCreds = WarpConfig(
  privateKey: 'test-private-key-base64==',
  peerPublicKey: WarpConfig.defaultPeerPublicKey,
  addressV4: '172.16.0.2/32',
  addressV6: '2606:4700:110:8f2f::/128',
  reserved: [1, 2, 3],
);

void _verifyAppRouting() {
  test('Android app routing emits one package list and survives settings save',
      () {
    final only = buildSingboxConfig(
      [_realityNode()],
      options: const CoreOptions(
        appRoutingMode: AppRoutingMode.onlySelected,
        appPackages: ['com.example.browser'],
      ),
    );
    final tunOnly = (only['inbounds'] as List).first as Map;
    expect(tunOnly['include_package'], ['com.example.browser']);
    expect(tunOnly.containsKey('exclude_package'), isFalse);

    final bypass = buildSingboxConfig(
      [_realityNode()],
      options: const CoreOptions(
        appRoutingMode: AppRoutingMode.bypassSelected,
        appPackages: ['com.example.browser'],
      ),
    );
    final tunBypass = (bypass['inbounds'] as List).first as Map;
    expect(tunBypass['exclude_package'], ['com.example.browser']);
    expect(tunBypass.containsKey('include_package'), isFalse);

    final settings = AppSettings.fromJson(const AppSettings(
      appRoutingMode: AppRoutingMode.bypassSelected,
      appPackages: ['com.example.browser'],
    ).toJson());
    expect(settings.appRoutingMode, AppRoutingMode.bypassSelected);
    expect(settings.appPackages, ['com.example.browser']);
  });
}

Map<String, dynamic> _outboundByTag(Map<String, dynamic> cfg, String tag) =>
    (cfg['outbounds'] as List)
        .map((o) => o as Map<String, dynamic>)
        .firstWhere((o) => o['tag'] == tag);

void main() {
  _verifyAppRouting();
  group('unblocker chains', () {
    test('warp chain: every proxy dials through the wireguard outbound', () {
      final cfg = buildSingboxConfig(
        [_realityNode(), _wsNode()],
        options: const CoreOptions(
          unblocker: UnblockerMode.warp,
          warp: _warpCreds,
        ),
      );
      final warp = (cfg['endpoints'] as List).single as Map;
      expect(warp['type'], 'wireguard');
      expect((warp['peers'] as List).single['address'],
          WarpConfig.defaultEndpointHost);
      expect(warp['private_key'], 'test-private-key-base64==');
      expect((warp['peers'] as List).single['reserved'], [1, 2, 3]);
      expect(warp['address'], [
        '172.16.0.2/32',
        '2606:4700:110:8f2f::/128',
      ]);

      // Chain: node outbounds get detour=warp; warp itself has none.
      expect(
        _outboundByTag(cfg, outboundTagFor(_realityNode()))['detour'],
        warpTag,
      );
      expect(
        _outboundByTag(cfg, outboundTagFor(_wsNode()))['detour'],
        warpTag,
      );
      expect(warp.containsKey('detour'), isFalse);
      // warp is a transport, not a selectable destination.
      final selector = _outboundByTag(cfg, selectorTag);
      expect((selector['outbounds'] as List), isNot(contains(warpTag)));
    });

    test('warp chain without credentials is a clear error', () {
      expect(
        () => buildSingboxConfig([
          _realityNode(),
        ], options: const CoreOptions(unblocker: UnblockerMode.warp)),
        throwsArgumentError,
      );
    });

    test(
      'warp only: no proxy outbounds, no urltest, selector routes to warp',
      () {
        final cfg = buildSingboxConfig(
          [_realityNode()],
          options: const CoreOptions(
            unblocker: UnblockerMode.warpOnly,
            warp: _warpCreds,
          ),
        );
        final tags = (cfg['outbounds'] as List).map((o) => (o as Map)['tag']);
        expect(tags, isNot(contains('RE-Node')));
        expect(tags, isNot(contains('auto')));
        final selector = _outboundByTag(cfg, selectorTag);
        expect(selector['outbounds'], [warpTag]);
        expect(selector['default'], warpTag);
        expect((cfg['endpoints'] as List).single['tag'], warpTag);
      },
    );

    test('psiphon chain: socks outbound on loopback, detoured proxies', () {
      final cfg = buildSingboxConfig(
        [_realityNode()],
        options: const CoreOptions(
          unblocker: UnblockerMode.psiphon,
          psiphonPort: 7070,
        ),
      );
      final psiphon = _outboundByTag(cfg, psiphonTag);
      expect(psiphon['type'], 'socks');
      expect(psiphon['server'], '127.0.0.1');
      expect(psiphon['server_port'], 7070);
      expect(psiphon['version'], '5');
      expect(
        _outboundByTag(cfg, outboundTagFor(_realityNode()))['detour'],
        psiphonTag,
      );
    });
  });

  group('dns only mode (1.1.1.1 app style)', () {
    test('no proxies, direct selector, DoH 1.1.1.1', () {
      final cfg = buildSingboxConfig([
        _realityNode(),
      ], options: const CoreOptions(unblocker: UnblockerMode.dnsOnly));
      final tags = (cfg['outbounds'] as List).map((o) => (o as Map)['tag']);
      expect(
        tags,
        isNot(contains('RE-Node')),
        reason: 'proxy outbounds omitted',
      );
      expect(tags, isNot(contains('auto')));
      final selector = _outboundByTag(cfg, selectorTag);
      expect(selector['outbounds'], ['direct']);
      expect(selector['default'], 'direct');

      final dns = cfg['dns'] as Map;
      expect(dns['final'], 'proxy-dns');
      // 1.12+ typed DNS servers: {type: https, server: 1.1.1.1}.
      final servers = (dns['servers'] as List).map((s) => s as Map);
      expect(
        servers.any((s) => s['type'] == 'https' && s['server'] == '1.1.1.1'),
        isTrue,
        reason: 'Cloudflare DoH endpoint',
      );
      expect((cfg['route'] as Map)['final'], selectorTag);
    });

    test('hijack-dns rule intercepts plain DNS through the TUN', () {
      final cfg = buildSingboxConfig(
        [],
        options: const CoreOptions(unblocker: UnblockerMode.dnsOnly),
      );
      final rules = ((cfg['route'] as Map)['rules'] as List).map(
        (r) => r as Map,
      );
      expect(
        rules.any((r) => r['protocol'] == 'dns' && r['action'] == 'hijack-dns'),
        isTrue,
      );
    });

    test('ad blocking still applies in dns only', () {
      final cfg = buildSingboxConfig(
        [_realityNode()],
        options: const CoreOptions(
          unblocker: UnblockerMode.dnsOnly,
          blockAds: true,
        ),
      );
      final rules = ((cfg['route'] as Map)['rules'] as List).map(
        (r) => r as Map,
      );
      expect(rules.any((r) => r['action'] == 'reject'), isTrue);
    });
  });

  group('routing rules', () {
    test('default: no rule sets', () {
      final cfg = buildSingboxConfig([_realityNode()]);
      expect((cfg['route'] as Map).containsKey('rule_set'), isFalse);
    });

    test('block ads adds a reject rule backed by a remote rule set', () {
      final cfg = buildSingboxConfig([
        _realityNode(),
      ], options: const CoreOptions(blockAds: true));
      final route = cfg['route'] as Map;
      final ruleSet = (route['rule_set'] as List).map((r) => (r as Map)['tag']);
      expect(ruleSet, contains('geosite-category-ads-all'));
      final rules = (route['rules'] as List).map((r) => r as Map);
      expect(
        rules.any((r) => r['rule_set'] != null && r['action'] == 'reject'),
        isTrue,
      );
    });

    test('region bypass routes that region directly', () {
      final cfg = buildSingboxConfig([
        _realityNode(),
      ], options: const CoreOptions(regionBypass: 'ir'));
      final route = cfg['route'] as Map;
      final tags = (route['rule_set'] as List).map((r) => (r as Map)['tag']);
      expect(tags, containsAll(['geosite-category-ir', 'geoip-ir']));
      final rules = (route['rules'] as List).map((r) => r as Map);
      expect(
        rules.any((r) {
          final rs = r['rule_set'];
          return rs is List &&
              rs.contains('geoip-ir') &&
              r['outbound'] == 'direct';
        }),
        isTrue,
      );
    });
  });

  group('share-link export round-trip', () {
    test('vless reality keeps every security field', () {
      final n = _realityNode();
      final back = parseShareLink(exportShareLink(n)!)!;
      expect(back.server, n.server);
      expect(back.port, n.port);
      expect(back.secret, n.secret);
      expect(back.flow, n.flow);
      expect(back.security, SecurityType.reality);
      expect(back.realityPublicKey, n.realityPublicKey);
      expect(back.realityShortId, n.realityShortId);
      expect(back.sni, n.sni);
    });

    test('ws no-tls node keeps transport + host header', () {
      final n = _wsNode();
      final back = parseShareLink(exportShareLink(n)!)!;
      expect(back.transport, TransportType.ws);
      expect(back.wsPath, '/ws');
      expect(back.wsHostHeader, 'cdn.example');
      expect(back.security, SecurityType.none);
    });

    test('shadowsocks and trojan round-trip', () {
      final ss = parseShareLink(
        'ss://${base64.encode(utf8.encode('aes-256-gcm:pw'))}@203.0.113.7:8388#SS',
      )!;
      final ssBack = parseShareLink(exportShareLink(ss)!)!;
      expect(ssBack.ssMethod, 'aes-256-gcm');
      expect(ssBack.secret, 'pw');

      final tr = parseShareLink(
        'trojan://p%40ss@203.0.113.5:443?sni=tr.example#T1',
      )!;
      final trBack = parseShareLink(exportShareLink(tr)!)!;
      expect(
        trBack.secret,
        'p@ss',
        reason: 'password with special chars must survive',
      );
      expect(trBack.sni, 'tr.example');
      expect(trBack.security, SecurityType.tls);
    });

    test('vmess legacy round-trip', () {
      final payload = base64.encode(
        utf8.encode(
          '{"v":"2","ps":"VM","add":"198.51.100.9","port":"8443","id":"vm-id",'
          '"aid":"0","scy":"auto","net":"ws","host":"vm.example","path":"/vws","tls":"tls"}',
        ),
      );
      final n = parseShareLink('vmess://$payload')!;
      final back = parseShareLink(exportShareLink(n)!)!;
      expect(back.server, '198.51.100.9');
      expect(back.port, 8443);
      expect(back.secret, 'vm-id');
      expect(back.transport, TransportType.ws);
      expect(back.wsPath, '/vws');
      expect(back.wsHostHeader, 'vm.example');
      expect(back.security, SecurityType.tls);
    });

    test('broken node exports nothing', () {
      final n = ProxyNode(
        id: 'x',
        name: 'x',
        protocol: ProxyProtocol.vless,
        server: '',
        port: 0,
        secret: '',
      );
      expect(exportShareLink(n), isNull);
    });
  });

  group('warp registration parsing', () {
    const canned = '''
{
  "id": "00000000-0000-0000-0000-000000000abc",
  "token": "tok_123",
  "config": {
    "client_id": "AQID",
    "interface": {
      "addresses": {"v4": "172.16.0.2/32", "v6": "2606:4700:110:8f2f::/128"},
      "private_key": "cHJpdmF0ZWtleQ=="
    },
    "peers": [
      {"public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
       "endpoint": {"host": "engage.cloudflareclient.com", "ports": [2408]}}
    ]
  }
}
''';
    test('full response parsed into credentials', () {
      final acct = parseWarpRegistration(canned);
      expect(acct.id, '00000000-0000-0000-0000-000000000abc');
      expect(acct.token, 'tok_123');
      expect(acct.config.privateKey, 'cHJpdmF0ZWtleQ==');
      expect(acct.config.addressV4, '172.16.0.2/32');
      expect(acct.config.addressV6, '2606:4700:110:8f2f::/128');
      expect(
          acct.config.reserved,
          [
            1,
            2,
            3,
          ],
          reason: 'client_id AQID -> bytes 1,2,3');
      expect(acct.config.peerPublicKey, WarpConfig.defaultPeerPublicKey);
    });

    test('missing peer falls back to the well-known key', () {
      // Rename the peers key so the config block has no peers at all.
      final body = canned.replaceFirst('"peers": [', '"peers_x": [');
      final acct = parseWarpRegistration(body);
      expect(acct.config.peerPublicKey, WarpConfig.defaultPeerPublicKey);
      expect(acct.config.reserved, [1, 2, 3]);
    });

    test('current registration keeps the client key and adds CIDR prefixes',
        () {
      final body = canned
          .replaceFirst('172.16.0.2/32', '172.16.0.2')
          .replaceFirst('2606:4700:110:8f2f::/128', '2606:4700:110:8f2f::')
          .replaceFirst('"private_key": "cHJpdmF0ZWtleQ=="', '"key": "public"');
      final account = parseWarpRegistration(body, privateKey: 'local-secret');
      expect(account.config.privateKey, 'local-secret');
      expect(account.config.addresses,
          ['172.16.0.2/32', '2606:4700:110:8f2f::/128']);
    });

    test('non-json and missing private key are clear errors', () {
      expect(
        () => parseWarpRegistration('not json'),
        throwsA(isA<WarpApiException>()),
      );
      expect(
        () => parseWarpRegistration('{"config": {"interface": {}}}'),
        throwsA(isA<WarpApiException>()),
      );
    });
  });

  group('speedtest + auto selection (the select-by-speed feature)', () {
    final fast = ProxyNode(
      id: 'a|1',
      name: 'fast-decent',
      protocol: ProxyProtocol.vless,
      server: '203.0.113.1',
      port: 443,
      secret: 'u1',
    );
    final slowPing = ProxyNode(
      id: 'b|2',
      name: 'slow-reachable',
      protocol: ProxyProtocol.vless,
      server: '203.0.113.2',
      port: 443,
      secret: 'u2',
    );
    final fastHighPing = ProxyNode(
      id: 'c|3',
      name: 'fast-far',
      protocol: ProxyProtocol.vless,
      server: '203.0.113.3',
      port: 443,
      secret: 'u3',
    );
    final trio = [fast, slowPing, fastHighPing];
    const pings = {'a|1': 80, 'b|2': 120, 'c|3': 400};
    const speeds = {'a|1': 45.0, 'b|2': 12.0, 'c|3': 90.0};

    test('pickFastestTag: ping mode picks lowest latency', () {
      expect(
        pickFastestTag(
          nodes: trio,
          mode: AutoSelectionMode.ping,
          pings: pings,
          speeds: speeds,
        ),
        'a|1',
      );
    });

    test('pickFastestTag: speed mode ignores latency entirely', () {
      expect(
        pickFastestTag(
          nodes: trio,
          mode: AutoSelectionMode.speed,
          pings: pings,
          speeds: speeds,
        ),
        'c|3',
        reason: '90 Mb/s beats 45 despite 400 ms ping',
      );
    });

    test('pickFastestTag: hybrid prefers speed among the ping-decent half', () {
      expect(
        pickFastestTag(
          nodes: trio,
          mode: AutoSelectionMode.hybrid,
          pings: pings,
          speeds: speeds,
        ),
        'a|1',
        reason: 'fast-far is excluded by the ping filter, '
            'fast-decent (45) beats slow-reachable (12)',
      );
    });

    test('pickFastestTag returns null without usable data', () {
      expect(
        pickFastestTag(
          nodes: trio,
          mode: AutoSelectionMode.speed,
          pings: const {},
          speeds: const {},
        ),
        isNull,
      );
    });

    test('orchestrator: ping prefilter caps the download stage', () async {
      final results = await const SpeedTestOrchestrator().run(
        nodes: trio,
        pings: const {'a|1': 80},
        backend: const LoopbackSpeedTestBackend(),
        config: const SpeedTestConfig(prefilter: 2, concurrency: 2),
      );
      expect(results, hasLength(2));
      expect(results[0].mbps, greaterThanOrEqualTo(results[1].mbps));
      expect(results.map((r) => r.nodeId), contains('a|1'));
    });

    test('loopback backend is deterministic per node id', () async {
      const backend = LoopbackSpeedTestBackend();
      final cfg = const SpeedTestConfig();
      final first = await backend.measure(fast, cfg, cfg.listenPortBase);
      final again = await backend.measure(fast, cfg, cfg.listenPortBase);
      expect(first, again);
      expect(first, greaterThan(0));
    });

    test('defaultSpeedTestUrls keeps Cloudflare primary plus fallback', () {
      expect(defaultSpeedTestUrls.first, defaultSpeedTestUrl);
      expect(defaultSpeedTestUrls.length, greaterThanOrEqualTo(2));
    });
  });

  test('WarpConfig.addresses omits empty IPv4/IPv6 fields cleanly', () {
    const v4Only = WarpConfig(
      privateKey: 'k',
      peerPublicKey: WarpConfig.defaultPeerPublicKey,
      addressV4: '172.16.0.2',
      addressV6: '',
    );
    expect(v4Only.addresses, ['172.16.0.2/32']);
    final cfg = buildSingboxConfig(
      const [],
      options: const CoreOptions(
        unblocker: UnblockerMode.warpOnly,
        warp: v4Only,
      ),
    );
    expect((cfg['endpoints'] as List).single['address'], ['172.16.0.2/32']);
  });
}
