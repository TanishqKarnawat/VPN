/// Manual node setup — every protocol field, shown conditionally.
/// Hiddify has "add manually"; this is ours.
library;

import 'package:flutter/material.dart';

import '../models.dart';
import '../parser.dart';
import '../store.dart';
import '../widgets.dart';

class ManualNodeScreen extends StatefulWidget {
  const ManualNodeScreen({super.key});

  @override
  State<ManualNodeScreen> createState() => _ManualNodeScreenState();
}

class _ManualNodeScreenState extends State<ManualNodeScreen> {
  ProxyProtocol _protocol = ProxyProtocol.vless;
  SecurityType _security = SecurityType.none;
  TransportType _transport = TransportType.tcp;
  bool _insecure = false;

  final _name = TextEditingController();
  final _server = TextEditingController();
  final _port = TextEditingController();
  final _secret = TextEditingController();
  final _method = TextEditingController();
  final _alterId = TextEditingController();
  final _vmessSecurity = TextEditingController(text: 'auto');
  final _flow = TextEditingController();
  final _sni = TextEditingController();
  final _fp = TextEditingController();
  final _pbk = TextEditingController();
  final _sid = TextEditingController();
  final _spx = TextEditingController();
  final _path = TextEditingController();
  final _host = TextEditingController();
  final _serviceName = TextEditingController();
  final _alpn = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _congestion = TextEditingController();
  final _obfs = TextEditingController();
  final _peerKey = TextEditingController();
  final _addresses = TextEditingController();
  final _reserved = TextEditingController();
  final _mtu = TextEditingController();
  final _privateKey = TextEditingController();

  bool get _isVless => _protocol == ProxyProtocol.vless;
  bool get _isVmess => _protocol == ProxyProtocol.vmess;
  bool get _isTrojan => _protocol == ProxyProtocol.trojan;
  bool get _isSs => _protocol == ProxyProtocol.shadowsocks;
  bool get _isTuic => _protocol == ProxyProtocol.tuic;
  bool get _isHysteria2 => _protocol == ProxyProtocol.hysteria2;
  bool get _isAnytls => _protocol == ProxyProtocol.anytls;
  bool get _isWireguard => _protocol == ProxyProtocol.wireguard;
  bool get _isSsh => _protocol == ProxyProtocol.ssh;
  bool get _isSocks => _protocol == ProxyProtocol.socks;

  /// The classic TLS/transport family (ws / grpc / reality / utls apply).
  bool get _classicFamily => _isVless || _isVmess || _isTrojan;

  /// Always-TLS, no transport variants (tuic / hysteria2 / anytls).
  bool get _tlsFamily => _isTuic || _isHysteria2 || _isAnytls;

  bool get _hasTls =>
      _classicFamily && _security != SecurityType.none || _tlsFamily;
  bool get _streamed =>
      _classicFamily &&
      (_transport == TransportType.ws ||
          _transport == TransportType.httpupgrade ||
          _transport == TransportType.h2);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Manual setup'),
        actions: [TextButton(onPressed: _save, child: const Text('Save'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const SectionLabel('Protocol'),
          FlatPanel(
            padding: const EdgeInsets.all(8),
            child: ListTile(
              title: const Text('Type'),
              trailing: DropdownButton<ProxyProtocol>(
                value: _protocol,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(
                    value: ProxyProtocol.vless,
                    child: Text('VLESS'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.vmess,
                    child: Text('VMess'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.trojan,
                    child: Text('Trojan'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.shadowsocks,
                    child: Text('Shadowsocks'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.tuic,
                    child: Text('TUIC'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.hysteria2,
                    child: Text('Hysteria2'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.anytls,
                    child: Text('AnyTLS'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.wireguard,
                    child: Text('WireGuard'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.ssh,
                    child: Text('SSH'),
                  ),
                  DropdownMenuItem(
                    value: ProxyProtocol.socks,
                    child: Text('SOCKS5'),
                  ),
                ],
                onChanged: (p) => setState(() {
                  _protocol = p ?? ProxyProtocol.vless;
                  if (!_isVless) {
                    _security = _security == SecurityType.reality
                        ? SecurityType.tls
                        : _security;
                  }
                }),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const SectionLabel('Server'),
          FlatPanel(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                _field(_name, 'Name (optional)'),
                _field(_server, 'Server address', mandatory: true),
                _field(
                  _port,
                  'Port',
                  mandatory: true,
                  keyboard: TextInputType.number,
                ),
                _field(
                    _secret,
                    switch (_protocol) {
                      ProxyProtocol.vless => 'UUID',
                      ProxyProtocol.vmess => 'UUID',
                      ProxyProtocol.tuic => 'UUID',
                      ProxyProtocol.wireguard => 'Private key (base64)',
                      ProxyProtocol.ssh => 'Username',
                      ProxyProtocol.hysteria2 => 'Auth password (optional)',
                      ProxyProtocol.socks => 'Password (optional)',
                      _ => 'Password',
                    },
                    mandatory: _isVless ||
                        _isVmess ||
                        _isTuic ||
                        _isWireguard ||
                        _isSsh ||
                        _isAnytls),
                if (_isSs)
                  _field(_method, 'Method (e.g. aes-256-gcm)', mandatory: true),
                if (_isVmess) ...[
                  _field(
                    _alterId,
                    'alterId (usually 0)',
                    keyboard: TextInputType.number,
                  ),
                  _field(
                    _vmessSecurity,
                    'Encryption (auto / none / aes-128-gcm)',
                  ),
                ],
                if (_isVless) _field(_flow, 'Flow (empty or xtls-rprx-vision)'),
                if (_isTuic) ...[
                  _field(_password, 'TUIC password (optional)'),
                  _field(_congestion, 'Congestion control (cubic / bbr)'),
                ],
                if (_isHysteria2)
                  _field(_obfs, 'obfs password (salamander, optional)'),
                if (_isWireguard) ...[
                  _field(_peerKey, 'Peer public key', mandatory: true),
                  _field(_addresses,
                      'Interface addresses (e.g. 10.7.0.2/32, fd00::2/128)'),
                  _field(_reserved, 'Reserved bytes (e.g. 1,2,3)'),
                  _field(_mtu, 'MTU (optional)',
                      keyboard: TextInputType.number),
                ],
                if (_isSsh) _field(_password, 'Password (optional)'),
                if (_isSsh) _field(_privateKey, 'Private key (PEM, optional)'),
                if (_isSocks) _field(_username, 'Username (optional)'),
              ],
            ),
          ),
          if (_classicFamily) ...[
            const SizedBox(height: 16),
            const SectionLabel('Transport'),
            FlatPanel(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  ListTile(
                    title: const Text('Network'),
                    trailing: DropdownButton<TransportType>(
                      value: _transport,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(
                          value: TransportType.tcp,
                          child: Text('TCP'),
                        ),
                        DropdownMenuItem(
                          value: TransportType.ws,
                          child: Text('WebSocket'),
                        ),
                        DropdownMenuItem(
                          value: TransportType.grpc,
                          child: Text('gRPC'),
                        ),
                        DropdownMenuItem(
                          value: TransportType.httpupgrade,
                          child: Text('HTTPUpgrade'),
                        ),
                        DropdownMenuItem(
                          value: TransportType.h2,
                          child: Text('HTTP/2'),
                        ),
                      ],
                      onChanged: (t) =>
                          setState(() => _transport = t ?? TransportType.tcp),
                    ),
                  ),
                  if (_streamed) ...[
                    _field(
                      _path,
                      _transport == TransportType.h2 ? 'HTTP path' : 'WS path',
                    ),
                    _field(_host, 'Host header (CDN fronting)'),
                  ],
                  if (_transport == TransportType.grpc)
                    _field(_serviceName, 'gRPC serviceName'),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          const SectionLabel('Security'),
          if (_classicFamily)
            FlatPanel(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  ListTile(
                    title: const Text('Security'),
                    trailing: DropdownButton<SecurityType>(
                      value: _security,
                      underline: const SizedBox.shrink(),
                      items: [
                        const DropdownMenuItem(
                          value: SecurityType.none,
                          child: Text('None'),
                        ),
                        const DropdownMenuItem(
                          value: SecurityType.tls,
                          child: Text('TLS'),
                        ),
                        if (_isVless)
                          const DropdownMenuItem(
                            value: SecurityType.reality,
                            child: Text('REALITY'),
                          ),
                      ],
                      onChanged: (s) =>
                          setState(() => _security = s ?? SecurityType.none),
                    ),
                  ),
                  if (_hasTls) ...[
                    _field(_sni, 'SNI / server name'),
                    _field(_fp, 'uTLS fingerprint (chrome, firefox, …)'),
                    _field(_alpn, 'ALPN (comma separated)'),
                    SwitchListTile(
                      title: const Text('Allow insecure'),
                      subtitle: const Text(
                        'Skip certificate verification. Avoid.',
                      ),
                      value: _insecure,
                      onChanged: (v) => setState(() => _insecure = v),
                    ),
                  ],
                  if (_security == SecurityType.reality) ...[
                    _field(_pbk, 'REALITY public key (pbk)', mandatory: true),
                    _field(_sid, 'REALITY short id (sid)'),
                    _field(_spx, 'SpiderX (spx, optional)'),
                  ],
                ],
              ),
            ),
          if (_tlsFamily)
            FlatPanel(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  _field(_sni, 'SNI / server name'),
                  _field(_alpn, 'ALPN (comma separated)'),
                  SwitchListTile(
                    title: const Text('Allow insecure'),
                    subtitle: const Text(
                      'Skip certificate verification. Avoid.',
                    ),
                    value: _insecure,
                    onChanged: (v) => setState(() => _insecure = v),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    bool mandatory = false,
    TextInputType? keyboard,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
          controller: ctrl,
          keyboardType: keyboard,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: mandatory ? null : label,
            hintText: mandatory ? label : null,
          ),
        ),
      );

  Future<void> _save() async {
    final server = _server.text.trim();
    final port = int.tryParse(_port.text.trim());
    final secret = _secret.text.trim();
    if (server.isEmpty || port == null || port <= 0 || port > 65535) {
      _toast('Server and a valid port are required');
      return;
    }
    String? blank(TextEditingController c) {
      final t = c.text.trim();
      return t.isEmpty ? null : t;
    }

    // Per-protocol credential rules — hysteria2 auth and the SOCKS pair are
    // genuinely optional on many servers, the rest are not.
    final needsSecret =
        _isVless || _isVmess || _isTuic || _isWireguard || _isSsh || _isAnytls;
    if (needsSecret && secret.isEmpty) {
      _toast('Credentials are required');
      return;
    }
    if (_isSs && _method.text.trim().isEmpty) {
      _toast('Shadowsocks needs a method');
      return;
    }
    if (_isWireguard && _peerKey.text.trim().isEmpty) {
      _toast('WireGuard needs a peer public key');
      return;
    }
    if (_isSocks && secret.isEmpty && _username.text.trim().isEmpty) {
      _toast('SOCKS5 needs a username or password');
      return;
    }
    if (_classicFamily &&
        _security == SecurityType.reality &&
        _pbk.text.trim().isEmpty) {
      _toast('REALITY needs a public key (pbk)');
      return;
    }

    final id =
        'manual|${_protocol.name}|$server|$port|$secret|${_method.text.trim()}';
    List<String> parseAddresses() => _addresses.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    List<int> parseReserved() => _reserved.text
        .split(',')
        .map((e) => int.tryParse(e.trim()))
        .whereType<int>()
        .toList();
    final node = ProxyNode(
      id: id,
      name: blank(_name) ?? '$server:$port',
      protocol: _protocol,
      server: server,
      port: port,
      secret: secret,
      ssMethod: _isSs ? _method.text.trim() : null,
      alterId: _isVmess ? (int.tryParse(_alterId.text.trim()) ?? 0) : 0,
      vmessSecurity: _isVmess ? (blank(_vmessSecurity) ?? 'auto') : null,
      flow: _isVless ? blank(_flow) : null,
      username: _isSocks ? blank(_username) : null,
      password: _isTuic || _isSsh ? blank(_password) : null,
      privateKey: _isSsh ? blank(_privateKey) : null,
      peerPublicKey: _isWireguard ? _peerKey.text.trim() : null,
      localAddresses: _isWireguard ? parseAddresses() : const [],
      reserved: _isWireguard ? parseReserved() : const [],
      mtu: _isWireguard ? int.tryParse(_mtu.text.trim()) : null,
      congestionControl: _isTuic ? blank(_congestion) : null,
      obfsPassword: _isHysteria2 ? blank(_obfs) : null,
      security: _tlsFamily ? SecurityType.tls : _security,
      sni: _hasTls ? blank(_sni) : null,
      fingerprint: _classicFamily && _hasTls ? blank(_fp) : null,
      realityPublicKey: _security == SecurityType.reality ? blank(_pbk) : null,
      realityShortId: _security == SecurityType.reality ? blank(_sid) : null,
      realitySpiderX: _security == SecurityType.reality ? blank(_spx) : null,
      allowInsecure: _hasTls && _insecure,
      transport: _classicFamily ? _transport : TransportType.tcp,
      wsPath: _streamed ? blank(_path) : null,
      wsHostHeader: _streamed ? blank(_host) : null,
      serviceName: _classicFamily && _transport == TransportType.grpc
          ? blank(_serviceName)
          : null,
      alpn: _hasTls ? blank(_alpn) : null,
    );
    // Everything that touches `context` happens before the await — after it,
    // only captured objects are used (and `mounted` gates the pop).
    final state = AppScope.of(context);
    final navigator = Navigator.of(context);
    await state.addManualNode(node);
    final link = exportShareLink(node);
    if (link != null) state.addLog('info', 'share link: $link');
    if (mounted) navigator.pop();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
