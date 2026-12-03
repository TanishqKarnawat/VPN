# Android core build

The Flutter Android runner and native VPN service are wired in `app/android`.
The `libbox.aar` is generated locally and ignored by Git because it contains
native binaries.

Requirements: Flutter, Android SDK with an NDK installed, Go, and Git. The
build script pins sing-box v1.14.7, the SagerNet gomobile fork v0.1.13, and
Go 1.26.11. Go downloads that toolchain automatically if needed.

From the repository root on Windows:

```powershell
./scripts/build_android_libbox.ps1
cd app
flutter build apk --debug
```

The default AAR contains all Android ABIs. For a faster arm64 device build,
pass `-Target android/arm64`. Then use `flutter install` or install
`app/build/app/outputs/flutter-apk/app-debug.apk` with ADB. The first Connect
shows Android's VPN consent prompt.

The Kotlin sources in `app/android/app/src/main/kotlin/app/strata/strata` are
canonical. The copies under `app/native/android/src` track them for the
platform core reference documentation.

The phone test on 2026-12-04 confirmed the VPN service connects and
disconnects on Android 16. The test Wi-Fi intercepted TLS to `1.1.1.1` with
a certificate for `172.16.12.1`, so DNS-only resolution could not be
validated on that network. Do not bypass certificate checks to hide this.
