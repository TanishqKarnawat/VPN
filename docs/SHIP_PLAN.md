# Ship plan — how Strata actually ships

Ordered runbook. Phase 1 is the critical path; phases 2–4 can start in parallel.

## Phase 0 — Repo hygiene (before any binary ships)
1. **License.** Strata ships under GPL-3.0-or-later. Include the applicable license and source information with distributed core builds.
2. Repo structure freeze: `app/` (Flutter), `docs/`, `scripts/`, CI. Rename/brand check against the SFA extra terms (no name reuse — Strata is clean).
3. Tag `v0.1.0-alpha` off the current state so there's a reproducible starting point.

## Phase 1 — Core bridge (the only blocker)

> **Status (2026-12-05):** Android 16 has passed real feed import, IIITN Wi-Fi
> Chrome HTTPS through the VPN, automatic recovery from a failed selector,
> mobile-data proxy and DNS-only traffic, live WARP registration, WARP-only,
> WARP-through-proxy, and background use.
> Windows, Linux, and macOS runners build in CI; Linux bundles sing-box and
> Linux/macOS real-core smoke tests pass. Windows/macOS core bundling, desktop
> installers, privileged TUN setup, and signed releases remain. iOS sources
> need Xcode integration and Apple signing on a Mac.

1. **Android first**: build `libbox` AAR with gomobile following `SagerNet/sing-box-for-android`: `VpnService` + `LoopbackDetector`, permission dialog, `start/stop` service commands bridged to our `CoreController` seam. `sing-box-for-apple` is the reference for iOS (`goyun`/Network Extension, needs Apple Developer account).
2. ~~Swap the loopback core for libbox behind the existing `core.dart` interface~~ — done in code (2026-12-03): `createCore()` picks ProcessCore (desktop) / NativeProxyCore (mobile); config JSON we already generate and test is handed straight through.
3. On-device validation checklist: real subscription fetch, campus Chrome HTTPS, Auto recovery (including Chrome reload after failover), WARP live registration, TUN start/stop, mobile-data DNS-only, and Android per-app UID allowlisting passed. Always-on starts the VPN, but a forced process kill did not trigger an observed restart on the Nothing Android 16 device; lockdown and Psiphon sidecar still need live tests.

## Phase 2 — Release engineering (CI builds)
1. **GitHub Actions** matrix (`.github/workflows/` already scaffolded):
   - Android: `flutter build apk --release` × (universal, arm64-v8a, armeabi-v7a, x86_64); sign with keystore stored as base64 secret; upload artifacts.
   - Windows: `flutter build windows` + MSIX packaging; macOS: `flutter build macos` + DMG, codesign + notarize (needs Apple Developer ID); Linux: AppImage + `.deb`.
   - Tag push → draft GitHub Release with all artifacts + SHA-256 checksums (Kumo's unsigned-binaries + checksum pattern is the baseline).
2. **iOS**: Fastlane → TestFlight → App Store review. Requires: Apple Developer Program ($99/yr), Network Extension / personal-VPN entitlement, review notes explaining proxy use. Expect 1–3 review cycles.
3. **Google Play**: VPN apps need the VPN declaration + permission usage disclosure, Data safety form, and a policy review pass. Alternatives if rejected: direct APK + GitHub.

## Phase 3 — Distribution channels (in order)
1. **GitHub Releases** (day one — no gatekeeper).
2. **Google Play** + **Microsoft Store** (Hiddify is on both; the path is proven).
3. **App Store** (iOS) — last, slowest review.
4. **F-Droid** later — requires reproducible builds; sing-box-for-android's extra terms prohibit forks *under the same name*, which doesn't affect us.

## Phase 4 — Ops
1. In-app update checker polling GitHub Releases API (opt-in).
2. Privacy policy page + telemetry decision (recommend: none by default, like Hiddify).
3. Docs site (GitHub Pages off `docs/`) + issue templates.
4. Crash reporting only via opt-in store channels.

## Honest timeline estimate
- M1 core bridge: 2–4 weeks of focused work (Android first; iOS +2–3 weeks after).
- Release engineering: 1–2 weeks, parallel to M1 late stage.
- Store reviews: days (Play, MS Store) to weeks (App Store).
- **First shippable public artifact: signed APK on GitHub Releases — gated only by Phase 1.**
