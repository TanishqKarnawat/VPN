# Start here

This is **Strata** — a cross-platform proxy client on a sing-box core. You
have the complete source: Flutter UI, subscription parser, config builder,
core bridges, tests, CI — all passing. This file gets you from unzip to a
running app in about five minutes.

## 1. Prerequisites

- **Flutter SDK (stable channel)** — you already have it if the VS Code
  Flutter extension is installed (`flutter --version` in a terminal to confirm).
- Nothing else for building and testing. A [sing-box](https://github.com/SagerNet/sing-box/releases)
  binary is only needed for real desktop connections (see §4).

## 2. Run

This archive ships `app/` **with the platform folders included** (`windows/`,
`android/`, `ios/`, `macos/`, `linux/`), so a checkout is buildable as-is:

```bash
cd app
flutter pub get
flutter test          # should print: All tests passed!
flutter run -d windows   # or macos / linux / your device id
```

If you ever start from a source-only snapshot (no platform folders),
regenerate them first with `flutter create . --project-name strata --org
app.strata --platforms=windows,macos,linux,android,ios`.

In VS Code: File → Open Folder → `strata`, then run those commands in the
integrated terminal (open it with `` Ctrl+` ``). First build takes a few
minutes; later ones are fast.

## 3. Connect

- Paste a subscription URL on the **Feeds** screen, or add nodes by hand
  (share link or the manual form) on **Nodes**.
- Pick a node, hit **Connect**. TUN is on by default (desktop TUN needs
  admin/root — see §4 for the no-admin path).

## 4. Desktop: put a sing-box binary in place

The desktop core runs the official sing-box binary as a child process. Get
**sing-box 1.14.x** (e.g. the 1.14.7 build from the releases page above) and either:

- put it on your `PATH`, **or**
- set `STRATA_SINGBOX_BIN` to its full path before launching the app, **or**
- use it without admin rights: turn **TUN off** in Settings — the app then
  proxies via the mixed inbound on port 2080 and (with "system proxy" on,
  the default) points your OS proxy settings at it automatically.

**TUN adapter busy?** If a start fails with `The object already exists`,
another core still holds the TUN adapter — usually a sing-box orphaned by a
previous run. Strata reaps it automatically before every start (pid guard
file + a Windows job object that kills the core when the app dies), so just
hit **Retry**; if something else still holds it, end `sing-box.exe` in Task
Manager first. When the leftover core cannot be stopped from a non-elevated
instance, the error now says so and names the fix (admin restart).

**Status honesty**: the Home screen's Connected badge no longer depends on
the core's startup log alone. Strata marks the tunnel connected when the
Clash API answers, when the core prints its ready line, or — as a last
resort — when the core process is demonstrably still running after 10s
(a startup failure always exits within a second, so a running core IS
tunneling). The old behavior could show an error while traffic was already
flowing through the tunnel.

## 5. Verify outside Flutter (optional)

```bash
cd scripts
dart pub get
dart selfcheck.dart    # 70 checks, no Flutter needed
# with a sing-box binary: full end-to-end core smoke test
STRATA_SINGBOX_BIN=/path/to/sing-box dart smoke_core.dart
```

## 6. Performance on Windows

- **`flutter run` builds debug binaries**: JIT, assertions, no AOT — window
  dragging and animations will always feel rougher there. For daily use
  build once and run the real thing:

  ```bash
  flutter build windows --release
  # → app\build\windows\x64\runner\Release\strata.exe
  ```

- **Renderer**: Strata's Windows runner pins the renderer to **Skia**. Flutter
  3.47 made Impeller the desktop default, but Impeller on Windows still has a
  heavy frame-rate cost (upstream: flutter/flutter#191353) — visible as jank
  while dragging the window. To try Impeller anyway, opt in on the command
  line: `flutter run -d windows -- --impeller` or `strata.exe --impeller`.
  Flip the default back by deleting the impeller block in
  `app/windows/runner/main.cpp` once upstream fixes it.

## 7. Where to read more

- `README.md` — what the app does, feature map.
- `docs/ROADMAP.md` — milestone status (M1 done except on-device checks;
  Android sources ready in `app/native/android/`).
- `docs/PLATFORM_CORE.md` — the libbox/gomobile recipe for the Android APK.
- `.github/workflows/ci.yml` — CI runs the same gates you just ran.
