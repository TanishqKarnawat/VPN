/// Core failure classifier: raw sing-box output must map onto the banner
/// Strata shows on Home (title + concrete fix), or nothing at all — a wrong
/// hint is worse than no hint.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:strata/core_failure.dart';

void main() {
  group('classifyCoreFailure', () {
    test('tun access denied → adminRequired', () {
      final f = classifyCoreFailure(const [
        'INFO inbound/tun: tun-in started',
        'FATAL configure tun interface: Access is denied.',
        'core exited during start (code 1)',
      ]);
      expect(f?.kind, CoreFailureKind.adminRequired);
      expect(f?.title, contains('Administrator'));
      expect(f?.hint, contains('TUN mode'));
    });

    test('tun detection is case-insensitive', () {
      final f = classifyCoreFailure(
        const ['FATAL CONFIGURE TUN INTERFACE: ACCESS IS DENIED.'],
      );
      expect(f?.kind, CoreFailureKind.adminRequired);
    });

    test('unix tun operation not permitted / permission denied → adminRequired',
        () {
      final f1 = classifyCoreFailure(
        const ['FATAL configure tun interface: operation not permitted'],
      );
      final f2 = classifyCoreFailure(
        const ['FATAL inbound/tun[tun-in]: permission denied'],
      );
      expect(f1?.kind, CoreFailureKind.adminRequired);
      expect(f2?.kind, CoreFailureKind.adminRequired);
    });

    test('tun address already exists → tunConflict', () {
      final f = classifyCoreFailure(const [
        'INFO inbound/tun[tun-in]: started',
        'FATAL start service: start inbound/tun[tun-in]: configure tun '
            'interface: set ipv4 address: The object already exists.',
        'core exited during start (code 1)',
      ]);
      expect(f?.kind, CoreFailureKind.tunConflict);
      expect(f?.title, contains('already in use'));
      expect(f?.hint, contains('sing-box.exe'));
    });

    test('wintun driver missing → wintunDriver', () {
      final f = classifyCoreFailure(const [
        'FATAL create interface: The wintun driver is not loaded.',
      ]);
      expect(f?.kind, CoreFailureKind.wintunDriver);
    });

    test('wintun.dll not found → wintunDriver', () {
      final f = classifyCoreFailure(
        const ['FATAL Failed to load wintun.dll for the TUN adapter.'],
      );
      expect(f?.kind, CoreFailureKind.wintunDriver);
    });

    test('decode config failure → configInvalid', () {
      final f = classifyCoreFailure(const [
        'FATAL decode config at config.json: json: cannot unmarshal number '
            'into Go struct field inbounds.listen_port of type string',
      ]);
      expect(f?.kind, CoreFailureKind.configInvalid);
    });

    test('no usable outbounds → noOutbound', () {
      final f = classifyCoreFailure(const [
        'config: no usable outbounds (ArgumentError)',
      ]);
      expect(f?.kind, CoreFailureKind.noOutbound);
    });

    test('unrelated chatter → null (no hint is better than a wrong one)', () {
      expect(
        classifyCoreFailure(
          const ['INFO router: started', 'WARN dns: slow upstream'],
        ),
        isNull,
      );
      expect(classifyCoreFailure(const <String>[]), isNull);
    });

    test('"access is denied" without tun stays unclassified', () {
      // E.g. a file-lock error — different fix, must not claim admin rights.
      expect(
        classifyCoreFailure(
            const ['FATAL write config.json: access is denied']),
        isNull,
      );
    });

    test('signatures beyond the tail are ignored', () {
      final noise = [for (var i = 0; i < 60; i++) 'noise $i'];
      // Signature at the very top, 60 newer lines after it → outside tail.
      expect(
        classifyCoreFailure(
          ['FATAL configure tun interface: Access is denied.', ...noise],
        ),
        isNull,
      );
      // Signature inside the tail → still found.
      final hit = classifyCoreFailure(
        [...noise, 'FATAL configure tun interface: Access is denied.'],
      );
      expect(hit?.kind, CoreFailureKind.adminRequired);
    });

    test('CoreFailure equality + hashCode', () {
      const a = CoreFailure(
        CoreFailureKind.adminRequired,
        't',
        'h',
      );
      const b = CoreFailure(
        CoreFailureKind.adminRequired,
        't',
        'h',
      );
      expect(a, equals(b));
      expect(a.hashCode, b.hashCode);
      expect(
          a,
          isNot(
              equals(const CoreFailure(CoreFailureKind.noOutbound, 't', 'h'))));
    });
  });
}
