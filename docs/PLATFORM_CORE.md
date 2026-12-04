# Platform core: embedding sing-box on every OS

The UI talks to exactly one contract (defined in `app/lib/core.dart`); each platform implements it behind the same channels:

| Channel | Direction | Messages |
| --- | --- | --- |
| `strata.core` (MethodChannel) | UI → native | `start {config}`, `stop`; Android also exposes `isAlwaysOn`, `openVpnSettings`, `listInstalledApps` |
| `strata.core/events` (EventChannel) | native → UI | `{type:'status', value:'connecting'|'connected'|'disconnecting'|'disconnected'|'error'}`, `{type:'stats', up, down, connections, uptime}`, `{type:'log', level, message}` |

> **Status (2026-12-04):** the Dart side is complete —
> `createCore()` (core_setup.dart) picks `ProcessCore` (desktop, core_desktop.dart) /
> `NativeProxyCore` (mobile) / `LoopbackProxyCore` (`--dart-define=STRATA_CORE=loopback`).
> The Android service is wired into `app/android` and its VPN start/stop flow
> passed a real Android 16 device test. The iOS extension remains in
> `app/native/ios/` pending a Mac, Xcode and device signing. Desktop needs a
> sing-box binary at runtime.

Start with `LoopbackProxyCore`; `createCore()` now picks the implementation
per platform automatically.

The config builder is validated against **sing-box 1.14.x** (1.14.7). Keep the
bundled core on 1.14.x — the 1.12 DNS rework changed the server format and
1.14 removed the legacy forms the builder no longer emits.

---

## Android — libbox in a VpnService (milestone M2)

> **Implemented:** `app/android/` — `StrataCoreService.kt` (foreground
> `VpnService` implementing `libbox.PlatformInterface` + `CommandServerHandler`,
> a `CommandClient` pushing status/stats/log onto `strata.core/events` at 1 Hz),
> `MainActivity.kt` (channels + VPN consent), `LocalResolver.kt`,
> `DefaultNetworkMonitor.kt`, manifest and Gradle integration. The AAR build
> script and instructions are in `scripts/build_android_libbox.ps1` and
> `app/native/android/INTEGRATION.md`.
>
> Reference implementation (source provided by the user, 2026-12-02): `SagerNet/sing-box-for-android` — `app/src/main/java/io/nekohasekai/sfa/bg/BoxService.kt` shows the exact pattern the service mirrors; Kumo's `BoxVpnService.kt` served as the second reference for the Flutter-facing wiring.

Build `libbox.aar` with `scripts/build_android_libbox.ps1`, then run
`flutter build apk --debug` from `app/`. The script pins the SagerNet gomobile
fork and builds all four Android ABIs. The AAR is ignored by Git.

Android loads at most 512 feed nodes into one libbox instance to keep startup
responsive. Its TUN uses MTU 1500 and IPv4-only DNS; UDP/443 is rejected so
Chrome falls back from an unresponsive QUIC path to TCP HTTPS. The Auto
selector validates HTTPS through the core every 30 seconds and switches to a
working loaded node when the current selection fails. Chrome traffic and a
forced failed-node recovery passed on IIITN Wi-Fi on 2026-12-05. Rotating
beyond the loaded 512 nodes remains to be implemented.

The Android service saves the last config in app-private storage and handles
Android's unflagged always-on service start after a process restart. Android's
VPN settings control both Always-on VPN and "Block connections without VPN".
The app blocks manual Disconnect while always-on is active. This path builds,
but restart and lockdown behavior still require a device test.

## iOS / macOS — libbox in the Network Extension (milestone M3)

> Speed-test backend (the real one): for each candidate node build the minimal single-node config from `buildNodeTestConfig(node, listenPort: …)` (app/lib/config.dart), start an *ephemeral* core instance — a second `libbox.Box` alongside the main one is unnecessary; tests run while disconnected or on the loopback mixed inbound — download the capped test file through `127.0.0.1:<port>` and count received bytes over the wall-clock window. `LoopbackSpeedTestBackend` in app/lib/speedtest.dart is the documented stand-in until this lands with M1.

1. Same upstream checkout, then:

```bash
gomobile bind -v -target ios,iossimulator -o Libbox.xcframework ./experimental/libbox
```

2. Add a Packet Tunnel Provider extension target (`PacketTunnelProvider.swift` calls libbox), enable the *Network Extensions* + *Personal VPN* entitlements, and wire the same channel contract from the Flutter side to the extension via `App Groups` + `CFNotificationCenter`/Darwin channels.
3. Apple gates VPN apps: TestFlight distribution works; App Store review requires the VPN declaration form. Plan for M3, not M0.

## Windows / Linux / macOS (desktop) — child process (milestone M1, ships first)

The pragmatic route: run the official **sing-box release binary** next to the app and control it over the same contract.

> **Implemented:** `app/lib/core_desktop.dart` — binary lookup (`STRATA_SINGBOX_BIN`
> → `core/` beside the runner → `<appSupport>/core/` → PATH → well-known install
> dirs), config write +
> `Process.start('sing-box', ['run','-c',…])`, stdout/stderr → log stream,
> readiness from the `sing-box started` line, 1 Hz stats from the Clash API
> `GET /connections`, SIGTERM→SIGKILL stop with a 3 s grace. The same machinery
> backs `EphemeralCoreSpeedTestBackend` (speedtest.dart): one ephemeral core per
> candidate node, capped download through `127.0.0.1:<port>` (Cloudflare speed
> endpoint).

1. The Linux CI archive bundles the checksum-verified sing-box 1.14.7 binary
   beside the runner in `core/`. Windows and macOS still use an installed core
   or `STRATA_SINGBOX_BIN` until their release packaging is completed.
2. `start`: write the config JSON to `<appSupport>/core/config.json`, then `Process.start('sing-box', ['run', '-c', configPath, '-D', workDir])`, pipe stdout/stderr into the log stream, poll the Clash API (`127.0.0.1:9090`) or `sing-box stats` for the stats stream.
3. Privileges:
   - **Windows**: TUN needs admin. Ship `wintun.dll` beside the binary; request elevation once via `runas`, or start without TUN (system-proxy mode) and let the user enable TUN explicitly.
   - **Linux**: `setcap cap_net_admin+ep sing-box` (or ship a polkit action); note that `auto_detect_interface` needs a network manager presence.
   - **macOS**: run without TUN first (system proxy via the mixed port); TUN needs a privileged helper (SMJobBless) — defer to M3 alongside the iOS work.

## Why three implementations instead of one

- Mobile OSes only grant VPN through their framework APIs → libbox *inside* the VPN service is the only clean path.
- Desktops allow processes → a child process isolates crashes (a core panic never takes the UI down) and sidesteps gomobile's desktop story.
- The Flutter side never knows the difference: same channels, same events. `NativeProxyCore` already implements the client side of both.

## WARP and Psiphon (the unblocker chain)

Hiddify ships a "broken switch": when the proxy server itself is blocked, dial it through WARP or Psiphon. Strata implements the same idea **without forking the core** — as `detour` chains in the generated config (`config.dart`):

| Mode | Config | Engine side |
| --- | --- | --- |
| Warp | `wireguard` outbound `engage.cloudflareclient.com:2408`, every proxy outbound gets `detour: warp` | none — upstream sing-box speaks wireguard natively. Credentials are registered in-app (wgcf API flow, `app/lib/warp.dart`) or pasted from wgcf |
| Warp only | selector routes straight to the warp outbound; proxy outbounds omitted | same |
| Psiphon | `socks` outbound on `127.0.0.1:<psiphonPort>`, proxies get `detour: psiphon` | needs **psiphon-tunnel-core** ([Psiphon-Labs/psiphon-tunnel-core](https://github.com/Psiphon-Labs/psiphon-tunnel-core)) running as a sidecar: a Go binary on desktop, a gomobile/embedded lib on mobile, configured with a sponsor ID per Psiphon terms |
| DNS only (1.1.1.1) | selector routes to `direct`, `hijack-dns` rule + DoH `https://1.1.1.1/dns-query` as final resolver, no proxy outbounds | none — upstream DoH; this is the 1.1.1.1 app's "DNS only" mode reproduced with plain sing-box |

WARP registration uses a client-generated X25519 key and the current wgcf-compatible `/v0a5641/reg` API. Live registration, WARP-only, and WARP-through-proxy were tested on Android mobile data. Optional Warp+ binding uses `PUT /v0a5641/reg/{id}/account` with the license (Bearer token from registration); license binding still needs a live test. If Cloudflare changes the API, paste wgcf-generated credentials instead.

## Verification checklist per platform (add to CI later)

- [ ] `sing-box check -c config.json` passes for a config built from the test feed (`flutter test` covers the JSON itself).
- [ ] connect → `status: connected` within 5 s; stats tick at ≥1 Hz.
- [ ] stop → sockets closed (mixed port no longer listening).
- [ ] App kill → service dies (mobile) / process reaped (desktop).
