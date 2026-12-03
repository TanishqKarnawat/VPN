/// Orphan-core guard: the pid file written on every spawn lets the next
/// start() reap a sing-box left behind by a crashed/forced-exit run — an
/// orphan keeps the TUN adapter (and the tunnel) alive and makes the next
/// start fail with "The object already exists". The guard must never kill
/// an unrelated process, so the pid is only trusted when the process
/// listing really shows sing-box.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:strata/core_desktop.dart';

void main() {
  group('parseCorePid', () {
    test('plain number', () => expect(parseCorePid('4242'), 4242));
    test('surrounding whitespace/newline', () {
      expect(parseCorePid(' 4242\n'), 4242);
    });
    test('garbage → null', () => expect(parseCorePid('abc'), isNull));
    test('zero/negative rejected', () {
      expect(parseCorePid('0'), isNull);
      expect(parseCorePid('-5'), isNull);
    });
    test('null content → null', () => expect(parseCorePid(null), isNull));
  });

  group('listingShowsSingbox', () {
    test('tasklist CSV hit', () {
      const line = '"sing-box.exe","12345","Console","1","38,012 K"\r\n';
      expect(listingShowsSingbox(line), isTrue);
    });
    test('tasklist no-tasks info', () {
      expect(
        listingShowsSingbox('INFO: No tasks are running which match the '
            'specified criteria.\r\n'),
        isFalse,
      );
    });
    test('unrelated process (reused pid)', () {
      expect(
        listingShowsSingbox('"chrome.exe","12345","Console","1","9,999 K"'),
        isFalse,
      );
    });
    test('ps comm output (unix)', () {
      expect(listingShowsSingbox('/opt/sing-box/sing-box\n'), isTrue);
      expect(listingShowsSingbox('sing_box\n'), isTrue);
    });
  });

  group('killOrphanedCore', () {
    late Directory temp;
    late File pidFile;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('strata_guard_test');
      pidFile = File('${temp.path}/core.pid');
    });

    tearDown(() {
      temp.deleteSync(recursive: true);
    });

    test('live orphan: probe true → killed, guard file removed', () async {
      pidFile.writeAsStringSync('4242');
      final killedPids = <int>[];
      final result = await killOrphanedCore(
        pidFile: pidFile,
        probe: (pid) async => pid == 4242,
        killer: (pid) async {
          killedPids.add(pid);
          return true;
        },
      );
      expect(result.killed, isTrue);
      expect(result.wasAlive, isTrue);
      expect(result.pid, 4242);
      expect(result.note, isNull);
      expect(killedPids, [4242]);
      expect(pidFile.existsSync(), isFalse);
    });

    test('stale pid (process gone): nothing killed, file removed', () async {
      pidFile.writeAsStringSync('4242');
      final result = await killOrphanedCore(
        pidFile: pidFile,
        probe: (_) async => false,
        killer: (_) async => true,
      );
      expect(result.killed, isFalse);
      expect(result.wasAlive, isFalse);
      expect(result.pid, 4242);
      expect(result.note, isNotNull);
      expect(pidFile.existsSync(), isFalse);
    });

    test('pid reused by another process is never killed', () async {
      // The listing probe answers "alive" but it is chrome, not sing-box —
      // the real pidAlive() would return false in this case; this test
      // pins the flow for probe=false (no kill, no exception).
      pidFile.writeAsStringSync('4242');
      final result = await killOrphanedCore(
        pidFile: pidFile,
        probe: (_) async => false,
        killer: (_) async => true,
      );
      expect(result.killed, isFalse);
    });

    test('garbage guard file is cleaned up, no kill', () async {
      pidFile.writeAsStringSync('not-a-pid');
      var probed = false;
      final result = await killOrphanedCore(
        pidFile: pidFile,
        probe: (_) async {
          probed = true;
          return true;
        },
        killer: (_) async => true,
      );
      expect(result.killed, isFalse);
      expect(result.pid, isNull);
      expect(probed, isFalse);
      expect(pidFile.existsSync(), isFalse);
    });

    test('missing guard file is a no-op', () async {
      final result = await killOrphanedCore(
        pidFile: pidFile,
        probe: (_) async => true,
        killer: (_) async => true,
      );
      expect(result.killed, isFalse);
      expect(result.pid, isNull);
      expect(pidFile.existsSync(), isFalse);
    });

    test('killer throwing never propagates', () async {
      pidFile.writeAsStringSync('4242');
      final result = await killOrphanedCore(
        pidFile: pidFile,
        probe: (_) async => true,
        killer: (_) async => throw Exception('access denied'),
      );
      expect(result.killed, isFalse);
      // Alive-but-untouchable: an elevated orphan vs. a non-elevated app.
      // This flag is what makes the next launch failure name the real
      // problem ("a sing-box from an earlier run still holds the TUN")
      // instead of a generic launch error.
      expect(result.wasAlive, isTrue);
      expect(result.note, isNotNull);
      expect(pidFile.existsSync(), isFalse);
    });
  });
}
