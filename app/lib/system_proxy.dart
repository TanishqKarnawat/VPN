/// Desktop system-proxy control (M1): with TUN off, the OS itself must be
/// told to send traffic through Strata's mixed inbound. Per platform:
/// - **Windows**: `reg add` on HKCU Internet Settings (ProxyEnable /
///   ProxyServer + ProxyOverride for LAN bypass).
/// - **macOS**: `networksetup -setwebproxy/-setsecurewebproxy` per network
///   service, enumerated from `-listallnetworkservices`.
/// - **Linux**: `gsettings` on org.gnome.system.proxy (GNOME/Cinnamon; KDE
///   has its own stack — left for a later milestone).
///
/// Everything is best-effort and logged: a missing tool or denied command is
/// a warning, never a failed connection. Pure dart:io.
library;

import 'dart:async';
import 'dart:io';

/// Sets (`enable`) or clears the OS HTTP(S) proxy pointing at
/// `127.0.0.1:[mixedPort]`. [log] receives the usual 'info'/'warn' levels.
Future<void> applySystemProxy(
  bool enable,
  int mixedPort, {
  void Function(String level, String message)? log,
}) async {
  try {
    if (Platform.isWindows) {
      return await _windows(enable, mixedPort, log);
    }
    if (Platform.isMacOS) {
      return await _macos(enable, mixedPort, log);
    }
    if (Platform.isLinux) {
      return await _linux(enable, mixedPort, log);
    }
  } on Object catch (e) {
    log?.call('warn', 'system proxy: $e');
  }
}

Future<void> _runChecked(
  String executable,
  List<String> arguments,
  void Function(String, String)? log,
) async {
  late ProcessResult result;
  try {
    result = await Process.run(executable, arguments);
  } on Object catch (e) {
    log?.call('warn', 'system proxy: $executable unavailable ($e)');
    rethrow;
  }
  if (result.exitCode != 0) {
    final err = (result.stderr as String).trim();
    log?.call(
      'warn',
      'system proxy: $executable ${arguments.first} failed'
          '${err.isEmpty ? '' : ' — $err'}',
    );
  }
}

// -- Windows ------------------------------------------------------------------

Future<void> _windows(
  bool enable,
  int port,
  void Function(String, String)? log,
) async {
  const key =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
  if (enable) {
    await _runChecked(
        'reg',
        [
          'add',
          key,
          '/v',
          'ProxyServer',
          '/t',
          'REG_SZ',
          '/d',
          '127.0.0.1:$port',
          '/f'
        ],
        log);
    await _runChecked(
        'reg',
        [
          'add',
          key,
          '/v',
          'ProxyOverride',
          '/t',
          'REG_SZ',
          '/d',
          'localhost;127.*;10.*;172.16.*;192.168.*;<local>',
          '/f'
        ],
        log);
    await _runChecked(
        'reg',
        ['add', key, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '1', '/f'],
        log);
  } else {
    await _runChecked(
        'reg',
        ['add', key, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '0', '/f'],
        log);
  }
  log?.call('info', 'system proxy ${enable ? 'on' : 'off'} (Windows registry)');
}

// -- macOS --------------------------------------------------------------------

Future<void> _macos(
  bool enable,
  int port,
  void Function(String, String)? log,
) async {
  final services =
      await Process.run('networksetup', ['-listallnetworkservices']);
  final names = (services.stdout as String)
      .split('\n')
      .skip(1) // header line
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('*'))
      .toList();
  if (names.isEmpty) {
    log?.call('warn', 'system proxy: no network services found');
    return;
  }
  for (final service in names) {
    if (enable) {
      await _runChecked(
          'networksetup', ['-setwebproxy', service, '127.0.0.1', '$port'], log);
      await _runChecked('networksetup',
          ['-setsecurewebproxy', service, '127.0.0.1', '$port'], log);
    } else {
      await _runChecked(
          'networksetup', ['-setwebproxystate', service, 'off'], log);
      await _runChecked(
          'networksetup', ['-setsecurewebproxystate', service, 'off'], log);
    }
  }
  log?.call('info',
      'system proxy ${enable ? 'on' : 'off'} (macOS: ${names.length} services)');
}

// -- Linux (GNOME) ------------------------------------------------------------

Future<void> _linux(
  bool enable,
  int port,
  void Function(String, String)? log,
) async {
  const schema = 'org.gnome.system.proxy';
  const loopbackIgnores =
      "['localhost', '127.0.0.0/8', '10.0.0.0/8', '192.168.0.0/16', '::1/128']";
  if (enable) {
    for (final mode in ['http', 'https']) {
      await _runChecked(
          'gsettings', ['set', '$schema.$mode', 'host', '127.0.0.1'], log);
      await _runChecked(
          'gsettings', ['set', '$schema.$mode', 'port', '$port'], log);
    }
    await _runChecked(
        'gsettings', ['set', schema, 'ignore-hosts', loopbackIgnores], log);
    await _runChecked('gsettings', ['set', schema, 'mode', 'manual'], log);
  } else {
    await _runChecked('gsettings', ['set', schema, 'mode', 'none'], log);
  }
  log?.call('info', 'system proxy ${enable ? 'on' : 'off'} (GNOME gsettings)');
}
