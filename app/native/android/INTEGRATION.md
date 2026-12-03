# Strata Android — wiring the native core (milestone M2)

One-time steps to turn the Flutter scaffold into a working Android VPN app.
After step 6 the app connects for real: the generated sing-box config JSON
(app/lib/config.dart) is handed to libbox inside StrataCoreService.

## 1. Generate the platform runner

```bash
cd app
flutter create . --project-name strata --org app.strata \
  --platforms=android,ios,windows,macos,linux
```

`--org app.strata` makes the Kotlin package `app.strata.strata` (what the
sources below assume). Different org? Adjust the `package` line in each
Kotlin file and the manifest `android:name`.

## 2. Copy the Kotlin sources into the runner

```bash
mkdir -p android/app/src/main/kotlin/app/strata/strata
cp native/android/src/main/kotlin/app/strata/strata/*.kt \
   android/app/src/main/kotlin/app/strata/strata/
```

- `MainActivity.kt` **replaces** the `MainActivity.kt` flutter create generated
  (same class name, same file location).
- `StrataCoreService.kt`, `LocalResolver.kt`, `DefaultNetworkMonitor.kt` are new.

## 3. Build the libbox AAR (needs Go; one command block)

```bash
go install golang.org/x/mobile/cmd/gomobile@latest
go install golang.org/x/mobile/cmd/gobind@latest
gomobile init
git clone --depth 1 --branch v1.14.7 https://github.com/SagerNet/sing-box
cd sing-box
gomobile bind -v -target android -androidapi 24 -o libbox.aar ./experimental/libbox
```

## 4. Install the AAR

```bash
mkdir -p android/app/libs
cp libbox.aar android/app/libs/
```

Then in `android/app/build.gradle` add:

```gradle
dependencies {
    implementation files('libs/libbox.aar')
    implementation 'org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1'
}
```

(kotlinx-coroutines is used by LocalResolver; libbox itself needs nothing
else.)

## 5. Merge the manifest additions

Add the permissions + `<service>` block from
`native/android/AndroidManifest-additions.xml` into
`android/app/src/main/AndroidManifest.xml` (inside `<manifest>` /
`<application>` respectively). The flutter template already ships
`android.permission.INTERNET`; no need to duplicate it.

## 6. Run

```bash
flutter run
```

First connect: the app shows the system VPN consent dialog, then the tunnel
starts. Logs, traffic stats (1 Hz) and status all flow through
`strata.core/events` — the Logs screen shows them.

## Troubleshooting

- **Compile error "is not abstract and does not override abstract member"** —
  libbox's `PlatformInterface` grows between versions (these sources were
  drafted against the v1.11.x API; the v1.14.x AAR may add members). Add the
  missing members as stub overrides, mirroring what Kumo/sing-box-for-android
  do for them.
- **`error: android: missing vpn permission` in the log** — the consent dialog
  was not confirmed; reconnect.
- **Notifications blocked (Android 13+)** — the foreground notification is
  required for the service; grant notification permission on first prompt.
- **Battery**: report/optimization issues are the classic VPN-app review
  complaint; consider `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` only if needed
  (SFA does), not by default.

## What is NOT in this milestone

- Per-app proxy UI (the service already honors include/exclude packages from
  the TunOptions when the config builder emits them).
- SSID-based rules (needs location permission + UI).
- Kill-switch ("block traffic when the core dies") — SFA's empty-VPN trick,
  planned as a settings toggle after M2 validation.
- iOS/macOS: see `native/ios/` (M3).
