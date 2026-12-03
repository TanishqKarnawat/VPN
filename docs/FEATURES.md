# Feature matrix — and what we take from where

Sources (opened while writing this): [hiddify/hiddify-app](https://github.com/hiddify/hiddify-app) · [mapleafgo/singcast](https://github.com/mapleafgo/singcast) · [SagerNet/sing-box](https://github.com/sagernet/sing-box) (official clients SFA/SFI/SFM/SFW) · [AbolDev/kumo-client](https://github.com/AbolDev/kumo-client).

| | Hiddify | Singcast | sing-box official | Kumo | **Strata (target)** |
| --- | --- | --- | --- | --- | --- |
| Platforms | Android, iOS, Win, macOS, Linux | Android, iOS, Win, macOS, Linux | Android, iOS, macOS, Win | Android, Win, macOS, Linux | Android, iOS, Win, macOS, Linux |
| UI | Flutter | Flutter | native per OS (Kotlin/Swift/C#) | Qt (PySide) | Flutter |
| Core | sing-box (Hiddify's 1.15 fork) | customized sing-box | sing-box | sing-box / Xray / V2Ray | **upstream sing-box, unmodified** |
| Subscriptions | remote/local/clipboard, auto-update, many formats | Clash + sing-box + V2Ray subs | remote/local | URLs + "finds free servers" | remote, panel headers, base64 bodies, build-time bootstrap feed |
| Manual entry | full forms + paste + QR | paste/form | — | paste | **full per-protocol form + paste + clipboard (done); QR on backlog** |
| Protocols | VLESS/VMess/Trojan/SS/TUIC/Hysteria2/WireGuard/SSH/REALITY | via sing-box | via sing-box | via cores | **all ten parsed + emitted (done): VLESS/VMess/Trojan/SS/TUIC/Hysteria2/AnyTLS/WireGuard/SSH/SOCKS5** |
| Node handling | groups, delay test, URL test | profiles + groups | selector groups, URL test | simple list | search/sort-by-delay, streamed 32-way delay test, auto urltest outbound |
| TUN / system proxy | both | both | both | both | both (TUN needs core bridge) |
| Per-app proxy | yes (Android) | — | yes (Android) | — | Android app picker + TUN include/exclude package (done) |
| Routing rules editor | yes | partial | full (clash-api) | — | M4 (start: private-IPs-direct + final) |
| Dashboard | connection stats | clash-api views | clash-api dashboard | minimal | **Live tab (done): per-connection table + close actions via the Clash API the config already emits (127.0.0.1:9090)** |
| Unblocker (Warp/Psiphon) + 1.1.1.1 DNS-only mode | built-in ("broken switch"); 1.1.1.1 app has DNS-only + WARP modes | — | — | — | **done at config level** — WARP (register/wgcf paste/license), Warp-only, Psiphon SOCKS chain; engine-side: WARP none (upstream wireguard), Psiphon sidecar (see PLATFORM_CORE.md) |
| Routing | rules editor, region bypass | partial | full (clash-api) | — | **ad-block + region bypass (ir/cn/ru) done**; per-domain editor M4 |
| Extras | multi-language, themes | — | hot profile reload | free-server discovery | copy-live-config, log filter, auto-update by panel header, share-link export |

## What we deliberately take

- **From Hiddify**: the five-platform Flutter ambition; panel-header metadata handling; "the subscription is the primary object" mental model; the **unblocker chain** (WARP / Psiphon behind a blocked proxy) — reimplemented with upstream `detour` chains instead of a core fork.
- **From Singcast**: Flutter + customized-core split (we keep the core *unmodified* — simpler licensing and upgrades).
- **From sing-box official clients**: the selector/urltest config shape, clash-api for stats, strict channel contract between UI and core.
- **From Kumo**: one-tap minimalism for the default path — Connect button and current-node tile are the first screen, everything else is one tab away.

## What we deliberately drop

- Built-in free-server discovery (Kumo) — a client app shipping other people's credentials is a liability.
- Protocol plugins/forks of the core — upstream dependency only.
- Copying any of their UI code — this app's design system is defined in [DESIGN.md](DESIGN.md) and written from scratch.

## Milestones where features land

See [ROADMAP.md](ROADMAP.md): M1 desktop core · M2 Android · M3 iOS/macOS · M4 rules editor + per-app proxy (dashboard done) · M5 release engineering.
