/// Readiness signals of the desktop core: which log line means "connected",
/// and what the start timeout may conclude from the state it sees.
///
/// The Windows bug this pins down: the 10s deadline used to report an error
/// while the core process was still alive and tunneling — traffic flowed,
/// the UI said Error ("app doesn't show its connected but somehow its
/// there"). A core that is alive past the deadline IS connected: every
/// startup failure (config, TUN access, driver) FATAL-exits within a second.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:strata/core.dart';
import 'package:strata/core_desktop.dart';

void main() {
  group('isCoreReadyLine', () {
    test('plain started line', () {
      expect(isCoreReadyLine('INFO sing-box started (0.00s)'), isTrue);
    });
    test('timestamped 1.14 format', () {
      expect(
        isCoreReadyLine('+0000 2026-12-03 15:23:12 INFO sing-box started '
            '(1.14.7)'),
        isTrue,
      );
    });
    test('case-insensitive (log format changed before)', () {
      expect(isCoreReadyLine('SING-BOX STARTED'), isTrue);
      expect(isCoreReadyLine('Sing-Box Started (1.8.0)'), isTrue);
    });
    test('unrelated lines never match', () {
      expect(
        isCoreReadyLine(
            'INFO inbound/mixed[mixed-in]: tcp server started at 127.0.0.1:2080'),
        isFalse,
      );
      expect(
        isCoreReadyLine('FATAL configure tun interface: Access is denied.'),
        isFalse,
      );
      expect(isCoreReadyLine(''), isFalse);
    });
  });

  group('startTimeoutAction', () {
    test('already connected → none (deadline must not disturb success)', () {
      expect(
        startTimeoutAction(
          connected: true,
          status: CoreStatus.connected,
          processAlive: true,
        ),
        StartTimeoutAction.none,
      );
    });
    test('status moved past connecting → none (no double transition)', () {
      expect(
        startTimeoutAction(
          connected: false,
          status: CoreStatus.error,
          processAlive: false,
        ),
        StartTimeoutAction.none,
      );
    });
    test('still connecting + process alive → connected by liveness', () {
      // THE regression: alive means tunneling — never an error.
      expect(
        startTimeoutAction(
          connected: false,
          status: CoreStatus.connecting,
          processAlive: true,
        ),
        StartTimeoutAction.markConnectedByLiveness,
      );
    });
    test('still connecting + process gone → failed start', () {
      expect(
        startTimeoutAction(
          connected: false,
          status: CoreStatus.connecting,
          processAlive: false,
        ),
        StartTimeoutAction.failStart,
      );
    });
  });

  group('malformed core output never kills the log stream', () {
    const garbage = <int>[0x49, 0x4E, 0x46, 0x4F, 0xFF, 0x20, 0x6F, 0x6B];

    test('allowMalformed decoder survives invalid bytes', () async {
      final text = await const Utf8Decoder(allowMalformed: true)
          .bind(Stream.value(garbage))
          .join();
      expect(text, contains('INF'));
      expect(text, contains('ok'));
    });

    test('strict decoder would throw on the same bytes (contrast)', () {
      final strict =
          const Utf8Decoder().bind(Stream.value(<int>[0x49, 0xFF])).join();
      expect(strict, throwsA(isA<FormatException>()));
    });
  });
}
