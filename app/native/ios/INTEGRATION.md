# Strata iOS/macOS — the Network Extension (milestone M3)

Slowest, most gated platform: Apple requires an Apple Developer Program
membership, the Network Extensions entitlement, and a VPN declaration in App
Store review. Everything here needs a Mac with Xcode to validate — treat it
as the reviewed starting point, not a finished port.

## 1. Build the libbox xcframework (needs Go + a Mac)

```bash
go install golang.org/x/mobile/cmd/gomobile@latest
go install golang.org/x/mobile/cmd/gobind@latest
gomobile init
git clone --depth 1 --branch v1.14.7 https://github.com/SagerNet/sing-box
cd sing-box
gomobile bind -v -target ios,iossimulator -o Libbox.xcframework ./experimental/libbox
```

## 2. Create the Packet Tunnel Provider target

In Xcode (after `flutter create` generated `ios/Runner.xcworkspace`):

1. File → New → Target → **Packet Tunnel Provider**; name it `StrataTunnel`.
2. Replace the generated `PacketTunnelProvider.swift` with
   `native/ios/PacketTunnelProvider.swift`.
3. Embed `Libbox.xcframework` into **both** the Runner and StrataTunnel
   targets (General → Frameworks, Libraries, and Embedded Content).
4. Entitlements for BOTH targets:
   - `com.apple.developer.networking.networkextension`
     = `packet-tunnel-provider`
   - App Groups = `group.strata.shared`
   - (App target also needs Personal VPN if you surface that UI.)
5. Info.plist of the extension: `NSExtensionPointIdentifier` =
   `com.apple.networkextension.packet-tunnel` (Xcode templates this).

## 3. App-side channel (Runner)

The Dart side speaks `strata.core` / `strata.core/events` (see
`app/lib/core.dart`). Implement `configureFlutterEngine`-equivalent in
`ios/Runner/AppDelegate.swift`:

```swift
let controller = window?.rootViewController as! FlutterViewController
let channel = FlutterMethodChannel(name: "strata.core", binaryMessenger: controller.binaryMessenger)
channel.setMethodCallHandler { call, result in
    switch call.method {
    case "start":
        let config = (call.arguments as? [String: Any])?["config"] as? String ?? ""
        StrataTunnelManager.shared.start(config: config) { error in result(error.map { .init(code: "start-failed", message: $0.localizedDescription) } ?? .success(nil)) }
    case "stop":
        StrataTunnelManager.shared.stop { _ in result(.success(nil)) }
    default: result(FlutterMethodNotImplemented)
    }
}
```

`StrataTunnelManager` wraps the standard `NETunnelProviderManager` dance:
load all managers → create a `NETunnelProviderProtocol` with
`providerBundleIdentifier` = the extension's bundle id and
`providerConfiguration = ["configContent": config]` → `saveToPreferences` →
`session.startActivity()`; stop = `session.stopActivity()`. Status comes back
by observing the manager's `connection.status` (KVO) plus the
`group.strata.shared` UserDefaults keys the extension writes
(`core.status`, `core.lastLog`) — push them into the
`strata.core/events` EventChannel with a 1 s timer, or upgrade to the
command socket below.

## 4. Validate on device

Same checklist as docs/PLATFORM_CORE.md §Verification: connect within 5 s,
stats tick ≥ 1 Hz, stop closes the tunnel, app kill stops traffic (iOS kills
the extension automatically).

## Known simplifications (vs sing-box-for-apple)

- Status/log flow via App Group UserDefaults instead of the mach-service
  command socket — good enough for validation, upgrade before shipping
  (see `sing-box-for-apple` `Library/CommandClient`).
- `getInterfaces()` returns raw getifaddrs entries without DNS-server /
  metered metadata; libbox tolerates it for validation, complete it before
  shipping.
- No per-app proxy, no SSID rules, no system-proxy (macOS) support yet.
