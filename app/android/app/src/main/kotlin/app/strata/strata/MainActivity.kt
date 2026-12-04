// Strata — Flutter ↔ core channels (Android side).
//
// Implements the `strata.core` MethodChannel and the `strata.core/events`
// EventChannel that NativeProxyCore (app/lib/core.dart) speaks; the contract
// is docs/PLATFORM_CORE.md. The VPN permission consent is folded into the
// first `start` call so the Dart side needs no extra prepare step.
//
// Drop-in for the runner file `flutter create` generates at
// android/app/src/main/kotlin/<applicationId>/MainActivity.kt — keep the
// package line in sync with your applicationId.
package app.strata.strata

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.provider.Settings
import android.util.AtomicFile
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    // A large subscription can produce a multi-megabyte config. AtomicFile
    // syncs it to disk, so keep that work off Android's UI thread.
    private val configWriter = Executors.newSingleThreadExecutor()

    private var pendingPrepare: MethodChannel.Result? = null

    /// Config of a start that is waiting for the user to grant VPN permission.
    private var pendingStartConfigPath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "strata.core").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val config = call.argument<String>("config")
                    if (config.isNullOrEmpty()) {
                        result.error("invalid-args", "missing config", null)
                    } else {
                        startCore(config)
                        result.success(null)
                    }
                }
                "stop" -> {
                    if (StrataCoreService.isAlwaysOnActive()) {
                        result.error("always-on", "Turn off Always-on VPN in Android VPN settings first", null)
                        return@setMethodCallHandler
                    }
                    startService(
                        Intent(this, StrataCoreService::class.java)
                            .setAction(StrataCoreService.ACTION_STOP),
                    )
                    result.success(null)
                }
                "isAlwaysOn" -> result.success(StrataCoreService.isAlwaysOnActive())
                "openVpnSettings" -> {
                    startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
                    result.success(null)
                }
                "listInstalledApps" -> {
                    val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                    val apps = packageManager.queryIntentActivities(launcher, 0)
                        .map {
                            mapOf(
                                "package" to it.activityInfo.packageName,
                                "label" to it.loadLabel(packageManager).toString(),
                            )
                        }
                        .distinctBy { it["package"] }
                        .sortedBy { it["label"]?.lowercase() }
                    result.success(apps)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, "strata.core/events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    // The service pushes through this sink; replay the current
                    // status so a listener joining mid-connection is in sync.
                    StrataCoreService.eventSink = events
                    StrataCoreService.emitStatus(StrataCoreService.currentStatusName)
                }

                override fun onCancel(arguments: Any?) {
                    StrataCoreService.eventSink = null
                }
            },
        )
    }

    /// Writes the config to cache and starts the foreground core service,
    /// showing the system VPN consent dialog first if it is not granted yet.
    private fun startCore(config: String) {
        val configFile = File(filesDir, StrataCoreService.CONFIG_FILE_NAME)
        configWriter.execute {
            val atomic = AtomicFile(configFile)
            var output: java.io.FileOutputStream? = null
            try {
                output = atomic.startWrite()
                output.write(config.toByteArray(Charsets.UTF_8))
                atomic.finishWrite(output)
            } catch (e: Exception) {
                output?.let { atomic.failWrite(it) }
                StrataCoreService.emitLog("error", "saving VPN configuration failed: ${e.message}")
                StrataCoreService.emitStatus("error")
                return@execute
            }
            runOnUiThread { requestVpnPermissionAndStart(configFile) }
        }
    }

    private fun requestVpnPermissionAndStart(configFile: File) {
        val consent = VpnService.prepare(this)
        if (consent != null) {
            pendingStartConfigPath = configFile.absolutePath
            try {
                startActivityForResult(consent, REQUEST_VPN_PERMISSION)
            } catch (e: Exception) {
                pendingStartConfigPath = null
                StrataCoreService.emitLog("error", "VPN permission dialog failed: ${e.message}")
                StrataCoreService.emitStatus("error")
            }
            return
        }
        launchCoreService(configFile.absolutePath)
    }

    override fun onDestroy() {
        configWriter.shutdown()
        super.onDestroy()
    }

    private fun launchCoreService(configPath: String) {
        val intent = Intent(this, StrataCoreService::class.java)
            .setAction(StrataCoreService.ACTION_START)
            .putExtra(StrataCoreService.EXTRA_CONFIG_PATH, configPath)
        ContextCompat.startForegroundService(this, intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_VPN_PERMISSION) return
        val path = pendingStartConfigPath
        pendingStartConfigPath = null
        if (resultCode == Activity.RESULT_OK && path != null) {
            launchCoreService(path)
        } else {
            StrataCoreService.emitLog("warn", "VPN permission denied")
            StrataCoreService.emitStatus("disconnected")
        }
    }

    companion object {
        private const val REQUEST_VPN_PERMISSION = 4711
    }
}
