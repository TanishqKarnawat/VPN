/// Turns raw core output into actionable failure hints.
///
/// sing-box dies with terse stderr lines ("configure tun interface: Access
/// is denied."). The Logs tab keeps the transcript, but a first-time user
/// should not have to decode it: [classifyCoreFailure] scans the log tail of
/// the failing attempt and maps known signatures onto a short title plus a
/// concrete fix, which the Home screen shows as a banner next to the Retry
/// button. Pure Dart — unit-testable without the framework, and scripts/
/// selfcheck.dart can exercise it too.
library;

/// The failure kinds Strata knows how to explain.
enum CoreFailureKind {
  /// The core could not create the TUN adapter — the process was not
  /// elevated. Windows' answer to every VPN app, ever.
  adminRequired,

  /// The TUN adapter (or its address) is held by another core — usually a
  /// sing-box orphaned by a previous run — or by another VPN client.
  tunConflict,

  /// The wintun driver/DLL the TUN adapter is built on is missing or broken.
  wintunDriver,

  /// The generated config carried no node the core could use (bad
  /// credentials / unsupported transport) — a subscription problem.
  noOutbound,

  /// The core rejected the generated config JSON itself — a Strata bug.
  configInvalid,
}

/// One recognized failure: what to show and what to do about it.
class CoreFailure {
  const CoreFailure(this.kind, this.title, this.hint);

  final CoreFailureKind kind;

  /// One-line, human phrasing of what went wrong.
  final String title;

  /// The concrete fix, phrased for the least technical reader.
  final String hint;

  @override
  bool operator ==(Object other) =>
      other is CoreFailure &&
      other.kind == kind &&
      other.title == title &&
      other.hint == hint;

  @override
  int get hashCode => Object.hash(kind, title, hint);

  @override
  String toString() => 'CoreFailure($kind, $title)';
}

/// How many trailing [messages] the classifier considers. An old failure
/// must never taint a new attempt, so callers pass only the current
/// attempt's lines AND the tail cuts anything older than this.
const int failureScanTail = 30;

/// Scans the tail of [messages] (newest last, like the app log) for known
/// core failure signatures, most specific first. Returns null when nothing
/// recognizable is inside the tail — the raw log stays the only source of
/// truth then, which is better than a wrong hint.
CoreFailure? classifyCoreFailure(Iterable<String> messages) {
  final lines = messages.toList();
  final start =
      lines.length > failureScanTail ? lines.length - failureScanTail : 0;
  final blob = lines.skip(start).join('\n').toLowerCase();

  // TUN adapter creation: "Access is denied" on Windows, or "operation not
  // permitted" / "permission denied" on Linux/macOS without CAP_NET_ADMIN.
  if (blob.contains('tun') &&
      (blob.contains('access is denied') ||
          blob.contains('operation not permitted') ||
          blob.contains('permission denied'))) {
    return const CoreFailure(
      CoreFailureKind.adminRequired,
      'Administrator / TUN privileges are required',
      'Creating the TUN adapter is a privileged operation. On Windows, '
          'restart Strata as administrator; on Linux, grant cap_net_admin to '
          'sing-box — or turn off "TUN mode" in Settings to use system-proxy '
          'mode instead.',
    );
  }

  // TUN adapter/address already taken: an orphaned core or another VPN
  // client still owns it. The message from sing-box on Windows is e.g.
  // "configure tun interface: set ipv4 address: The object already exists."
  if (blob.contains('already exists') &&
      (blob.contains('tun interface') ||
          blob.contains('inbound/tun') ||
          blob.contains('tun-in'))) {
    return const CoreFailure(
      CoreFailureKind.tunConflict,
      'The TUN adapter is already in use',
      'Another core still holds the TUN adapter — usually a sing-box left '
          'over from an earlier run, or another VPN client. Close it (Task '
          'Manager → end sing-box.exe) and hit Retry. Strata also cleans '
          'this up by itself before every start.',
    );
  }

  // The wintun driver behind the TUN adapter: missing DLL or driver.
  if (blob.contains('wintun') &&
      (blob.contains('dll') ||
          blob.contains('driver') ||
          blob.contains('not loaded'))) {
    return const CoreFailure(
      CoreFailureKind.wintunDriver,
      'wintun driver problem',
      'The TUN adapter is built on the wintun driver bundled with sing-box. '
          'Re-download the sing-box release and put wintun.dll next to '
          'sing-box.exe, or reinstall sing-box.',
    );
  }

  // The core could not parse what we generated — a Strata bug, not the user.
  if (blob.contains('decode config')) {
    return const CoreFailure(
      CoreFailureKind.configInvalid,
      'The core rejected the generated config',
      'This is a Strata bug. Copy the generated config from Settings and '
          'attach it (with the log) to a GitHub issue.',
    );
  }

  // No node survived validation — the builder throws this before start().
  if (blob.contains('no usable outbounds')) {
    return const CoreFailure(
      CoreFailureKind.noOutbound,
      'No usable node in this profile',
      'Every node was rejected (bad credentials or unsupported transport). '
          'Re-paste the subscription in Feeds, or add a node manually in '
          'Nodes.',
    );
  }

  return null;
}
