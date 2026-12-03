/// Windows elevation helpers: detect whether the running process is
/// elevated, and relaunch it with the UAC "runas" verb.
///
/// Both calls shell out to Windows PowerShell (present on every supported
/// Windows). The command travels as a base64 UTF-16LE `-EncodedCommand`
/// payload, so executable paths with spaces survive without quoting
/// gymnastics. Non-Windows platforms simply answer false, so callers can be
/// written unconditionally; pure dart:io, no Flutter imports.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// True when the current process runs elevated (Windows only). False on
/// every other platform and whenever the probe fails — callers must treat
/// false as "unknown", not as "definitely not elevated".
Future<bool> isWindowsElevated() async {
  if (!Platform.isWindows) return false;
  try {
    final result = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-EncodedCommand',
      _encoded(
        '[Security.Principal.WindowsPrincipal]::new('
        '[Security.Principal.WindowsIdentity]::GetCurrent()'
        ').IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)',
      ),
    ]);
    return result.exitCode == 0 &&
        result.stdout.toString().trim().toLowerCase() == 'true';
  } on Object {
    return false;
  }
}

/// Prompts UAC and starts an elevated copy of [executable] (default: the
/// running exe). Returns true when Windows accepted the launch — the caller
/// should then exit so only the elevated instance remains; false when the
/// user cancelled the prompt or the launch failed (nothing happened).
Future<bool> relaunchAsAdministrator({String? executable}) async {
  if (!Platform.isWindows) return false;
  final exe = executable ?? Platform.resolvedExecutable;
  try {
    final result = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-EncodedCommand',
      _encoded('Start-Process -FilePath "$exe" -Verb RunAs'),
    ]);
    return result.exitCode == 0;
  } on Object {
    return false;
  }
}

/// PowerShell -EncodedCommand wants base64 of UTF-16LE bytes.
Uint8List _utf16le(String s) {
  final builder = BytesBuilder();
  for (final unit in s.codeUnits) {
    builder.addByte(unit & 0xff);
    builder.addByte((unit >> 8) & 0xff);
  }
  return builder.toBytes();
}

String _encoded(String command) => base64Encode(_utf16le(command));
