/// Boundary between the Flutter UI and the native proxy core.
///
/// The contract types live in core_contract.dart (pure Dart — re-exported
/// here). Two implementations live here: [NativeProxyCore] (libbox inside the
/// platform VPN service — Android/iOS) and [LoopbackProxyCore] (the demo
/// stand-in). Desktop runs the sing-box binary as a child process
/// (core_desktop.dart), and core_setup.dart's `createCore()` picks the
/// implementation per platform. The channel contract and per-platform build
/// recipes are in docs/PLATFORM_CORE.md; the native sources that implement
/// these channels are in app/native/.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';

import 'core_contract.dart';

export 'core_contract.dart';

/// Native bridge. The platform side owns the actual core and pushes JSON
/// events over the `strata.core/events` EventChannel:
///   {type: 'status', value: 'connected'}
///   {type: 'stats',  up: 123, down: 456, connections: 8, uptime: 64}
///   {type: 'log',    level: 'info', message: '...'}
/// The Kotlin service that implements this is app/native/android/StrataCoreService.kt.
class NativeProxyCore implements ProxyCore {
  static const _method = MethodChannel('strata.core');
  static const _events = EventChannel('strata.core/events');

  final _statusCtrl = StreamController<CoreStatus>.broadcast();
  final _statsCtrl = StreamController<CoreStats>.broadcast();
  final _logCtrl = StreamController<CoreLogLine>.broadcast();
  StreamSubscription? _eventSub;
  CoreStatus _status = CoreStatus.disconnected;

  /// Subscribe at app startup so a reopened UI sees an already-running VPN.
  void observe() => _ensureListening();

  Future<bool> isAlwaysOn() async =>
      await _method.invokeMethod<bool>('isAlwaysOn') ?? false;

  Future<void> openVpnSettings() =>
      _method.invokeMethod<void>('openVpnSettings');

  @override
  CoreStatus get status => _status;

  @override
  Stream<CoreStatus> get statusStream => _statusCtrl.stream;

  @override
  Stream<CoreStats> get statsStream => _statsCtrl.stream;

  @override
  Stream<CoreLogLine> get logStream => _logCtrl.stream;

  void _ensureListening() {
    if (_eventSub != null) return;
    _eventSub = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object e) {
        _logCtrl.add(CoreLogLine(DateTime.now(), 'error', 'event channel: $e'));
      },
    );
  }

  void _onEvent(Object? event) {
    if (event is! Map) return;
    switch (event['type']) {
      case 'status':
        try {
          _setStatus(CoreStatus.values.byName(event['value'] as String));
        } on ArgumentError {
          _logCtrl.add(
            CoreLogLine(
              DateTime.now(),
              'error',
              'unknown status: ${event['value']}',
            ),
          );
        }
      case 'stats':
        _statsCtrl.add(
          CoreStats(
            upBytes: (event['up'] as num?)?.toInt() ?? 0,
            downBytes: (event['down'] as num?)?.toInt() ?? 0,
            connections: (event['connections'] as num?)?.toInt() ?? 0,
            uptime: Duration(seconds: (event['uptime'] as num?)?.toInt() ?? 0),
          ),
        );
      case 'log':
        _logCtrl.add(
          CoreLogLine(
            DateTime.now(),
            (event['level'] ?? 'info').toString(),
            (event['message'] ?? '').toString(),
          ),
        );
    }
  }

  void _setStatus(CoreStatus s) {
    _status = s;
    _statusCtrl.add(s);
  }

  @override
  Future<void> start(String configJson) async {
    _ensureListening();
    _setStatus(CoreStatus.connecting);
    try {
      await _method.invokeMethod<void>('start', {'config': configJson});
    } on MissingPluginException {
      // The native side is not in this build (flutter create ran, but the
      // app/native/ sources were not wired up yet). Say exactly that instead
      // of failing opaque.
      _setStatus(CoreStatus.error);
      _logCtrl.add(
        CoreLogLine(
          DateTime.now(),
          'error',
          'native core bridge not wired into this build — copy app/native/ '
              'into the platform runners (docs/PLATFORM_CORE.md); demo core: '
              '--dart-define=STRATA_CORE=loopback',
        ),
      );
    } on PlatformException catch (e) {
      _setStatus(CoreStatus.error);
      _logCtrl.add(
        CoreLogLine(DateTime.now(), 'error', 'core start failed: ${e.message}'),
      );
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    if (_status == CoreStatus.disconnected) return;
    _setStatus(CoreStatus.disconnecting);
    try {
      await _method.invokeMethod<void>('stop');
    } on PlatformException catch (e) {
      if (e.code == 'always-on') {
        _setStatus(CoreStatus.connected);
        _logCtrl.add(CoreLogLine(DateTime.now(), 'warn', e.message ?? e.code));
        return;
      }
      _setStatus(CoreStatus.error);
      _logCtrl.add(
        CoreLogLine(DateTime.now(), 'error', 'core stop failed: ${e.message}'),
      );
      rethrow;
    }
    // The platform side confirms with a 'status' event; belt and braces:
    if (_status != CoreStatus.disconnected) _setStatus(CoreStatus.disconnected);
  }
}

/// Development stand-in: no real traffic, but the full state machine and a
/// plausible stats stream, so every screen renders with live-feeling data.
/// Select it explicitly with `--dart-define=STRATA_CORE=loopback` (see
/// core_setup.dart).
class LoopbackProxyCore implements ProxyCore {
  final _statusCtrl = StreamController<CoreStatus>.broadcast();
  final _statsCtrl = StreamController<CoreStats>.broadcast();
  final _logCtrl = StreamController<CoreLogLine>.broadcast();
  Timer? _ticker;
  final _random = Random();
  CoreStatus _status = CoreStatus.disconnected;
  int _up = 0, _down = 0, _conns = 0;
  DateTime _startedAt = DateTime.now();

  @override
  CoreStatus get status => _status;

  @override
  Stream<CoreStatus> get statusStream => _statusCtrl.stream;

  @override
  Stream<CoreStats> get statsStream => _statsCtrl.stream;

  @override
  Stream<CoreLogLine> get logStream => _logCtrl.stream;

  @override
  Future<void> start(String configJson) async {
    if (_status != CoreStatus.disconnected) return;
    _setStatus(CoreStatus.connecting);
    _logCtrl.add(
      CoreLogLine(
        DateTime.now(),
        'info',
        'loopback core: config accepted (${configJson.length} bytes)',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 900));
    _startedAt = DateTime.now();
    _setStatus(CoreStatus.connected);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      _up += _random.nextInt(90000);
      _down += _random.nextInt(700000);
      _conns = 8 + _random.nextInt(40);
      _statsCtrl.add(
        CoreStats(
          upBytes: _up,
          downBytes: _down,
          connections: _conns,
          uptime: DateTime.now().difference(_startedAt),
        ),
      );
    });
  }

  @override
  Future<void> stop() async {
    if (_status == CoreStatus.disconnected) return;
    _setStatus(CoreStatus.disconnecting);
    _ticker?.cancel();
    _ticker = null;
    _up = 0;
    _down = 0;
    _conns = 0;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    _setStatus(CoreStatus.disconnected);
  }

  void _setStatus(CoreStatus s) {
    _status = s;
    _statusCtrl.add(s);
  }
}

/// Single place to swap the core implementation per platform moved to
/// core_setup.dart (createCore), which imports both this file and
/// core_desktop.dart.
