# Architecture

## Layers

```
┌──────────────────────────────────────────────────────────────┐
│ Flutter UI (one codebase, five platforms)                    │
│   screens/  home · nodes · feeds · logs · settings           │
│   theme.dart (design tokens) · widgets.dart                  │
├──────────────────────────────────────────────────────────────┤
│ AppState (ChangeNotifier + SharedPreferences)                │
│   profiles, nodes, selection, logs, settings                 │
├───────────────────────────────┬──────────────────────────────┤
│ pure Dart core                │ core abstraction             │
│   parser.dart  (fetch/parse)  │   core.dart                  │
│   config.dart  (sing-box JSON)│   ProxyCore interface        │
│   latency.dart (TCP tests)    │   NativeProxyCore ⇄ Loopback │
└───────────────────────────────┴──────────────────────────────┘
             │                               │ MethodChannel/EventChannel
             ▼                               ▼ `strata.core` / `strata.core/events`
┌──────────────────────────────────────────────────────────────┐
│ Native platform side (per-OS, documented in PLATFORM_CORE.md)│
│   Android/iOS: libbox inside VpnService / PacketTunnelProvider│
│   Win/Linux/macOS: sing-box binary as child process           │
└──────────────────────────────────────────────────────────────┘
```

## Data flow

1. **Subscription in.** `parser.fetchSubscription()` (dart:io HttpClient, timeouts on connect and read) → `parseSubscriptionMeta()` picks up panel headers → `parseSubscription()` walks the links.
2. **Nodes stored.** `AppState.refreshActive()` replaces the node list, drops dead selections, persists profiles (not node payloads — nodes re-fetch at startup; keeps SharedPreferences small even for 5k+ nodes).
3. **User acts.** Selection is a plain node id; latency results stream into a `Map<String, int?>` (runtime-only, never persisted).
4. **Config out.** `config.buildSingboxConfigJson()` renders the full sing-box document: TUN/mixed inbounds, `selector` (default = selected node) + `urltest` ("auto"), one outbound per node, DNS (DoH via proxy, local fallback), route rules (sniff, DNS hijack, private IPs direct), Clash API for the dashboard.
5. **Core runs.** `ProxyCore.start(configJson)` — loopback in dev, native later. Events (status/stats/log) stream back and drive the UI.

## Design decisions

- **sing-box is a dependency, not a fork.** We never copy Hiddify/Singcast/sing-box client code (their UIs, parsers, services). We consume the upstream core the same way a browser consumes a rendering engine. Upstream protocol fixes arrive by version bump, not by rebase pain.
- **Pure-Dart inner core.** models/parser/config/latency import nothing but `dart:*`. That keeps them unit-testable outside Flutter (`scripts/selfcheck.dart`, plain `dart` VM) and portable into future CLI tooling.
- **No state-management framework.** One `ChangeNotifier` + `InheritedNotifier` covers the app's scale. If node-list virtualization or per-app routing state grows complex, the interface stays the same and the implementation can move to riverpod without touching the UI contract.
- **One dependency** (`shared_preferences`) instead of five. `http` is unnecessary: dart:io's HttpClient does subscriptions with timeouts. Fewer packages = fewer supply-chain surprises for a security-sensitive app.
- **Parser-first robustness.** Real subscriptions are messy (observed in the source feed that drove this scaffold: empty `fp=`, ALPN values with spaces, unicode host headers, 5,665 links, duplicated names). Parsing is defensive line-by-line: bad line = skipped, never fatal; duplicates collapse on `protocol|host|port|credential`.
- **Tag uniqueness at config build time.** sing-box requires unique outbound tags; feeds regularly ship 50× "Node 01". The builder dedupes (`Same 2`, `Same 3`, …) before emitting.

## Risks / known trade-offs

- Config schema targets sing-box **1.14.x** (migrated 2026-12-03, validated against 1.14.7 — typed DNS servers, `default_domain_resolver`, eager credential validation). Bundled cores must stay on 1.14.x.
- Selection is stored per node id while the config stores a stable tag (`name#id8`, FNV-1a of the id — done in M1), so colliding display names and subscription reshuffles cannot repoint the selection.
- `SharedPreferences` on 5,665-node feeds is fine (we persist profiles only), but per-app routing lists (M4) will need SQLite — planned as `drift` then.
