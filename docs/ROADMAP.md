# Roadmap

## M0 — scaffold (done, this repo)

- [x] Pure-Dart core: models, parser (vless/vmess/trojan/ss, panel headers, base64 bodies, dedupe), sing-box 1.14 config builder (selector/urltest/TUN/mixed/DNS/route/REALITY+uTLS — migrated from 1.11 on 2026-12-03, validated against 1.14.7), 32-way latency tester.
- [x] Full Flutter UI: Home/Nodes/Feeds/Logs/Settings, dark+light themes, loopback core.
- [x] Manual entry: share-link paste (with clipboard), per-protocol setup form, subscription URL — merged node list.
- [x] Unblocker chain (Hiddify-style): WARP (register in-app / paste wgcf / Warp+ license), Warp-only, Psiphon-through-SOCKS chain via `detour`.
- [x] 1.1.1.1 DNS-only mode: DoH `https://1.1.1.1/dns-query` + hijack-dns TUN interception, traffic stays direct, no node required.
- [x] Full protocol set: TUIC, Hysteria2 (+hy2, salamander obfs), AnyTLS, WireGuard (addresses/reserved/MTU), SSH (password + private key), SOCKS5 — links, Clash YAML, sing-box JSON, outbound generation and share-link export round-trips.
- [x] Clash YAML + sing-box JSON profile import (the panel formats Hiddify/Kumo/singcast accept).
- [x] Throughput speedtest + Auto selection by speed: ping-prefilter → capped download test → Mb/s badges + "Fastest by speed" sort; Auto selection modes Ping / Speed / Hybrid (the gap in Hiddify and every other client).
- [x] Subscription User-Agent override (singcast's trick) — Settings → Subscriptions.
- [x] Real download backend for the speedtest (M1 code): `EphemeralCoreSpeedTestBackend` spawns an ephemeral sing-box child process per candidate (`buildNodeTestConfig`) and downloads through it on desktop; the libbox path replaces it when the mobile bridge is built.
- [x] Routing groundwork: ad-block + region bypass (ir/cn/ru) remote rule-sets, private-IPs direct; share-link export round-trip.
- [x] Tests: parser + config suites (flutter test) and a framework-free self-check; CI (format, analyze --fatal-infos, test).
- [x] Docs: architecture, platform core recipes, design system, feature matrix.

## M1 — desktop MVP (Windows/Linux/macOS)

Child-process core per [PLATFORM_CORE.md](PLATFORM_CORE.md).

- [x] Desktop core bridge (M1 code, 2026-12-03): `ProcessCore` (core_desktop.dart) locates the sing-box binary (env `STRATA_SINGBOX_BIN` → bundled → PATH → known dirs), runs `sing-box run -c …`, pipes stdout/stderr into the log stream, polls the Clash API for 1 Hz stats; `createCore()` (core_setup.dart) picks ProcessCore on desktop / NativeProxyCore on mobile / loopback via `--dart-define=STRATA_CORE=loopback`.
- [x] Stable outbound tags (2026-12-03): `name#id8` — FNV-1a of the node id via `config.outboundTagFor(node)`. Selection survives name collisions and subscription reshuffles (the old dedupe gave the bare name to whichever node came first in the list).
- [x] System-proxy toggle sets the OS proxy for real (2026-12-03, `lib/system_proxy.dart`): Windows registry (ProxyEnable/ProxyServer + LAN override), macOS `networksetup` per network service, GNOME `gsettings`. Applied on connect when TUN is off; restored on disconnect **and** on core crash — the OS proxy never keeps pointing at a dead inbound.
- [x] Real-core CI packaging on Windows: `scripts/package_windows.ps1` bundles checksum-verified `sing-box` 1.14.7 + `wintun.dll` + notices, runs `scripts/smoke_core.dart`, builds `dist/strata-windows-x64.zip` and `strata-windows-x64-setup.exe` (`scripts/strata.iss`).
- [x] Windows elevation & clean-exit hardening: Win32 Job Object reaper (`app/windows/runner/main.cpp`), `AppLifecycleListener` disconnect + system-proxy restore on window exit, and one-tap "Use system proxy instead" fallback alongside UAC elevation.
- [ ] Live elevated Windows TUN test on a physical/interactive desktop session; verify macOS TUN (`SMJobBless` / Network Extension) in M3.
- [x] Auto-update subscriptions on a timer (`settings.autoUpdateMinutes`, 0 disables; restarted on settings change, cancelled on dispose).
- [x] Auto selection in Nodes: Ping uses the sing-box URLTest group, then checks HTTPS through individual outbounds and selects a working one. Speed and Hybrid use available measurements on connect, with URLTest as the fallback. The health scan checks up to 256 candidates per pass and rolls forward if none pass.
- [x] Android Auto recovered from a known failed live selector on IIITN Wi-Fi within its 30-second health check, without reconnecting the VPN.
- [ ] Evaluate faster recovery and multiple probe URLs; verify the same failover on desktop.
- [x] Migrate WARP generation to the endpoint schema. The Windows smoke check on sing-box 1.14.7 accepts the WARP chain.
- [x] Migrate imported WireGuard nodes to the endpoint schema. The sing-box 1.14.7 smoke check accepts generated configs.
- Acceptance: connect through the real feed on all three OSes; stats tick; crash of core never takes UI down; restart reconnects.

## M2 — Android

- [x] Android runner and core service wired (2026-12-04): libbox v1.14.7 AAR built for all Android ABIs, debug APK built and installed on an Android 16 phone. VPN consent, TUN connect, IP reachability, and disconnect passed. The AAR build is reproducible with `scripts/build_android_libbox.ps1`.
- [x] Real 2,900-node feed imported on Android. On IIITN Wi-Fi, proxy HTTPS reached the expected VLESS exit; on mobile data, proxy mode and DNS-only mode both loaded Cloudflare trace. Campus Wi-Fi intercepts the direct Cloudflare DoH endpoint, so DNS-only is only validated on mobile data.
- [x] WARP registered live on Android and WARP-only showed `warp=on` on mobile data. WARP-through-proxy reached the VLESS exit. Network changes, background use and reopened activity were exercised.
- [x] Android Chrome browser HTTPS loaded on IIITN Wi-Fi through the VPN with the same proxy exit measured through the core. The original Chrome error was `ERR_QUIC_PROTOCOL_ERROR`; Android now rejects failed UDP/443 quickly so Chrome retries TCP, uses IPv4-only DNS and a 1500-byte TUN MTU. Auto recovered from a deliberately failed selector on-device.
- [ ] Mobile core currently loads at most 512 nodes per connection to keep libbox startup responsive. Rotate further batches when the loaded set has no working nodes.
- [x] App picker for Android VPN routing: all apps, only selected apps, or selected apps bypass VPN. The generated TUN uses one package list at a time. On-device, "Only selected apps → Chrome" produced a VPN UID range containing Chrome and excluding other apps; the setting was restored to "All apps" afterward.
- [x] Reopened Flutter activity restores the active VPN status from the native service; device test confirmed background, reopen and disconnect.
- [ ] Always-on VPN + kill-switch behavior. Enabling Always-on VPN on the Android 16 Nothing phone starts the saved config and connects. The service now returns `START_STICKY` so Android can redeliver a null intent and restore that config, but on this phone a forced process kill did **not** restart the service within a minute. Investigate that device behavior and test lockdown before claiming always-on recovery. Always-on and lockdown were both disabled after the test.
- [ ] Psiphon mobile sidecar and live test; Android signed release and Play policy review.
- Acceptance: APK installs, connects over the feed, survives rotation/backgrounding; Play-policy-compliant foreground service types.

## M3 — iOS + macOS (Network Extension)

- [x] PacketTunnelProvider sources (M3 code, 2026-12-03): `app/native/ios/PacketTunnelProvider.swift` (LibboxSetup → CommandServer → startOrReloadService; NEPacketTunnelNetworkSettings TUN) + `app/ios/Runner/AppDelegate.swift` (`StrataTunnelBridge` wiring `strata.core` and `strata.core/events` via `NETunnelProviderManager` + App Group `group.strata.shared`) + `scripts/build_ios_libbox.sh`. Needs Mac/Xcode target integration, entitlements, signing, and device run.
- [ ] macOS: menu-bar quick connect (TUN via helper or system-proxy mode).
- Acceptance: TestFlight build connects; App Store VPN declaration prepared.

## M4 — power features

- [x] Protocols: TUIC, Hysteria2, WireGuard — shipped in M0 (parser + builder cover TUIC, Hysteria2, AnyTLS, WireGuard, SSH, SOCKS5; sing-box supports all three natively).
- [x] Routing rules groundwork shipped in M0 (ad-block + region bypass via rule-sets).
- [ ] Full per-domain/IP rules editor — persist in SQLite (drift), not SharedPreferences.
- [x] Clipboard link import + share-link export (done in M0).
- [x] Android per-app VPN routing using launchable app selection and sing-box TUN package lists.
- [ ] QR scan import (camera plugin).
- [x] Clash-API dashboard tab (2026-12-03): `lib/clash_api.dart` (pure-Dart REST client — connections snapshot + close-one/close-all, fail-soft while the core is down) and the **Live** tab (per-connection table at 1 Hz: host, network, rule → outbound chain, per-conn up/down, age). Fifth destination between Feeds and Logs; exercised by selfcheck against a loopback HTTP server.

## M5 — release engineering

- [x] CI builds an Android arm64 debug APK from pinned libbox sources and uploads it as an artifact.
- [x] CI builds Windows, Linux and macOS release packages with checksum-verified `sing-box` 1.14.7 + real-core smoke tests: Windows portable zip + Inno Setup installer (`wintun.dll` + `sing-box.exe`), Linux tarball + `.deb` (`setcap cap_net_admin,cap_net_raw+ep` in `postinst`), and macOS `.tar.gz` + `.dmg`.
- [ ] Signed/notarized distribution (App Store bundle w/ signing, macOS Developer ID codesign + notarization, Linux AppImage).
- [ ] Crash reporting that respects privacy (opt-in, self-hosted).
- [ ] Migrate `package:flutter/material.dart` → `package:material_ui/material_ui.dart` (deprecated after Flutter 3.47; NOT a mechanical swap — material_ui stops re-exporting `Color`/`BuildContext`/`Theme`, ~1000 breakages). Suppressed via one documented lint until then.
- [x] Rename pass: **Strata** (decided 2026-12-03) — package `strata`, channels `strata.core*`, docs updated.

## Standing constraints (every milestone)

- No forks, no copied UI/core code; upstream deps bump by version.
- GPL-3.0 stays; every bundled binary keeps its license file.
- Subscription URLs/credentials never enter the repo or logs (log filter masks `vless://…@` userinfo).
- The [DESIGN.md](DESIGN.md) checklist gates every UI PR.
