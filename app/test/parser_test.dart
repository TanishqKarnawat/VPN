/// Parser tests. Pure data — no plugin channels — so `flutter test` runs
/// them without any native bindings.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:strata/config.dart' show buildSingboxConfigJson;
import 'package:strata/models.dart';
import 'package:strata/parser.dart';

void main() {
  group('share links', () {
    test('vless + REALITY + vision (the primary subscription shape)', () {
      final n = parseShareLink(
        'vless://00000000-1111-4e99-9a95-444444444444@203.0.113.10:443?encryption=none'
        '&flow=xtls-rprx-vision&fp=&pbk=PublicKey_Base64url_0123456789abcdefABCDE&security=reality&sid=aabbccdd0011'
        '&sni=yahoo.com&type=tcp#Tanishq%20Karnawat%20-%200001',
      )!;
      expect(n.protocol, ProxyProtocol.vless);
      expect(n.server, '203.0.113.10');
      expect(n.port, 443);
      expect(n.secret, '00000000-1111-4e99-9a95-444444444444');
      expect(n.flow, 'xtls-rprx-vision');
      expect(n.security, SecurityType.reality);
      expect(n.realityPublicKey, 'PublicKey_Base64url_0123456789abcdefABCDE');
      expect(n.realityShortId, 'aabbccdd0011');
      expect(n.sni, 'yahoo.com');
      expect(n.name, 'Tanishq Karnawat - 0001');
      expect(n.fingerprint, isNull, reason: 'fp= empty must become null');
      expect(n.transport, TransportType.tcp);
    });

    test('vless + ws + no TLS with host header fronting', () {
      final n = parseShareLink(
        'vless://dev-uuid-0001@198.51.100.20:80?path=/dev-ws-path&security=none'
        '&encryption=none&host=cdn.example.org&type=ws#WS%20Node',
      )!;
      expect(n.transport, TransportType.ws);
      expect(n.wsPath, '/dev-ws-path');
      expect(n.wsHostHeader, 'cdn.example.org');
      expect(n.security, SecurityType.none);
      expect(n.port, 80);
    });

    test('vless tls tcp with alpn containing a space', () {
      final n = parseShareLink(
        'vless://00000000-0000-0001-0000-000000000000@198.51.100.7:443?security=tls'
        '&alpn=h2,%20http/1.1&fp=chrome&type=tcp&allowInsecure=0&sni=edge.example#A',
      )!;
      expect(n.alpn, 'h2,http/1.1');
      expect(n.security, SecurityType.tls);
      expect(n.fingerprint, 'chrome');
      expect(n.allowInsecure, isFalse);
    });

    test('vmess base64-json', () {
      final payload = base64.encode(
        utf8.encode(
          '{"v":"2","ps":"VM-WS","add":"198.51.100.9","port":"8443","id":"'
          'uuid-vmess-1","aid":"0","scy":"auto","net":"ws","host":"vm.example",'
          '"path":"/vws","tls":"tls","sni":"vm.example"}',
        ),
      );
      final n = parseShareLink('vmess://$payload')!;
      expect(n.protocol, ProxyProtocol.vmess);
      expect(n.server, '198.51.100.9');
      expect(n.port, 8443);
      expect(n.secret, 'uuid-vmess-1');
      expect(n.transport, TransportType.ws);
      expect(n.wsPath, '/vws');
      expect(n.wsHostHeader, 'vm.example');
      expect(n.security, SecurityType.tls);
      expect(n.name, 'VM-WS');
    });

    test('trojan', () {
      final n = parseShareLink(
        'trojan://pass-word@203.0.113.5:443?sni=tr.example#T1',
      )!;
      expect(n.protocol, ProxyProtocol.trojan);
      expect(n.secret, 'pass-word');
      expect(n.security, SecurityType.tls, reason: 'trojan is always TLS');
      expect(n.sni, 'tr.example');
    });

    test('shadowsocks SIP002 with base64 credential', () {
      final cred = base64.encode(utf8.encode('aes-256-gcm:s3cret'));
      final n = parseShareLink('ss://$cred@203.0.113.7:8388#SS-1')!;
      expect(n.protocol, ProxyProtocol.shadowsocks);
      expect(n.ssMethod, 'aes-256-gcm');
      expect(n.secret, 's3cret');
      expect(n.port, 8388);
    });

    test('shadowsocks legacy whole-body base64', () {
      final body = base64.encode(utf8.encode('rc4-md5:pw@203.0.113.8:9000'));
      final n = parseShareLink('ss://$body#legacy')!;
      expect(n.ssMethod, 'rc4-md5');
      expect(n.secret, 'pw');
      expect(n.server, '203.0.113.8');
    });
  });

  group('subscription bodies', () {
    test('plain list with header comments', () {
      final body = [
        '#profile-title: base64:R2l0SHViIHwgVGFuaXNocSBLYXJuYXdhdA==',
        '#profile-update-interval: 1',
        'vless://u1@203.0.113.10:443?security=reality&pbk=k&sid=s&type=tcp#A',
        'vless://u1@203.0.113.10:443?security=reality&pbk=k&sid=s&type=tcp#A',
        'garbage line',
        'https://example.com/not-a-node',
      ].join('\n');
      final meta = parseSubscriptionMeta(body);
      expect(meta.title, 'GitHub | Tanishq Karnawat');
      expect(meta.updateIntervalHours, 1);
      final nodes = parseSubscription(body);
      expect(nodes.length, 1, reason: 'duplicate collapses, junk skipped');
    });

    test('base64-encoded whole body', () {
      final inner = 'vless://u2@198.51.100.2:443?security=tls&sni=x.example#B\n'
          'trojan://pw@198.51.100.3:443#C';
      final nodes = parseSubscription(base64.encode(utf8.encode(inner)));
      expect(nodes.length, 2);
      expect(nodes[0].name, 'B');
      expect(nodes[1].protocol, ProxyProtocol.trojan);
    });

    test('unknown schemes are skipped, not fatal', () {
      expect(parseSubscription('snell://psk@203.0.113.9:8238#H'), isEmpty);
    });
  });

  group('new protocols (tuic / hysteria2 / anytls / wireguard / ssh / socks)',
      () {
    test('tuic: uuid:password, congestion control, sni, always TLS', () {
      final n = parseShareLink(
        'tuic://uuid-1:secret-pass@203.0.113.20:8443?congestion_control=bbr'
        '&udp_relay_mode=native&sni=cdn.example.com&alpn=h3#TUIC%20node',
      )!;
      expect(n.protocol, ProxyProtocol.tuic);
      expect(n.secret, 'uuid-1');
      expect(n.password, 'secret-pass');
      expect(n.congestionControl, 'bbr');
      expect(n.udpRelayMode, 'native');
      expect(n.sni, 'cdn.example.com');
      expect(n.alpn, 'h3');
      expect(n.security, SecurityType.tls);
      expect(n.name, 'TUIC node');
    });

    test('hysteria2 with salamander obfs and insecure', () {
      final n = parseShareLink(
        'hy2://auth-pass@203.0.113.21:8443?obfs=salamander&obfs-password=obfsX'
        '&insecure=1&sni=hy.example.com#H2',
      )!;
      expect(n.protocol, ProxyProtocol.hysteria2);
      expect(n.secret, 'auth-pass');
      expect(n.obfsPassword, 'obfsX');
      expect(n.allowInsecure, isTrue);
    });

    test('anytls password link', () {
      final n = parseShareLink('anytls://p4ss@203.0.113.22:443?sni=a.com#AT')!;
      expect(n.protocol, ProxyProtocol.anytls);
      expect(n.secret, 'p4ss');
      expect(n.security, SecurityType.tls);
    });

    test('wireguard: keys, repeated addresses, base64 reserved, mtu', () {
      final n = parseShareLink(
        'wireguard://cHJpdmF0ZWtleTEyMzQ=@engage.example.com:51820/'
        '?publickey=cGVlcmtleQ%3D%3D&address=10.7.0.2%2Cfd00::2&reserved=AAED'
        '&mtu=1420#WG%20node',
      )!;
      expect(n.protocol, ProxyProtocol.wireguard);
      expect(n.secret, 'cHJpdmF0ZWtleTEyMzQ=');
      expect(n.peerPublicKey, 'cGVlcmtleQ==');
      expect(n.localAddresses, ['10.7.0.2/32', 'fd00::2/128']);
      expect(n.reserved, [0, 1, 3]);
      expect(n.mtu, 1420);
    });

    test('ssh: user:pass with private key', () {
      final n = parseShareLink(
        'ssh://root:p4ss@203.0.113.23:2222?private_key=KEYPEM#SSH',
      )!;
      expect(n.protocol, ProxyProtocol.ssh);
      expect(n.secret, 'root');
      expect(n.password, 'p4ss');
      expect(n.privateKey, 'KEYPEM');
    });

    test('socks5: username and password split from userinfo', () {
      final n = parseShareLink('socks5://bob:pw@203.0.113.24:1080#S5')!;
      expect(n.protocol, ProxyProtocol.socks);
      expect(n.username, 'bob');
      expect(n.secret, 'pw');
    });

    test('clash yaml profile import (reality, hysteria2, wireguard)', () {
      const body = '''
port: 7890
proxies:
  - name: "Re VLESS"
    type: vless
    server: 203.0.113.30
    port: 443
    uuid: 00000000-1111-4e99-9a95-444444444444
    tls: true
    servername: yahoo.com
    reality-opts:
      public-key: PublicKey_Base64url_0123456789abcdefABCDE
      short-id: aabbccdd0011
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
      final nodes = parseSubscription(body);
      expect(nodes.length, 3);
      expect(nodes[0].security, SecurityType.reality);
      expect(nodes[1].obfsPassword, 'obfsY');
      expect(nodes[1].allowInsecure, isTrue);
      expect(nodes[2].reserved, [0, 1, 3]);
    });

    test('sing-box config json import round-trips proxy outbounds', () {
      final node = parseShareLink(
        'tuic://00000000-0000-0000-0000-000000000001:secret-pass@203.0.113.20:8443?sni=cdn.example.com#T',
      )!;
      final nodes = parseSubscription(buildSingboxConfigJson([node]));
      expect(nodes.length, 1);
      expect(nodes[0].protocol, ProxyProtocol.tuic);
      expect(nodes[0].secret, '00000000-0000-0000-0000-000000000001');
    });

    test('export round-trips for the new schemes', () {
      final cases = <String, ProxyProtocol>{
        'tuic://uuid-1:secret-pass@203.0.113.20:8443?congestion_control=bbr'
                '&udp_relay_mode=native&sni=cdn.example.com&alpn=h3#TUIC%20node':
            ProxyProtocol.tuic,
        'hy2://auth-pass@203.0.113.21:8443?obfs=salamander'
                '&obfs-password=obfsX&insecure=1&sni=hy.example.com#H2':
            ProxyProtocol.hysteria2,
        'anytls://p4ss@203.0.113.22:443?sni=a.com#AT': ProxyProtocol.anytls,
        'ssh://root:p4ss@203.0.113.23:2222?private_key=KEYPEM#SSH':
            ProxyProtocol.ssh,
        'socks5://bob:pw@203.0.113.24:1080#S5': ProxyProtocol.socks,
      };
      for (final entry in cases.entries) {
        final n = parseShareLink(entry.key)!;
        final link = exportShareLink(n);
        expect(link, isNotNull, reason: entry.value.name);
        final reparsed = parseShareLink(link!)!;
        expect(reparsed.protocol, entry.value);
        expect(reparsed.server, n.server);
        expect(reparsed.port, n.port);
        expect(reparsed.secret, n.secret);
      }
    });
  });
}
