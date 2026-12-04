// Strata — the Android VPN core service.
//
// Hosts the sing-box core (libbox) inside a foreground VpnService. The shape
// follows SagerNet/sing-box-for-android (GPL-3.0) reduced to what a plain
// connect/disconnect needs: a CommandServer owns the Box lifecycle
// (startOrReloadService / closeService), a CommandClient streams status,
// traffic and logs at 1 Hz, and PlatformInterface wires the TUN + DNS.
//
// Flutter side: NativeProxyCore in app/lib/core.dart (channels `strata.core`
// and `strata.core/events`); the contract is docs/PLATFORM_CORE.md.
package app.strata.strata

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager.NameNotFoundException
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.system.OsConstants
import android.util.Log
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.EventChannel
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandClientHandler
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.LogIterator
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.RoutePrefix
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.io.File
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.security.KeyStore
import java.util.concurrent.Executors
import io.nekohasekai.libbox.NetworkInterface as LibboxNetworkInterface

class StrataCoreService : VpnService(), PlatformInterface, CommandServerHandler {

    companion object {
        const val ACTION_START = "app.strata.core.START"
        const val ACTION_STOP = "app.strata.core.STOP"
        const val EXTRA_CONFIG_PATH = "config_path"
        const val CONFIG_FILE_NAME = "strata-core.json"

        private const val TAG = "StrataCoreService"
        private const val NOTIFICATION_ID = 1
        private const val CHANNEL_ID = "core"
        private val ansiEscape = Regex("\u001B\\[[0-9;]*[A-Za-z]")

        /// Same-process bridge to the Flutter EventChannel. The sink belongs
        /// to the platform (main) thread — every emit posts through [main].
        @Volatile var eventSink: EventChannel.EventSink? = null
        @Volatile var currentStatusName: String = "disconnected"

        @Volatile private var live: StrataCoreService? = null
        private val main = Handler(Looper.getMainLooper())

        fun isAlwaysOnActive(): Boolean =
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && live?.isAlwaysOn == true

        fun emitStatus(name: String) {
            currentStatusName = name
            post(mapOf("type" to "status", "value" to name))
        }

        fun emitStats(up: Long, down: Long, connections: Int) {
            post(
                mapOf(
                    "type" to "stats", "up" to up, "down" to down,
                    "connections" to connections,
                ),
            )
        }

        fun emitLog(level: String, message: String) {
            post(mapOf("type" to "log", "level" to level, "message" to message))
        }

        private fun post(event: Map<String, Any>) {
            main.post { runCatching { eventSink?.success(event) } }
        }
    }

    // One worker thread: start/stop of the core are blocking calls and never
    // overlap.
    private val executor = Executors.newSingleThreadExecutor()

    private var commandServer: CommandServer? = null
    private var commandClient: CommandClient? = null
    private var tunFd: ParcelFileDescriptor? = null
    private var configPath: String? = null

    /// True between a successful core start and its stop (used to tell a
    /// user-initiated stop from a core that died on its own).
    @Volatile private var coreRunning = false

    override fun onCreate() {
        super.onCreate()
        live = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Every startForegroundService() must be answered by startForeground(),
        // even when the intent is only a stop (Android kills the app otherwise).
        startForegroundNotification()
        when (intent?.action) {
            ACTION_START -> {
                val path = intent.getStringExtra(EXTRA_CONFIG_PATH)
                if (path != null) executor.execute { startCore(path) }
            }
            ACTION_STOP -> {
                if (isAlwaysOnActive()) {
                    emitLog("warn", "Turn off Always-on VPN in Android settings before disconnecting")
                } else {
                    executor.execute { stopCore() }
                }
            }
            else -> {
                // Android starts an always-on VPN with an unflagged intent,
                // including after process death. Restore the last config.
                val saved = File(filesDir, CONFIG_FILE_NAME)
                if (saved.isFile && prepare(this) == null) {
                    executor.execute { startCore(saved.absolutePath) }
                } else {
                    emitLog("error", "Open Strata and connect once to set up Always-on VPN")
                    emitStatus("error")
                    stopForegroundAndSelf()
                }
            }
        }
        // Keep the VPN service scheduled after process death. Android redelivers
        // a null intent, which restores the last saved config in the branch above.
        return START_STICKY
    }

    override fun onDestroy() {
        live = null
        runCatching { commandServer?.closeService() }
        runCatching { tunFd?.close() }
        tunFd = null
        super.onDestroy()
    }

    /// Android revokes the VPN (user toggles it off, another app takes it).
    override fun onRevoke() {
        executor.execute { stopCore() }
    }

    // ---- core lifecycle --------------------------------------------------------

    private fun startCore(path: String) {
        if (coreRunning) return
        configPath = path
        emitStatus("connecting")
        try {
            val setup = SetupOptions().apply {
                basePath = filesDir.absolutePath
                workingPath = filesDir.absolutePath
                tempPath = cacheDir.absolutePath
                crashReportSource = "android"
            }
            Libbox.setup(setup)
            DefaultNetworkMonitor.start(this)
            val content = File(path).readText()
            val server = CommandServer(this, this)
            server.start()
            commandServer = server
            server.startOrReloadService(content, OverrideOptions())
            coreRunning = true
            startStatsClient()
            emitStatus("connected")
        } catch (e: Exception) {
            Log.e(TAG, "core start failed", e)
            emitLog("error", "core start failed: ${e.message}")
            coreRunning = false
            emitStatus("error")
            cleanupCore()
            stopForegroundAndSelf()
        }
    }

    private fun stopCore() {
        runCatching { commandServer?.closeService() }
        cleanupCore()
        val wasRunning = coreRunning
        coreRunning = false
        if (wasRunning) emitStatus("disconnected")
        stopForegroundAndSelf()
    }

    private fun cleanupCore() {
        runCatching { tunFd?.close() }
        tunFd = null
        runCatching { commandClient?.disconnect() }
        commandClient = null
        runCatching { commandServer?.close() }
        commandServer = null
        DefaultNetworkMonitor.stop(this)
    }

    private fun stopForegroundAndSelf() {
        runCatching {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun startForegroundNotification() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Strata VPN", NotificationManager.IMPORTANCE_LOW),
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle("Strata")
            .setContentText("VPN connection active")
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    /// Streams status/traffic/log from the core at 1 Hz through the same
    /// EventChannel the service lifecycle events use.
    private fun startStatsClient() {
        val options = CommandClientOptions()
        options.addCommand(Libbox.CommandStatus)
        options.addCommand(Libbox.CommandGroup)
        options.addCommand(Libbox.CommandLog)
        options.statusInterval = 1_000_000_000L // 1 s, in nanoseconds
        val client = CommandClient(statsHandler, options)
        try {
            client.connect()
            commandClient = client
        } catch (e: Exception) {
            // The tunnel still works; the app just misses live stats.
            Log.w(TAG, "stats client failed", e)
        }
    }

    private val statsHandler = object : CommandClientHandler {
        override fun connected() {}

        override fun disconnected(message: String?) {}

        override fun setDefaultLogLevel(level: Int) {}

        override fun clearLogs() {}

        override fun writeLogs(messageList: LogIterator?) {
            val list = messageList ?: return
            runCatching {
                while (list.hasNext()) {
                    val entry = list.next() ?: continue
                    val level = when (entry.level) {
                        0, 1, 2 -> "error"
                        3 -> "warn"
                        5 -> "debug"
                        6 -> "trace"
                        else -> "info"
                    }
                    emitLog(level, entry.message.orEmpty().replace(ansiEscape, ""))
                }
            }
        }

        override fun writeStatus(message: StatusMessage) {
            if (!message.trafficAvailable) return
            // Per-connection counting needs CommandGroup iteration — lands with
            // the connections dashboard (M4). 0 = "not counted", never a fake.
            emitStats(message.uplink, message.downlink, 0)
        }

        override fun writeGroups(message: OutboundGroupIterator?) {}

        override fun writeOutbounds(message: io.nekohasekai.libbox.OutboundGroupItemIterator?) {}

        override fun initializeClashMode(modeList: StringIterator, currentMode: String) {}

        override fun updateClashMode(newMode: String) {}

        override fun writeConnectionEvents(events: ConnectionEvents?) {}
    }

    // ---- CommandServerHandler ---------------------------------------------------

    /// The core closed itself (config reload or crash). The user-stop path
    /// already reported "disconnecting" → "disconnected"; a spontaneous stop
    /// surfaces as an error log so the UI shows why traffic died.
    override fun serviceStop() {
        runCatching { tunFd?.close() }
        tunFd = null
        if (coreRunning) {
            coreRunning = false
            emitLog("warn", "core stopped by itself")
            emitStatus("disconnected")
            stopForegroundAndSelf()
        }
    }

    override fun serviceReload() {
        val path = configPath ?: return
        runCatching {
            commandServer?.startOrReloadService(File(path).readText(), OverrideOptions())
        }.onFailure { Log.w(TAG, "reload failed", it) }
    }

    override fun writeDebugMessage(message: String?) {
        Log.d("sing-box", message ?: "")
    }

    override fun connectSSHAgent(): Int = error("SSH agent is unavailable")

    override fun getSystemProxyStatus(): SystemProxyStatus = SystemProxyStatus()

    override fun setSystemProxyEnabled(enabled: Boolean) {}

    override fun triggerNativeCrash() {}

    // ---- PlatformInterface ------------------------------------------------------

    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true

    override fun autoDetectInterfaceControl(fd: Int) {
        protect(fd)
    }

    override fun openTun(options: TunOptions): Int {
        if (prepare(this) != null) error("android: missing vpn permission")

        val builder = Builder()
            .setSession("Strata")
            .setMtu(options.mtu)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        val inet4Address = options.inet4Address
        while (inet4Address.hasNext()) {
            val address = inet4Address.next()
            builder.addAddress(address.address(), address.prefix())
        }

        val inet6Address = options.inet6Address
        while (inet6Address.hasNext()) {
            val address = inet6Address.next()
            builder.addAddress(address.address(), address.prefix())
        }

        if (options.autoRoute) {
            if (options.dnsMode.value != Libbox.DNSModeDisabled) {
                val dnsServerAddress = options.dnsServerAddress
                while (dnsServerAddress.hasNext()) {
                    builder.addDnsServer(dnsServerAddress.next())
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val inet4RouteAddress = options.inet4RouteAddress
                if (inet4RouteAddress.hasNext()) {
                    while (inet4RouteAddress.hasNext()) {
                        builder.addRoute(inet4RouteAddress.next().toIpPrefix())
                    }
                } else if (options.inet4Address.hasNext()) {
                    builder.addRoute("0.0.0.0", 0)
                }

                val inet6RouteAddress = options.inet6RouteAddress
                if (inet6RouteAddress.hasNext()) {
                    while (inet6RouteAddress.hasNext()) {
                        builder.addRoute(inet6RouteAddress.next().toIpPrefix())
                    }
                } else if (options.inet6Address.hasNext()) {
                    builder.addRoute("::", 0)
                }

                val inet4RouteExcludeAddress = options.inet4RouteExcludeAddress
                while (inet4RouteExcludeAddress.hasNext()) {
                    builder.excludeRoute(inet4RouteExcludeAddress.next().toIpPrefix())
                }

                val inet6RouteExcludeAddress = options.inet6RouteExcludeAddress
                while (inet6RouteExcludeAddress.hasNext()) {
                    builder.excludeRoute(inet6RouteExcludeAddress.next().toIpPrefix())
                }
            } else {
                val inet4RouteAddress = options.inet4RouteAddress
                while (inet4RouteAddress.hasNext()) {
                    val address = inet4RouteAddress.next()
                    builder.addRoute(address.address(), address.prefix())
                }
                val inet6RouteAddress = options.inet6RouteAddress
                while (inet6RouteAddress.hasNext()) {
                    val address = inet6RouteAddress.next()
                    builder.addRoute(address.address(), address.prefix())
                }
            }

            val includePackage = options.includePackage
            while (includePackage.hasNext()) {
                val nextPackage = includePackage.next()
                try {
                    builder.addAllowedApplication(nextPackage)
                } catch (e: NameNotFoundException) {
                    Log.w(TAG, "addAllowedApplication failed: $nextPackage", e)
                }
            }

            val excludePackage = options.excludePackage
            while (excludePackage.hasNext()) {
                val nextPackage = excludePackage.next()
                try {
                    builder.addDisallowedApplication(nextPackage)
                } catch (e: NameNotFoundException) {
                    Log.w(TAG, "addDisallowedApplication failed: $nextPackage", e)
                }
            }
        }

        val pfd = builder.establish()
            ?: error("android: the application is not prepared or is revoked")
        tunFd = pfd
        return pfd.fd
    }

    override fun findConnectionOwner(
        ipProtocol: Int,
        sourceAddress: String,
        sourcePort: Int,
        destinationAddress: String,
        destinationPort: Int,
    ): ConnectionOwner {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            error("android: connection owner needs Android 10+")
        }
        val cm = getSystemService(ConnectivityManager::class.java)
        val uid = cm.getConnectionOwnerUid(
            ipProtocol,
            InetSocketAddress(InetAddress.getByName(sourceAddress), sourcePort),
            InetSocketAddress(InetAddress.getByName(destinationAddress), destinationPort),
        )
        if (uid == Process.INVALID_UID) error("android: connection owner not found")
        // Some Android variants report owners in a secondary user (for
        // example user 999) but deny cross-user package queries to VPN apps.
        // The UID is still useful even when its package name is hidden.
        val packages = runCatching { packageManager.getPackagesForUid(uid) }.getOrNull()
        return ConnectionOwner().also {
            it.userId = uid
            it.userName = packages?.firstOrNull() ?: ""
            it.setAndroidPackageNames(
                StringArray((packages?.toList() ?: emptyList()).iterator()),
            )
        }
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        DefaultNetworkMonitor.setListener(listener)
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        DefaultNetworkMonitor.setListener(null)
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        val cm = getSystemService(ConnectivityManager::class.java)
        val networks = cm.allNetworks
        val javaInterfaces = NetworkInterface.getNetworkInterfaces().toList()
        val result = mutableListOf<LibboxNetworkInterface>()
        for (network in networks) {
            val link = cm.getLinkProperties(network) ?: continue
            val caps = cm.getNetworkCapabilities(network) ?: continue
            val javaIf = javaInterfaces.find { it.name == link.interfaceName } ?: continue
            val box = LibboxNetworkInterface()
            box.name = link.interfaceName
            box.dnsServer = StringArray(link.dnsServers.mapNotNull { it.hostAddress }.iterator())
            box.type = when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Libbox.InterfaceTypeWIFI
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Libbox.InterfaceTypeCellular
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Libbox.InterfaceTypeEthernet
                else -> Libbox.InterfaceTypeOther
            }
            box.index = javaIf.index
            runCatching { box.mtu = javaIf.mtu }
            box.addresses = StringArray(
                javaIf.interfaceAddresses.map { it.toPrefix() }.iterator(),
            )
            var flags = 0
            if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                flags = flags or OsConstants.IFF_UP or OsConstants.IFF_RUNNING
            }
            if (javaIf.isLoopback) flags = flags or OsConstants.IFF_LOOPBACK
            if (javaIf.isPointToPoint) flags = flags or OsConstants.IFF_POINTOPOINT
            if (javaIf.supportsMulticast()) flags = flags or OsConstants.IFF_MULTICAST
            box.flags = flags
            box.metered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            result.add(box)
        }
        return InterfaceArray(result.iterator())
    }

    override fun underNetworkExtension(): Boolean = false

    override fun includeAllNetworks(): Boolean = false

    override fun clearDNSCache() {}

    /// SSID rules need the location permission — deliberately unsupported
    /// until Strata grows the matching UI.
    override fun readWIFIState(): WIFIState? = null

    override fun localDNSTransport(): LocalDNSTransport = LocalResolver

    override fun checkPlatformShell() {}

    override fun usePlatformShell(): Boolean = false

    override fun lookupSFTPServer(): String = ""

    override fun lookupUser(username: String): io.nekohasekai.libbox.PlatformUser =
        error("Platform shell is unavailable")

    override fun openShellSession(
        user: io.nekohasekai.libbox.PlatformUser,
        command: String,
        environ: StringIterator,
        term: String,
        rows: Int,
        cols: Int,
    ): io.nekohasekai.libbox.ShellSession = error("Platform shell is unavailable")

    override fun readSystemSSHHostKey(): String = ""

    override fun usePlatformBridge(): Boolean = false

    override fun createBridge(options: io.nekohasekai.libbox.BridgeOptions): io.nekohasekai.libbox.BridgeSession =
        error("Platform bridge is unavailable")

    override fun startNeighborMonitor(listener: io.nekohasekai.libbox.NeighborUpdateListener) {}

    override fun closeNeighborMonitor(listener: io.nekohasekai.libbox.NeighborUpdateListener) {}

    override fun registerMyInterface(name: String) {}

    override fun tailscaleHostname(): String = ""

    override fun sendNotification(notification: io.nekohasekai.libbox.Notification) {
        // libbox wants to own a second notification for live speed; the
        // service's own foreground notification covers M2.
    }

    override fun cancelNotification(identifier: String, typeID: Int) {}

    // ---- helpers ----------------------------------------------------------------

    private fun RoutePrefix.toIpPrefix(): android.net.IpPrefix {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            error("IpPrefix needs Android 13+")
        }
        return android.net.IpPrefix(InetAddress.getByName(address()), prefix())
    }

    /// InterfaceAddress → libbox address string ("addr/prefix"); the IPv6
    /// round-trip strips a stale scope id, as in the reference client.
    private fun java.net.InterfaceAddress.toPrefix(): String =
        if (address is Inet6Address) {
            "${Inet6Address.getByAddress(address.address).hostAddress}/$networkPrefixLength"
        } else {
            "${address.hostAddress}/$networkPrefixLength"
        }

    private class InterfaceArray(
        private val it: Iterator<LibboxNetworkInterface>,
    ) : NetworkInterfaceIterator {
        override fun hasNext(): Boolean = it.hasNext()
        override fun next(): LibboxNetworkInterface = it.next()
    }

    private class StringArray(private val it: Iterator<String>) : StringIterator {
        override fun len(): Int = 0 // not used by the core
        override fun hasNext(): Boolean = it.hasNext()
        override fun next(): String = it.next()
    }
}
