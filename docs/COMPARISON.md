# Feature comparison — Hiddify · sing-box official clients · singcast · Kumo · Strata

Sources opened 2026-12-02 (links at the bottom). "Official" = SFA (Android) / SFI (iOS) from the sing-box authors.

## The confirmed gap (why this doc exists) — and its status: **implemented 2026-12-02**

The Hiddify app guide documents **two separate buttons** on the Proxies page:
- **Delay test** — latency in ms.
- **Speed test** — measures **download and upload** speed.

But the **Auto group — the thing that "always uses the fastest config" — picks by delay only**. Sorting by download/upload speed exists, selection by measured throughput does not. The same holds for the official clients (URL-test = delay) and singcast (latency test only). **Strata's opportunity: a real throughput speedtest per node + an Auto mode that selects by measured speed.

Strata measures per-node download throughput on desktop and can use the results when connecting in Speed or Hybrid mode. Ping mode uses sing-box URLTest while connected. Hiddify also measures upload speed and documents multiple health-check URLs and failover on the first failed connection. Strata still needs those capabilities.

## Feature matrix

| Feature | Hiddify | Official (SFA/SFI) | singcast | Kumo | Strata today |
| --- | --- | --- | --- | --- | --- |
| Platforms | Android, iOS, Win, macOS, Linux, TV | Android (SFA), iOS/macOS (SFI/SFM) | Win, Linux, macOS, Android (no iOS) | Android, TV, Win, macOS, Linux | planned: same 5 via Flutter |
| Protocols | widest; sing-box fork adds AnyTLS, SSH, WG, AmneziaWG, Mieru, Tor, MASQUE WARP, TLS fragment | everything upstream sing-box supports | core-supported (README doesn't enumerate) | dual core (sing-box + Xray): + OpenVPN, AmneziaWG, SSH | **VLESS, VMess, Trojan, SS(+SSR), Reality, TUIC, Hysteria2, AnyTLS, WireGuard, SSH, SOCKS5 (done)**; AmneziaWG/MASQUE on backlog |
| Import formats | sing-box, V2Ray (base64/URI), Clash, Clash Meta; auto-update; remaining days/data | remote/local sing-box profiles | Clash, sing-box, V2Ray (yaml/json/txt/base64) | Clash, sing-box, Xray, Surge; links/QR/files | **links, base64, Clash YAML, sing-box JSON (all done)**, manual entry; sub info; QR on backlog; UA override (done, from singcast) |
| Node testing | delay test + speed test (down+up) | URL-test (delay) only | latency test only | speed tests + live speed/usage readouts | **ping latency + per-node throughput speedtest (done)** |
| Auto-select | Auto group — **by delay** | urltest group (by delay) | none advertised | fastest + auto-failover (claimed) | **Auto selection: Ping / Speed / Hybrid — the only client that selects by measured throughput (done)** |
| Sort by speed | yes (sort by download/upload speed) | no | no | live readouts | **yes — "Fastest by speed" sort (done)** |
| Unblocker/chain | Chain + WARP (WG + MASQUE via usque) + Psiphon + TLS tricks | manual config only | none advertised | WARP over WG and MASQUE | WARP (WG), Warp-only, Psiphon chain, DNS-only (1.1.1.1) |
| Per-app routing | yes (Android) | yes (tunnel + access control) | not advertised | yes | Android launchable-app picker with include/exclude TUN package lists |
| Routing rules | region rules (Iran/China/Russia…), per-site | via profile config | not advertised | direct-country rules + user rules | region bypass (Iran) + ad block; editor on backlog |
| Extras | connection sharing, send-to-TV, 30 languages, Linux Router mode | Xposed API vendored (experimental) | tray, log export, **subscription User-Agent override**, desktop core as privileged IPC process | **config collector** (public-server finder), kill switch, leak tests, widgets, CLI, sleep timer, data cap | **DNS-only mode; UA override (done); loopback-core seam** |
| License | custom (see LICENSE in repo) | GPLv3 + extra terms (no forks under same name on stores) | GPL-3.0 | GPL-3.0 | GPL-3.0-or-later |

## Borrow-list with recommendations

1. **Speedtest + select-by-speed (MUST — this round's headline).** Per-node HTTP download test through the node, then an Auto mode that ranks by measured throughput. Design note: with 5,000+ node subscriptions, speed-testing everything is impractical — use a ping prefilter, then speed-test the top N.
2. **Auto-failover.** Select Auto in Nodes and use Ping mode to let upstream sing-box reselect through periodic URL tests. Hiddify-style immediate failover and multiple test URLs remain open. Selection changes apply on the next connection. See [Hiddify URL test](https://hiddify.com/core/features/groups/urltest/) and [sing-box URLTest](https://sing-box.sagernet.org/configuration/outbound/urltest/).
3. **Subscription User-Agent override (SHOULD — cheap).** singcast's distinctive setting; one text field in Settings, passed as the fetch UA.
4. **Parser-level protocols (SHOULD).** TUIC, Hysteria2, AnyTLS, WireGuard, SSH links — parser work, testable offline.
5. **MASQUE WARP via usque (LATER).** Hiddify/Kumo both do WG + MASQUE WARP; usque is a separate Go binary — same sidecar pattern as Psiphon.
6. **TLS fragment tricks (LATER).** Hiddify's fork feature; needs forked core — post-M1.
7. **Config collector / public-server finder (NO).** Kumo ships stranger-run servers; legal and abuse surface we don't want.
8. **QR import, per-app proxy UI, rules editor (backlog unchanged).**

## Repos (for cloning / reference)

- **SagerNet/sing-box-for-android** — https://github.com/SagerNet/sing-box-for-android — *highest priority*: the exact pattern for embedding libbox with Android's VpnService (our M1).
- **SagerNet/sing-box-for-apple** — https://github.com/SagerNet/sing-box-for-apple — iOS/macOS Network Extension integration.
- **hiddify/hiddify-app** — https://github.com/hiddify/hiddify-app — UX reference: speedtest UI, auto-select, Chain, free profiles.
- **AbolDev/kumo-client** — https://github.com/AbolDev/kumo-client — GPL-3.0; speedtest/failover implementation ideas, blocklist stack.
- **mapleafgo/singcast** — https://github.com/mapleafgo/singcast — GPL-3.0; desktop core-as-IPC-process + UA override.

Strata is licensed under GPL-3.0-or-later. See the [LICENSE](../LICENSE) file.
