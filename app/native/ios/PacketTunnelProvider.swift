// Strata — Packet Tunnel Provider (iOS/macOS, milestone M3).
//
// Runs the sing-box core (libbox.xcframework) inside the Network Extension.
// Call sequence mirrors SagerNet/sing-box-for-apple (GPL-3.0), reduced to
// connect/disconnect:
//   LibboxSetup → LibboxNewCommandServer → start → startOrReloadService(config)
// and stopTunnel → closeService.
//
// The config JSON arrives in the tunnel options under "configContent" — the
// app side packs it into a NETunnelProviderProtocol (see native/ios/
// INTEGRATION.md). Status is reported back to the app through the App Group
// UserDefaults ("strata.shared"), which the runner channel can poll; the
// command-socket upgrade path is described in the integration guide.
//
// TARGETS: Packet Tunnel Provider extension; needs the Network Extensions
// entitlement + App Groups (group.strata.shared) + Libbox.xcframework
// embedded in BOTH the app and the extension.
import Foundation
import Libbox
import NetworkExtension
import os.log

class PacketTunnelProvider: NEPacketTunnelProvider, LibboxPlatformInterfaceProtocol, LibboxCommandServerHandlerProtocol {

    private static let logger = Logger(category: "StrataTunnel")
    static let appGroup = "group.strata.shared"

    private let stateLock = NSLock()
    private var storedCommandServer: LibboxCommandServer?
    var commandServer: LibboxCommandServer? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return storedCommandServer }
        set { stateLock.lock(); defer { stateLock.unlock() }; storedCommandServer = newValue }
    }

    private var networkSettings: NEPacketTunnelNetworkSettings?

    override func startTunnel(options startOptions: [String: NSObject]?) async throws {
        Self.logger.info("start tunnel")
        let basePath = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroup,
        )?.path ?? NSTemporaryDirectory()
        let workingPath = NSTemporaryDirectory()
        let tempPath = NSTemporaryDirectory()

        guard let configContent = startOptions?["configContent"] as? String else {
            throw TunnelError("(packet-tunnel) missing configContent in tunnel options")
        }

        let setup = LibboxSetupOptions()
        setup.basePath = basePath
        setup.workingPath = workingPath
        setup.tempPath = tempPath
        setup.logMaxLines = 3000
        setup.debug = false
        setup.crashReportSource = "NetworkExtension"
        setup.appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        setup.appMarketingVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

        var setupError: NSError?
        LibboxSetup(setup, &setupError)
        if let setupError { throw setupError }

        let platformInterface = PlatformInterfaceBridge(provider: self)
        commandServer = LibboxNewCommandServer(platformInterface, platformInterface, &setupError)
        if let setupError { throw setupError }
        try commandServer?.start()

        reportStatus("connecting")
        try commandServer?.startOrReloadService(configContent, options: LibboxOverrideOptions())
        reportStatus("connected")
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {
        Self.logger.info("stop tunnel (reason \(reason.rawValue))")
        reportStatus("disconnecting")
        do {
            try commandServer?.closeService()
        } catch {
            Self.logger.error("closeService: \(error.localizedDescription, privacy: .public)")
        }
        commandServer = nil
        reportStatus("disconnected")
    }

    private func reportStatus(_ name: String) {
        let defaults = UserDefaults(suiteName: Self.appGroup)
        defaults?.set(name, forKey: "core.status")
    }

    private func reportLog(_ level: String, _ message: String) {
        let defaults = UserDefaults(suiteName: Self.appGroup)
        defaults?.set(["\(level)", message], forKey: "core.lastLog")
    }

    struct TunnelError: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = text }
    }

    // ---- LibboxPlatformInterfaceProtocol ------------------------------------

    fileprivate class PlatformInterfaceBridge: NSObject, LibboxPlatformInterfaceProtocol {
        weak var provider: PacketTunnelProvider?
        init(provider: PacketTunnelProvider) { self.provider = provider }

        func openTun(_ options: LibboxTunOptionsProtocol?, ret0_: UnsafeMutablePointer<Int32>?) throws {
            guard let options, let ret0_ else {
                throw PacketTunnelProvider.TunnelError("(packet-tunnel) openTun: nil options/ret")
            }
            guard let provider = provider else {
                throw PacketTunnelProvider.TunnelError("(packet-tunnel) provider gone")
            }
            let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
            settings.mtu = NSNumber(value: options.getMTU())

            var ipv4Address: [String] = []
            var ipv4Mask: [String] = []
            let ipv4Iterator = options.getInet4Address()!
            while ipv4Iterator.hasNext() {
                let prefix = ipv4Iterator.next()!
                ipv4Address.append(prefix.address())
                ipv4Mask.append(prefix.mask())
            }
            var ipv6Address: [String] = []
            var ipv6Prefixes: [NSNumber] = []
            let ipv6Iterator = options.getInet6Address()!
            while ipv6Iterator.hasNext() {
                let prefix = ipv6Iterator.next()!
                ipv6Address.append(prefix.address())
                ipv6Prefixes.append(NSNumber(value: prefix.prefix()))
            }
            if !ipv4Address.isEmpty {
                let ipv4 = NEIPv4Settings(addresses: ipv4Address, subnetMasks: ipv4Mask)
                var routes: [NEIPv4Route] = []
                let routeIterator = options.getInet4RouteAddress()!
                while routeIterator.hasNext() {
                    let prefix = routeIterator.next()!
                    routes.append(NEIPv4Route(destinationAddress: prefix.address(), destinationSubnetMask: prefix.mask()))
                }
                if routes.isEmpty {
                    routes = [NEIPv4Route.default()]
                }
                ipv4.includedRoutes = routes
                settings.ipv4Settings = ipv4
            }
            if !ipv6Address.isEmpty {
                let ipv6 = NEIPv6Settings(addresses: ipv6Address, networkPrefixLengths: ipv6Prefixes)
                var routes: [NEIPv6Route] = []
                let routeIterator = options.getInet6RouteAddress()!
                while routeIterator.hasNext() {
                    let prefix = routeIterator.next()!
                    routes.append(NEIPv6Route(destinationAddress: prefix.address(), destinationNetworkPrefixLength: NSNumber(value: prefix.prefix())))
                }
                if routes.isEmpty {
                    routes = [NEIPv6Route.default()]
                }
                ipv6.includedRoutes = routes
                settings.ipv6Settings = ipv6
            }
            if options.getAutoRoute(), options.getDNSMode()!.value != LibboxDNSModeDisabled {
                var dnsServers: [String] = []
                let dnsIterator = try options.getDNSServerAddress()
                while dnsIterator.hasNext() {
                    dnsServers.append(dnsIterator.next())
                }
                if !dnsServers.isEmpty {
                    settings.dnsSettings = NEDNSSettings(servers: dnsServers)
                }
            }

            provider.networkSettings = settings
            try awaitWithBlockingContinuation { continuation in
                provider.setTunnelNetworkSettings(settings) { error in
                    continuation.resume(with: error.map { Result<Void, Error>.failure($0) } ?? .success(()))
                }
            }

            // The classic NetworkExtension bridge: libbox talks raw packets
            // over the packet flow's socket fd. Falls back to libbox's own
            // polling helper on iOS versions where KVO is unavailable.
            if let tunFd = provider.packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32 {
                ret0_.pointee = tunFd
                return
            }
            let tunFd = LibboxGetTunnelFileDescriptor()
            if tunFd != -1 {
                ret0_.pointee = tunFd
            } else {
                throw PacketTunnelProvider.TunnelError("(packet-tunnel) missing file descriptor")
            }
        }

        func closeTun() throws {
            provider?.networkSettings = nil
        }

        func usePlatformAutoDetectControl() -> Bool { false }

        func autoDetectControl(_ fd: Int32) throws {}

        func findConnectionOwner(_ ipProtocol: Int32, sourceAddress: String?, sourcePort: Int32, destinationAddress: String?, destinationPort: Int32) throws -> LibboxConnectionOwner {
            throw PacketTunnelProvider.TunnelError("(packet-tunnel) connection owner unsupported on iOS")
        }

        func writeLog(_ message: String?) {
            PacketTunnelProvider.logger.info("\(message ?? "", privacy: .public)")
            provider?.reportLog("info", message ?? "")
        }

        func startDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
            interfaceListener = listener
            interfaceMonitor = NWPathMonitor()
            interfaceMonitor!.pathUpdateHandler = { [weak self] path in
                guard let self, let listener = self.interfaceListener else { return }
                listener.updateDefaultInterface(self.describe(path), -1, path.isExpensive, path.isConstrained)
            }
            interfaceMonitor!.start(queue: DispatchQueue(label: "strata.path.monitor"))
        }

        func closeDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
            interfaceMonitor?.cancel()
            interfaceMonitor = nil
            interfaceListener = nil
        }

        private var interfaceMonitor: NWPathMonitor?
        private var interfaceListener: LibboxInterfaceUpdateListenerProtocol?

        private func describe(_ path: NWPath) -> String {
            path.availableInterfaces.first { $0.name == path.boundInterfaceName }?.name ?? ""
        }

        func getInterfaces() throws -> LibboxNetworkInterfaceIteratorProtocol {
            var interfaces: [LibboxNetworkInterface] = []
            var ifaddr: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
                return InterfaceIterator(interfaces)
            }
            defer { freeifaddrs(ifaddr) }
            for ptr in UnsafeSequence(first) {
                guard let addr = ptr.pointee.ifa_addr else { continue }
                let family = addr.pointee.sa_family
                guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }
                let box = LibboxNetworkInterface()
                box.name = String(cString: ptr.pointee.ifa_name)
                box.index = UInt32(if_nametoindex(ptr.pointee.ifa_name))
                box.flags = Int32(ptr.pointee.ifa_flags)
                box.metered = false
                interfaces.append(box)
            }
            return InterfaceIterator(interfaces)
        }

        struct UnsafeSequence: Sequence, IteratorProtocol {
            var current: UnsafeMutablePointer<ifaddrs>?
            init(_ start: UnsafeMutablePointer<ifaddrs>) { current = start }
            mutating func next() -> UnsafeMutablePointer<ifaddrs>? {
                let here = current
                current = here?.pointee.ifa_next
                return here
            }
        }

        class InterfaceIterator: LibboxNetworkInterfaceIteratorProtocol {
            private var list: [LibboxNetworkInterface]
            private var index = 0
            init(_ list: [LibboxNetworkInterface]) { self.list = list }
            func hasNext() -> Bool { index < list.count }
            func next() -> LibboxNetworkInterface? {
                defer { index += 1 }
                return index < list.count ? list[index] : nil
            }
        }

        func underNetworkExtension() -> Bool { true }

        func includeAllNetworks() -> Bool { false }

        func clearDNSCache() {}

        func readWIFIState() -> LibboxWIFIState? { nil }

        func connectSSHAgent(_ ret0_: UnsafeMutablePointer<Int32>?) throws {}

        func serviceStop() throws {}

        func serviceReload() throws {}

        func getSystemProxyStatus() throws -> LibboxSystemProxyStatus {
            LibboxSystemProxyStatus()
        }

        func setSystemProxyEnabled(_ isEnabled: Bool) throws {}

        func triggerNativeCrash() throws {}

        func writeDebugMessage(_ message: String?) {
            PacketTunnelProvider.logger.debug("\(message ?? "", privacy: .public)")
        }

        func send(_ notification: LibboxNotification?) throws {}

        func cancelNotification(_ identifier: String?, typeID _: Int32) throws {}
    }
}
