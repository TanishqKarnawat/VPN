# Strata

A cross-platform proxy client that combines the useful parts of Hiddify, Singcast, the official sing-box clients and Kumo into **one** open-source app, written from scratch — no forks, no copied code.

**Status: M1 done except on-device validation (2026-12-03).** UI, parser, config builder, core bridges (desktop child-process core + Android/iOS native sources), stable node tags, auto-update timer, system-proxy control — all implemented. The config builder targets the **sing-box 1.14 schema** (migrated 2026-12-03, validated against 1.14.7 with `sing-box check` plus a live Reality connection — the 1.12+ typed DNS servers, `default_domain_resolver`, and the eager credential validation that drops malformed UUIDs/REALITY keys instead of failing the whole config). Verified: **selfcheck all green** (`scripts/selfcheck.dart`) · format/`flutter analyze --fatal-infos`/`flutter test` run in CI on every push. What remains is machines: `flutter create` on a real box, a sing-box binary, and the libbox builds — see the Quickstart and docs/ROADMAP.md.

---

## What it does today

- **Subscriptions**: fetch a URL (with a configurable **User-Agent** for panels that block unknown clients), read panel metadata (`#profile-title`, `#profile-update-interval`), auto-detect plain vs base64 bodies, dedupe nodes. Designed around a real-world 5,665-link subscription (REALITY+Vision, WS no-TLS, TLS+ALPN with stray spaces, empty `fp=`, unicode host headers — all handled).
- **Share-link parsing**: `vless://`, `vmess://` (base64-JSON *and* URI form), `trojan://`, `ss://` (SIP002 + legacy), plus the full "others provide" set — `tuic://` (uuid:pass, congestion control, UDP relay mode), `hysteria2://` / `hy2://` (salamander obfs), `anytls://`, `wireguard://` / `wg://` (peer key, interface addresses, WARP-style reserved bytes, MTU), `ssh://` (password *and* private key), `socks5://`. Unknown schemes are still skipped gracefully, not fatal.
- **sing-box config generation**: selector + urltest outbounds, TUN and/or mixed inbound, DNS with proxy-detoured DoH, route rules, REALITY/uTLS blocks (with the `chrome` fingerprint default REALITY requires).
- **Latency testing**: bounded-concurrency TCP connect test (32 workers — a 5,665-node list tests in seconds), streamed into the UI.
- **Throughput speed test + select-by-speed** (the feature Hiddify, the official sing-box clients, singcast and Kumo all lack — Hiddify shows download speed but its Auto group still picks by delay): ping-prefiltered top-N nodes get a real download test (capped MB per node, bounded workers), results ranked as Mb/s badges in the node list, and an **Auto selection** setting — *Ping* (urltest, what everyone does) / **Speed** (highest measured throughput) / **Hybrid** (speed among the ping-decent half). Per-node tests via long-press menu. On desktop the backend is real: an ephemeral sing-box process per candidate node downloads through `127.0.0.1:<port>` and the bytes that actually arrive are ranked (needs a sing-box binary — see Quickstart). Mobile keeps the deterministic loopback stand-in until the libbox bridge is built; whichever backend ran, the log says so. See docs/PLATFORM_CORE.md.
- **Manual proxy entry** (your way in, no subscription needed): paste share links (with clipboard button), a full per-protocol setup form, or a subscription URL — all merged into one node list with hand-entered nodes kept separate and removable.
- **Anti-censorship unblocker chain** (the Hiddify "broken switch" idea): dial every proxy through Cloudflare **WARP** (in-app wgcf-style registration, optional Warp+ license, or paste wgcf credentials), run **Warp only** without any proxy, or chain through a local **Psiphon** tunnel. Implemented as `detour` chains in the sing-box config — no core fork needed.
- **1.1.1.1 DNS-only mode** (the 1.1.1.1 app trick, as requested): TUN intercepts all plain DNS and resolves it encrypted via Cloudflare DoH (`https://1.1.1.1/dns-query`) while everything else stays direct. Works with no subscription selected; ad-blocking keeps working on top.
- **Routing**: block ad/tracker domains and bypass a region (Iran / China / Russia) via remote sing-box rule-sets; route private IPs direct.
- **Panel-format import**: pasted links, *and* whole **Clash / Clash Meta YAML profiles** (`proxies:` — ss, vmess, vless+REALITY, trojan, hysteria2, tuic, anytls, wireguard, ssh, socks5) *and* **sing-box config JSON** (proxy outbounds extracted) — the three formats every panel exports. Unknown clash types (e.g. `http`) are skipped.
- **Share-link export**: copy any node back out — all ten supported schemes round-trip (parse → export → parse equality-tested).
- **Live dashboard (M4)**: the Clash API the generated config already exposes (`127.0.0.1:9090`) powers a **Live** tab — a per-connection table (host, network, rule → outbound chain, per-connection up/down, duration) refreshed at 1 Hz, with close-one / close-all actions. Same REST client pattern the desktop stats poller uses.
- **A complete UI**: Home (state, uptime, live traffic), Nodes (search / sort by delay or by measured speed / per-node test & speed-test), Feeds (subscriptions), Live (connections), Logs, Settings (theme, TUN, ports, auto-selection mode, subscription UA, log level, copy generated config). Dark-first, see [docs/DESIGN.md](docs/DESIGN.md).
- **Core per platform**: desktop spawns the official sing-box binary as a child process (`core_desktop.dart` — logs stream in, 1 Hz traffic stats from the Clash API, SIGTERM stop); mobile runs libbox inside the VPN service via the `strata.core*` channels (sources in [app/native/](app/native/) — build the AAR/xcframework and connect, per its INTEGRATION.md guides). Until a platform has its bridge, `--dart-define=STRATA_CORE=loopback` (or a missing binary) falls back to a **loopback core** that simulates connect/disconnect/stats so the UI stays fully exercisable — and says so in the log. (Psiphon mode additionally needs the psiphon-tunnel-core sidecar — docs/PLATFORM_CORE.md; WARP needs nothing but network access to register.)

## The stack, and why it is not a fork

| Layer | Choice | Reason |
| --- | --- | --- |
| UI | Flutter (Dart) | One codebase for Android, iOS, Windows, macOS, Linux — same call as Hiddify and Singcast. |
| Core | sing-box, used as a **dependency** | It is the de-facto standard engine (used by Hiddify, Singcast, the official clients). We compile and embed it; we do not modify or copy it. Upstream updates = bump a version. |
| Bridge | MethodChannel/EventChannel (`strata.core*`) | One contract, three implementations: libbox on mobile, child-process binary on desktop. Details in [docs/PLATFORM_CORE.md](docs/PLATFORM_CORE.md). |
| License | **GPL-3.0** | sing-box is GPL-3.0-or-later; embedding it makes the combined work GPL-3.0. This is the same reason Hiddify is GPL-3.0. The full text ships as [LICENSE](LICENSE). |

Not affiliated with Hiddify, Singcast, sing-box (SagerNet) or Kumo. Use only where complying with local law.

## Quickstart

```bash
# 1. Install Flutter (stable) — https://docs.flutter.dev/get-started/install
# 2. Generate the platform runner folders (they are not committed; this repo has no fork baggage):
cd app
flutter create . --project-name strata --platforms=android,ios,windows,macos,linux
flutter pub get
flutter test
flutter run            # UI on the loopback core, works today
```

To run the **real desktop core** (M1), put a sing-box 1.14.x binary on your
PATH (or set `STRATA_SINGBOX_BIN`) — the connect button then spawns the real
process, and the speed test uses ephemeral cores: [releases](https://github.com/SagerNet/sing-box/releases).
Android/iOS need the libbox builds — `app/native/*/INTEGRATION.md`.

CI (`.github/workflows/ci.yml`) runs format-check, `flutter analyze --fatal-infos` and `flutter test` on every push.

## Your subscription

The app is meant to boot with your feed already loaded. That is a **build-time** setting, never a committed constant (subscription URLs contain credentials):

```bash
flutter run --dart-define=STRATA_BOOTSTRAP_SUB_URL="https://example.com/your-sub.txt"
```

On first launch the app adds a "Primary" profile from that URL and fetches it. Panel headers in the body override the placeholder name and set the auto-update interval.

> **Security note.** If your subscription is a public raw GitHub file, its VLESS UUIDs are world-readable credentials — anyone can use your servers. Make that repo private (or keep only fake entries public) and rotate the UUIDs; then point the app at a private URL or a self-hosted panel endpoint.

## Repository layout

```
app/
  lib/            the Flutter app
    models.dart   ProxyNode / Profile (pure Dart)
    parser.dart   subscription fetch + share-link parsing (pure Dart)
    config.dart   sing-box config builder (pure Dart)
    clash_api.dart  Clash REST client: connections + close actions (pure Dart)
    latency.dart  bounded-concurrency TCP tester (pure Dart)
    core.dart     core abstraction: NativeProxyCore ↔ LoopbackProxyCore + channel contract
    core_contract.dart  pure-Dart contract types (ProxyCore/CoreStatus/CoreStats/CoreLogLine)
    core_desktop.dart   desktop core: sing-box child process + binary locator
    core_setup.dart     createCore(): per-platform pick (process / native / loopback)
    store.dart    AppState (ChangeNotifier) + persistence
    theme.dart    design tokens + light/dark ThemeData
    screens/      home / nodes / profiles / live / logs / settings
  native/         platform core sources waiting on the libbox builds
    android/      StrataCoreService.kt, MainActivity.kt, manifest+gradle, INTEGRATION.md
    ios/          PacketTunnelProvider.swift, INTEGRATION.md
  test/           parser + config tests
docs/
  ARCHITECTURE.md   layers, data flow, why-dependency-not-fork
  PLATFORM_CORE.md  how to embed sing-box on each OS + channel contract
  DESIGN.md         the design system + the anti-"AI-slop" checklist
  FEATURES.md       feature matrix vs Hiddify / Singcast / sing-box / Kumo
  ROADMAP.md        M0…M5 with acceptance criteria
design/mockup.html  browser preview of the UI direction
```

The pure-Dart core (models/parser/config/latency) has zero Flutter imports, so it can be exercised without the framework — see `scripts/selfcheck.dart` in the authoring workspace and `app/test/`.

## Naming

**Strata** — decided 2026-12-03. A stratum is a layer; the app layers privacy on top of your connection. The name is checked against GitHub, app stores and the SFA extra terms (no name reuse). Package name: `strata` (`app/pubspec.yaml`), display name `Strata` (`app/lib/main.dart`), channel namespace `strata.core*` (`app/lib/core.dart` + native sides).

## License

GPL-3.0-or-later — see [LICENSE](LICENSE). If you embed sing-box, your distribution must ship under GPL-3.0 too; that is a feature here, not a bug: the app stays free forever.
