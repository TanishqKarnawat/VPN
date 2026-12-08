import Flutter
import NetworkExtension
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var tunnelBridge: StrataTunnelBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let messenger = engineBridge.pluginRegistry
        .registrar(forPlugin: "StrataCore")?
        .messenger() {
      tunnelBridge = StrataTunnelBridge(messenger: messenger)
    }
  }
}

/// Bridges Dart's `strata.core` and `strata.core/events` channels to iOS
/// `NETunnelProviderManager` (`StrataTunnel` Packet Tunnel extension).
private final class StrataTunnelBridge: NSObject, FlutterStreamHandler {
  private static let appGroup = "group.strata.shared"

  private let methodChannel: FlutterMethodChannel
  private let eventChannel: FlutterEventChannel
  private var eventSink: FlutterEventSink?
  private var statusObserver: NSObjectProtocol?
  private var pollTimer: Timer?
  private var startedAt: Date?
  private var lastLoggedMessage: String?

  init(messenger: FlutterBinaryMessenger) {
    methodChannel = FlutterMethodChannel(
      name: "strata.core",
      binaryMessenger: messenger
    )
    eventChannel = FlutterEventChannel(
      name: "strata.core/events",
      binaryMessenger: messenger
    )
    super.init()
    eventChannel.setStreamHandler(self)
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
  }

  deinit {
    stopObserving()
  }

  private var tunnelBundleId: String {
    let base = Bundle.main.bundleIdentifier ?? "app.strata.strata"
    return "\(base).tunnel"
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      let args = call.arguments as? [String: Any]
      let config = args?["config"] as? String ?? ""
      if config.isEmpty {
        result(FlutterError(
          code: "invalid-args",
          message: "Missing sing-box config payload",
          details: nil
        ))
        return
      }
      startTunnel(config: config, result: result)
    case "stop":
      stopTunnel(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startTunnel(config: String, result: @escaping FlutterResult) {
    emitStatus("connecting")
    loadOrCreateManager { [weak self] manager, error in
      guard let self else { return }
      if let error {
        self.emitLog("error", "load VPN profile failed: \(error.localizedDescription)")
        self.emitStatus("error")
        result(FlutterError(
          code: "start-failed",
          message: error.localizedDescription,
          details: nil
        ))
        return
      }
      guard let manager else {
        self.emitStatus("error")
        result(FlutterError(
          code: "start-failed",
          message: "NETunnelProviderManager unavailable",
          details: nil
        ))
        return
      }

      let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol)
        ?? NETunnelProviderProtocol()
      proto.providerBundleIdentifier = self.tunnelBundleId
      proto.serverAddress = "Strata"
      proto.providerConfiguration = ["configContent": config]

      manager.protocolConfiguration = proto
      manager.localizedDescription = "Strata"
      manager.isEnabled = true

      manager.saveToPreferences { [weak self] saveError in
        guard let self else { return }
        if let saveError {
          self.emitLog("error", "save VPN profile failed: \(saveError.localizedDescription)")
          self.emitStatus("error")
          result(FlutterError(
            code: "start-failed",
            message: saveError.localizedDescription,
            details: nil
          ))
          return
        }
        manager.loadFromPreferences { [weak self] reloadError in
          guard let self else { return }
          if let reloadError {
            self.emitLog("error", "reload VPN profile failed: \(reloadError.localizedDescription)")
            self.emitStatus("error")
            result(FlutterError(
              code: "start-failed",
              message: reloadError.localizedDescription,
              details: nil
            ))
            return
          }
          do {
            try (manager.connection as? NETunnelProviderSession)?.startTunnel(
              options: ["configContent": config as NSString]
            )
            self.startedAt = Date()
            result(nil)
          } catch {
            self.emitLog("error", "startTunnel failed: \(error.localizedDescription)")
            self.emitStatus("error")
            result(FlutterError(
              code: "start-failed",
              message: error.localizedDescription,
              details: nil
            ))
          }
        }
      }
    }
  }

  private func stopTunnel(result: @escaping FlutterResult) {
    emitStatus("disconnecting")
    NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, _ in
      guard let self else { return }
      if let manager = managers?.first {
        manager.connection.stopVPNTunnel()
      }
      self.startedAt = nil
      self.emitStatus("disconnected")
      result(nil)
    }
  }

  private func loadOrCreateManager(
    completion: @escaping (NETunnelProviderManager?, Error?) -> Void
  ) {
    NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
      if let error {
        completion(nil, error)
        return
      }
      if let existing = managers?.first(where: {
        ($0.protocolConfiguration as? NETunnelProviderProtocol)?
          .providerBundleIdentifier == self?.tunnelBundleId
      }) ?? managers?.first {
        completion(existing, nil)
        return
      }
      completion(NETunnelProviderManager(), nil)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    startObserving()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    stopObserving()
    return nil
  }

  private func startObserving() {
    stopObserving()
    statusObserver = NotificationCenter.default.addObserver(
      forName: .NEVPNStatusDidChange,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      if let conn = notification.object as? NEVPNConnection {
        self?.emitNEStatus(conn.status)
      }
    }
    pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      self?.pollSharedState()
    }
    NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, _ in
      if let status = managers?.first?.connection.status {
        self?.emitNEStatus(status)
      }
    }
  }

  private func stopObserving() {
    if let statusObserver {
      NotificationCenter.default.removeObserver(statusObserver)
      self.statusObserver = nil
    }
    pollTimer?.invalidate()
    pollTimer = nil
  }

  private func pollSharedState() {
    let defaults = UserDefaults(suiteName: Self.appGroup)
    if let pair = defaults?.stringArray(forKey: "core.lastLog"),
       pair.count >= 2 {
      let key = "\(pair[0]):\(pair[1])"
      if key != lastLoggedMessage {
        lastLoggedMessage = key
        emitLog(pair[0], pair[1])
      }
    }
    if let startedAt {
      let uptimeSec = Int(Date().timeIntervalSince(startedAt))
      DispatchQueue.main.async { [weak self] in
        self?.eventSink?([
          "type": "stats",
          "up": 0,
          "down": 0,
          "connections": 0,
          "uptime": max(0, uptimeSec),
        ])
      }
    }
  }

  private func emitNEStatus(_ status: NEVPNStatus) {
    let mapped: String
    switch status {
    case .connecting, .reasserting:
      mapped = "connecting"
    case .connected:
      if startedAt == nil { startedAt = Date() }
      mapped = "connected"
    case .disconnecting:
      mapped = "disconnecting"
    case .disconnected, .invalid:
      startedAt = nil
      mapped = "disconnected"
    @unknown default:
      mapped = "disconnected"
    }
    emitStatus(mapped)
  }

  private func emitStatus(_ value: String) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(["type": "status", "value": value])
    }
  }

  private func emitLog(_ level: String, _ message: String) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(["type": "log", "level": level, "message": message])
    }
  }
}
