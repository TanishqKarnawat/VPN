// Strata — minimal default-network monitor for libbox's PlatformInterface.
//
// libbox asks for the default interface (name + index) whenever the routing
// changes so its auto-detect-interface logic can bind outbound sockets; the
// listener contract is InterfaceUpdateListener.updateDefaultInterface. The
// sing-box-for-android reference splits this across a NetworkListener + a
// monitor with coroutine plumbing; a plain ConnectivityManager callback
// covers the connect/disconnect needs of the VPN service.
package app.strata.strata

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import io.nekohasekai.libbox.InterfaceUpdateListener
import java.net.NetworkInterface

object DefaultNetworkMonitor {

    /// The default network at the moment (null while offline). LocalResolver
    /// dials DNS queries through it.
    var defaultNetwork: Network? = null
        private set

    private var appContext: Context? = null
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var listener: InterfaceUpdateListener? = null
    private var lastExpensive = false

    fun start(context: Context) {
        appContext = context.applicationContext
        if (callback != null) return
        val cm = context.getSystemService(ConnectivityManager::class.java)
        defaultNetwork = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            cm.activeNetwork
        } else {
            null
        }
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                defaultNetwork = network
                notifyListener()
            }

            override fun onCapabilitiesChanged(
                network: Network,
                capabilities: NetworkCapabilities,
            ) {
                if (network == defaultNetwork) {
                    lastExpensive = !capabilities.hasCapability(
                        NetworkCapabilities.NET_CAPABILITY_NOT_METERED,
                    )
                    notifyListener()
                }
            }
        }
        callback = cb
        cm.registerNetworkCallback(
            NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build(),
            cb,
        )
    }

    fun stop(context: Context) {
        val cb = callback ?: return
        callback = null
        runCatching {
            context.getSystemService(ConnectivityManager::class.java)
                .unregisterNetworkCallback(cb)
        }
        defaultNetwork = null
    }

    /// libbox calls this right after the service starts and again whenever it
    /// wants to re-read the interface; keep the latest listener informed.
    fun setListener(listener: InterfaceUpdateListener?) {
        this.listener = listener
        notifyListener()
    }

    private fun notifyListener() {
        val target = listener ?: return
        val context = appContext ?: return
        val network = defaultNetwork
        if (network == null) {
            target.updateDefaultInterface("", -1, false, false)
            return
        }
        val link = context.getSystemService(ConnectivityManager::class.java)
            .getLinkProperties(network)
        val name = link?.interfaceName ?: ""
        val index = try {
            NetworkInterface.getByName(name)?.index ?: -1
        } catch (_: Exception) {
            -1
        }
        target.updateDefaultInterface(name, index, lastExpensive, false)
    }
}
