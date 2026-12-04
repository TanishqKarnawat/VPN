/// ClashApiClient tests against a real in-process HTTP server (dart:io works
/// in the flutter_test VM), plus soft-failure behavior when the core is down.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:strata/clash_api.dart';

const _cannedBody = '''
{
  "uploadTotal": 5432,
  "downloadTotal": 987654,
  "connections": [
    {
      "id": "conn-1",
      "network": "tcp",
      "upload": 100,
      "download": 2048,
      "start": "2026-12-03T09:15:04.999Z",
      "chains": ["Tanishq Karnawat - 0001#0a1b2c3d"],
      "rule": "RuleSet/geosite-category-ads-all",
      "rulePayload": "ads.example.com",
      "metadata": {
        "network": "tcp",
        "type": "tun",
        "sourceIP": "172.19.0.1",
        "sourcePort": "41234",
        "destinationIP": "203.0.113.10",
        "destinationPort": "443",
        "host": "ads.example.com"
      }
    },
    {
      "id": "conn-2",
      "network": "udp",
      "upload": 10,
      "download": 500,
      "start": "2026-12-03T09:16:00.000Z",
      "chains": ["warp"],
      "rule": "Final",
      "rulePayload": "",
      "metadata": {
        "network": "udp",
        "type": "mixed",
        "sourceIP": "127.0.0.1",
        "sourcePort": "50000",
        "destinationIP": "198.51.100.7",
        "destinationPort": "53",
        "host": ""
      }
    },
    {
      "id": "",
      "metadata": {}
    }
  ]
}
''';

/// Minimal clash_api stub: records the request line, replays canned bodies.
class _StubCore {
  HttpServer? _server;
  final requests = <String>[];

  Future<int> start({String? connectionsBody, int statusCode = 204}) async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    _server = server;
    server.listen((req) async {
      requests.add('${req.method} ${req.uri.path}');
      final body = switch (req.uri.path) {
        '/connections' => connectionsBody ?? _cannedBody,
        '/proxies/PROXY' => '{"now":"test-node"}',
        _ => '',
      };
      final resp = req.response..statusCode = body.isEmpty ? statusCode : 200;
      if (body.isNotEmpty) resp.write(body);
      await resp.close();
    });
    return server.port;
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }
}

void main() {
  group('ClashConnectionsSnapshot.fromJson', () {
    test('parses totals, rows and drops the id-less entry', () {
      final s = ClashConnectionsSnapshot.fromJson(
        jsonDecode(_cannedBody) as Map<String, dynamic>,
      );
      expect(s.uploadTotal, 5432);
      expect(s.downloadTotal, 987654);
      expect(s.connections, hasLength(2));

      final first = s.connections[0];
      expect(first.id, 'conn-1');
      expect(first.network, 'tcp');
      expect(first.inboundType, 'tun');
      expect(first.source, '172.19.0.1:41234');
      expect(first.destination, '203.0.113.10:443');
      expect(first.host, 'ads.example.com');
      expect(first.displayHost, 'ads.example.com');
      expect(first.upload, 100);
      expect(first.download, 2048);
      expect(first.chains, ['Tanishq Karnawat - 0001#0a1b2c3d']);
      expect(first.rule, 'RuleSet/geosite-category-ads-all');
      expect(first.rulePayload, 'ads.example.com');
      expect(first.start.year, 2026);

      final second = s.connections[1];
      expect(second.network, 'udp');
      expect(second.host, '');
      expect(second.displayHost, '198.51.100.7:53');
      expect(second.rulePayload, '');
    });

    test('missing fields degrade to defaults, not throws', () {
      final s = ClashConnectionsSnapshot.fromJson(const {});
      expect(s.uploadTotal, 0);
      expect(s.connections, isEmpty);
    });
  });

  group('ClashApiClient against a stub core', () {
    late _StubCore core;

    setUp(() => core = _StubCore());
    tearDown(() => core.stop());

    test('fetchConnections parses a live response', () async {
      final port = await core.start();
      final client = ClashApiClient(port: port);
      addTearDown(client.dispose);

      final s = await client.fetchConnections();
      expect(s, isNotNull);
      expect(s!.connections, hasLength(2));
      expect(s.downloadTotal, 987654);
    });

    test('fetchSelectedProxy reads the live selector', () async {
      final port = await core.start();
      final client = ClashApiClient(port: port);
      addTearDown(client.dispose);
      expect(await client.fetchSelectedProxy(), 'test-node');
      expect(core.requests, ['GET /proxies/PROXY']);
    });

    test('closeConnection and closeAll hit the right endpoints', () async {
      final port = await core.start();
      final client = ClashApiClient(port: port);
      addTearDown(client.dispose);

      expect(await client.closeConnection('conn-1'), isTrue);
      expect(await client.closeAllConnections(), isTrue);
      expect(core.requests, [
        'DELETE /connections/conn-1',
        'DELETE /connections',
      ]);
    });

    test('a dead core yields null and false — never throws', () async {
      // Start, grab the port, stop: the port is now guaranteed closed.
      final port = await core.start();
      await core.stop();
      final client = ClashApiClient(port: port);
      addTearDown(client.dispose);

      expect(await client.fetchConnections(), isNull);
      expect(await client.closeConnection('x'), isFalse);
      expect(await client.closeAllConnections(), isFalse);
    });

    test('a non-200 or non-JSON body yields null', () async {
      final port = await core.start(
        connectionsBody: '<html>gateway error</html>',
      );
      final client = ClashApiClient(port: port);
      addTearDown(client.dispose);
      expect(await client.fetchConnections(), isNull);
    });
  });
}
