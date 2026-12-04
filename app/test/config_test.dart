/// Config builder tests: the JSON must match the sing-box 1.14 schema.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:strata/config.dart';
import 'package:strata/models.dart';
import 'package:strata/parser.dart';

// A REALITY public key the builder accepts: 32 bytes of raw base64url (the
// core validates this hard since 1.14 — a short fixture drops the node).
const _realityPublicKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';

ProxyNode _realityNode() => parseShareLink(
      'vless://00000000-0000-0000-0000-000000000001@203.0.113.10:443?encryption=none&flow=xtls-rprx-vision&fp='
      '&pbk=$_realityPublicKey&security=reality&sid=abc&sni=yahoo.com&type=tcp#RE-Node',
    )!;

ProxyNode _wsNode() => parseShareLink(
      'vless://00000000-0000-0000-0000-000000000002@198.51.100.2:80?path=/ws&security=none&host=cdn.example&type=ws#WS-Node',
    )!;

void main() {
  group('nodeToOutbound', () {
    test('reality node: tls + reality + utls default fingerprint', () {
      final ob = nodeToOutbound(_realityNode())!;
      expect(ob['type'], 'vless');
      expect(ob['uuid'], '00000000-0000-0000-0000-000000000001');
      expect(ob['flow'], 'xtls-rprx-vision');
      final tls = ob['tls'] as Map<String, dynamic>;
      expect(tls['server_name'], 'yahoo.com');
      final utls = tls['utls'] as Map<String, dynamic>;
      expect(
        utls['fingerprint'],
        'chrome',
        reason: 'empty fp= must default to chrome for REALITY',
      );
      final reality = tls['reality'] as Map<String, dynamic>;
      expect(reality['enabled'], true);
      expect(reality['public_key'], _realityPublicKey);
      expect(reality['short_id'], 'abc');
      expect(
        ob.containsKey('transport'),
        isFalse,
        reason: 'tcp has no transport block',
      );
    });

    test('ws node: transport block with host header, no tls block', () {
      final ob = nodeToOutbound(_wsNode())!;
      expect(ob.containsKey('tls'), isFalse);
      final tr = ob['transport'] as Map<String, dynamic>;
      expect(tr['type'], 'ws');
      expect(tr['path'], '/ws');
      expect((tr['headers'] as Map<String, dynamic>)['Host'], 'cdn.example');
    });

    test('unusable node returns null', () {
      final n = ProxyNode(
        id: 'x',
        name: 'x',
        protocol: ProxyProtocol.vless,
        server: '',
        port: 0,
        secret: '',
      );
      expect(nodeToOutbound(n), isNull);
    });

    test('malformed vmess uuid drops the node (core validates eagerly)', () {
      final n = ProxyNode(
        id: 'vm',
        name: 'vm',
        protocol: ProxyProtocol.vmess,
        server: '203.0.113.9',
        port: 8443,
        secret: 'not-a-uuid',
      );
      expect(nodeToOutbound(n), isNull);
      // And the same holds for REALITY credentials that cannot decode.
      final r = parseShareLink(
        'vless://u@203.0.113.10:443?security=reality&pbk=short&sid=zz&type=tcp#R',
      )!;
      expect(nodeToOutbound(r), isNull);
    });
  });

  group('buildSingboxConfig', () {
    test('mobile compatibility keeps browser traffic on IPv4 and TCP', () {
      final cfg = buildSingboxConfig(
        [_realityNode()],
        options: const CoreOptions(mobileNetworkCompatibility: true),
      );
      expect((cfg['dns'] as Map)['strategy'], 'ipv4_only');
      final tun = (cfg['inbounds'] as List).first as Map;
      expect(tun['mtu'], 1500);
      final rules = (cfg['route'] as Map)['rules'] as List;
      expect(rules.first, {'network': 'udp', 'port': 443, 'action': 'reject'});
    });

    test('selector, urltest, inbounds and route are present and valid', () {
      final cfg = buildSingboxConfig(
        [_realityNode(), _wsNode()],
        selectedTag: outboundTagFor(_wsNode()),
        options: const CoreOptions(tunEnabled: true, mixedPort: 2080),
      );

      final json = buildSingboxConfigJson([
        _realityNode(),
        _wsNode(),
      ], selectedTag: outboundTagFor(_wsNode()));
      expect(jsonDecode(json), isA<Map<String, dynamic>>());

      final outbounds = cfg['outbounds'] as List<dynamic>;
      final selector = outbounds.first as Map<String, dynamic>;
      expect(selector['type'], 'selector');
      expect(selector['tag'], selectorTag);
      expect(selector['default'], outboundTagFor(_wsNode()));
      expect((selector['outbounds'] as List<dynamic>), contains('auto'));

      final inbounds = cfg['inbounds'] as List<dynamic>;
      expect((inbounds.first as Map<String, dynamic>)['type'], 'tun');
      expect((inbounds.last as Map<String, dynamic>)['listen_port'], 2080);

      final route = cfg['route'] as Map<String, dynamic>;
      expect(route['final'], selectorTag);
      expect(route['auto_detect_interface'], true);

      final log = cfg['log'] as Map<String, dynamic>;
      expect(log['level'], 'info');
    });

    test('colliding names still select the right node (stable tags)', () {
      final a = parseShareLink(
        'vless://00000000-0000-0000-0000-00000000000a@203.0.113.1:443?security=tls#Same',
      )!;
      final b = parseShareLink(
        'vless://00000000-0000-0000-0000-00000000000b@203.0.113.2:443?security=tls#Same',
      )!;
      final cfg = buildSingboxConfig([a, b], selectedTag: outboundTagFor(b));
      final tags =
          (cfg['outbounds'] as List).map((o) => (o as Map)['tag']).toList();
      expect(tags.where((t) => t.toString().startsWith('Same#')), hasLength(2));
      expect(
        tags.toSet().length,
        tags.length,
        reason: 'tags must be unique for sing-box',
      );
      // The M1 fix: selection is per node id, not per colliding name.
      expect(
        ((cfg['outbounds'] as List).first as Map)['default'],
        outboundTagFor(b),
      );
      // And the tags are stable across rebuilds of the same node set.
      expect(
        (buildSingboxConfig([a, b])['outbounds'] as List)
            .map((o) => (o as Map)['tag'])
            .toList(),
        tags,
      );
    });

    test('no pin or a stale pin selects the URLTest group', () {
      final nodes = [_realityNode(), _wsNode()];
      for (final selectedTag in [null, 'stale']) {
        final cfg = buildSingboxConfig(nodes, selectedTag: selectedTag);
        final outbounds = cfg['outbounds'] as List;
        final selector = outbounds.first as Map;
        final auto = outbounds.cast<Map>().singleWhere(
              (outbound) => outbound['tag'] == autoTag,
            );
        expect(selector['default'], autoTag);
        expect(auto['type'], 'urltest');
        expect(auto['outbounds'], nodes.map(outboundTagFor).toList());
      }
    });

    test('tun can be disabled for system-proxy-only setups', () {
      final cfg = buildSingboxConfig([
        _realityNode(),
      ], options: const CoreOptions(tunEnabled: false));
      final inbounds = cfg['inbounds'] as List<dynamic>;
      expect(inbounds.map((i) => (i as Map)['type']), everyElement('mixed'));
    });
  });

  group('new-protocol outbounds (sing-box 1.14 schema)', () {
    ProxyNode parseNode(String link) => parseShareLink(link)!;

    test('wireguard endpoint: keys, address, peer, no tls', () {
      final node = parseNode(
        'wireguard://cHJpdmF0ZWtleTEyMzQ=@engage.example.com:51820/'
        '?publickey=cGVlcmtleQ%3D%3D&address=10.7.0.2%2Cfd00::2&reserved=AAED'
        '&mtu=1420#WG',
      );
      final o = nodeToOutbound(node)!;
      expect(o['type'], 'wireguard');
      expect(o['private_key'], 'cHJpdmF0ZWtleTEyMzQ=');
      expect((o['address'] as List), ['10.7.0.2/32', 'fd00::2/128']);
      final peer = (o['peers'] as List).single as Map;
      expect(peer['public_key'], 'cGVlcmtleQ==');
      expect(peer['reserved'], [0, 1, 3]);
      expect(o['mtu'], 1420);
      expect(o.containsKey('tls'), isFalse);
      final config = buildSingboxConfig([node]);
      expect((config['endpoints'] as List).single['tag'], outboundTagFor(node));
      expect(
          (config['outbounds'] as List).any(
              (outbound) => (outbound as Map)['tag'] == outboundTagFor(node)),
          isFalse);
    });

    test('tuic outbound: uuid/password + congestion + always tls', () {
      final node = parseNode(
        'tuic://00000000-0000-0000-0000-000000000001:secret-pass@203.0.113.20:8443?congestion_control=bbr'
        '&udp_relay_mode=native&sni=cdn.example.com&alpn=h3#T',
      );
      final o = _outboundOf(node);
      expect(o['type'], 'tuic');
      expect(o['uuid'], '00000000-0000-0000-0000-000000000001');
      expect(o['password'], 'secret-pass');
      expect(o['congestion_control'], 'bbr');
      expect(o['udp_relay_mode'], 'native');
      final tls = o['tls'] as Map;
      expect(tls['enabled'], isTrue);
      expect(tls['server_name'], 'cdn.example.com');
      expect((tls['alpn'] as List), ['h3']);
    });

    test('hysteria2 outbound carries salamander obfs', () {
      final node = parseNode(
        'hy2://auth-pass@203.0.113.21:8443?obfs=salamander'
        '&obfs-password=obfsX&insecure=1#H2',
      );
      final o = _outboundOf(node);
      expect(o['type'], 'hysteria2');
      expect(o['password'], 'auth-pass');
      final obfs = o['obfs'] as Map;
      expect(obfs['type'], 'salamander');
      expect(obfs['password'], 'obfsX');
      expect((o['tls'] as Map)['insecure'], isTrue);
    });

    test('ssh outbound: user + password, no tls/transport blocks', () {
      final node = parseNode('ssh://root:p4ss@203.0.113.23:2222#SSH');
      final o = _outboundOf(node);
      expect(o['type'], 'ssh');
      expect(o['user'], 'root');
      expect(o['password'], 'p4ss');
      expect(o.containsKey('tls'), isFalse);
    });

    test('socks outbound: version 5 with credentials', () {
      final node = parseNode('socks5://bob:pw@203.0.113.24:1080#S5');
      final o = _outboundOf(node);
      expect(o['type'], 'socks');
      expect(o['version'], '5');
      expect(o['username'], 'bob');
      expect(o['password'], 'pw');
    });

    test('anytls outbound with tls', () {
      final node = parseNode('anytls://p4ss@203.0.113.22:443?sni=a.com#AT');
      final o = _outboundOf(node);
      expect(o['type'], 'anytls');
      expect(o['password'], 'p4ss');
      expect((o['tls'] as Map)['server_name'], 'a.com');
    });

    test('buildNodeTestConfig: one inbound, node as route final', () {
      final node = parseNode(
        'vless://00000000-0000-0000-0000-000000000001@203.0.113.1:443?security=tls#VN',
      );
      final cfg = buildNodeTestConfig(node, listenPort: 2183);
      final inbounds = cfg['inbounds'] as List;
      expect(((inbounds.first as Map)['listen_port']), 2183);
      expect(cfg['route']['final'], 'VN');
      final tags =
          (cfg['outbounds'] as List).map((o) => (o as Map)['tag']).toList();
      expect(tags, contains('VN'));
    });
  });
}

Map<String, dynamic> _outboundOf(ProxyNode node) {
  final cfg = buildSingboxConfig([node]);
  final outbounds = cfg['outbounds'] as List;
  return outbounds
      .map((o) => o as Map<String, dynamic>)
      .firstWhere((o) => o['tag'] == outboundTagFor(node));
}
