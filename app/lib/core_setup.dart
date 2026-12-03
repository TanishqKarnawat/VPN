/// Picks the [ProxyCore] implementation per platform — the single place the
/// UI gets its core from (see docs/PLATFORM_CORE.md "why three
/// implementations").
///
/// - Desktop (M1, ships first): [ProcessCore] runs the official sing-box
///   release binary as a child process (lib/core_desktop.dart). When no
///   binary is installed it reports an error with install instructions
///   instead of silently pretending.
/// - Mobile (M2/M3): [NativeProxyCore] speaks the `strata.core*` channels to
///   libbox inside the platform VPN service (app/native/android, iOS in
///   app/native/ios). Before the native side is wired into the build the
///   channels are missing; start() then logs exactly that instead of failing
///   opaque.
/// - Tests and `--dart-define=STRATA_CORE=loopback`: [LoopbackProxyCore], the
///   demo stand-in.
library;

import 'package:flutter/foundation.dart';

import 'core.dart';
import 'core_desktop.dart';

/// Escape hatch for demos on devices without the native bridge:
/// `flutter run --dart-define=STRATA_CORE=loopback`.
const String coreOverrideEnv = 'STRATA_CORE';

ProxyCore createCore() {
  switch (String.fromEnvironment(coreOverrideEnv)) {
    case 'loopback':
      return LoopbackProxyCore();
    case 'native':
      return NativeProxyCore();
    case 'process':
      return ProcessCore();
  }
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
    case TargetPlatform.iOS:
      return NativeProxyCore();
    case TargetPlatform.windows:
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
      return ProcessCore();
    default:
      // fuchsia (and anything future): no bridge spec'd yet.
      return LoopbackProxyCore();
  }
}
