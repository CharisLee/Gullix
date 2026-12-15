package top.gullix.gullix_desktop

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ResultReceiver
import android.os.UserManager
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private data class VpnRequest(val socket: String, val result: MethodChannel.Result)

    private var consentRequest: VpnRequest? = null
    private var foregroundRequest: VpnRequest? = null
    private var resumed = false
    private var coreSink: EventChannel.EventSink? = null
    private val forwardEvent: (String) -> Unit = { event ->
        runOnUiThread { coreSink?.success(event) }
    }

    private fun detachCoreEvents() {
        if (CoreService.events === forwardEvent) CoreService.events = null
        coreSink = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "top.gullix/coreEvents")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    coreSink = sink
                    CoreService.events = forwardEvent
                }
                override fun onCancel(arguments: Any?) = detachCoreEvents()
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "top.gullix/runtime")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "nativeLibraryDirectory" -> result.success(applicationInfo.nativeLibraryDir)
                    "coreState" -> result.success(CoreService.state)
                    "startCore" -> {
                        val path = call.argument<String>("dataDirectory")
                        if (path.isNullOrBlank()) {
                            result.error("core_unavailable", null, null)
                        } else {
                            try {
                                CoreService.start(applicationContext, path) { ok -> result.success(ok) }
                            } catch (error: RuntimeException) {
                                Log.w(TAG, "Could not start core service", error)
                                result.error("core_unavailable", null, null)
                            }
                        }
                    }
                    "stopCore" -> CoreService.stop(applicationContext) { result.success(null) }
                    "openBatterySettings" -> openBatterySettings(result)
                    "isVpnReady" -> result.success(GullixVpnService.isReady)
                    "startVpn" -> startVpn(
                        call.argument<String>("dataDirectory"),
                        call.argument<Boolean>("requestPermission") == true,
                        result,
                    )
                    "openVpnSettings" -> openVpnSettings(result)
                    "stopVpn" -> {
                        GullixVpnService.stop()
                        stopService(Intent(this, GullixVpnService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startVpn(dataDirectory: String?, requestPermission: Boolean, result: MethodChannel.Result) {
        if (dataDirectory == null || consentRequest != null || foregroundRequest != null) {
            result.error("vpn_unavailable", null, null)
            return
        }
        val request = VpnRequest(File(dataDirectory, "vpn.sock").absolutePath, result)
        try {
            val permission = VpnService.prepare(this)
            when {
                permission == null -> startApprovedVpn(request)
                !requestPermission -> result.success(false)
                getSystemService(UserManager::class.java).hasUserRestriction(UserManager.DISALLOW_CONFIG_VPN) ->
                    result.error("vpn_restricted", null, null)
                else -> {
                    consentRequest = request
                    startActivityForResult(permission, VPN_PERMISSION_REQUEST)
                }
            }
        } catch (error: RuntimeException) {
            consentRequest = null
            Log.w(TAG, "Could not request VPN permission", error)
            result.error("vpn_prompt_unavailable", null, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != VPN_PERMISSION_REQUEST) return
        val request = consentRequest ?: return
        consentRequest = null
        // Android can finish the consent activity without showing it, for example when another VPN is always on.
        val prepared = try {
            VpnService.prepare(this) == null
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not verify VPN permission", error)
            request.result.error("vpn_prompt_unavailable", null, null)
            return
        }
        if (prepared) startApprovedVpn(request)
        else request.result.error("vpn_permission_required", null, null)
    }

    private fun startApprovedVpn(request: VpnRequest) {
        // The result can arrive before onPostResume. Start the service once the app returns to the foreground.
        if (resumed) launchVpn(request) else foregroundRequest = request
    }

    override fun onPostResume() {
        super.onPostResume()
        resumed = true
        val request = foregroundRequest ?: return
        foregroundRequest = null
        launchVpn(request)
    }

    override fun onPause() {
        resumed = false
        super.onPause()
    }

    override fun onDestroy() {
        detachCoreEvents()
        consentRequest?.result?.error("vpn_unavailable", null, null)
        foregroundRequest?.result?.error("vpn_unavailable", null, null)
        consentRequest = null
        foregroundRequest = null
        super.onDestroy()
    }

    private fun openBatterySettings(result: MethodChannel.Result) {
        // Some vendors expose background restrictions only on the app details page.
        for (intent in listOf(
            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")),
        )) {
            try {
                startActivity(intent)
                result.success(null)
                return
            } catch (error: RuntimeException) {
                Log.w(TAG, "Could not open Android battery settings", error)
            }
        }
        result.error("battery_settings_unavailable", null, null)
    }

    private fun openVpnSettings(result: MethodChannel.Result) {
        try {
            startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
            result.success(null)
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not open Android VPN settings", error)
            result.error("vpn_settings_unavailable", null, null)
        }
    }

    private fun launchVpn(request: VpnRequest) {
        val receiver = object : ResultReceiver(Handler(Looper.getMainLooper())) {
            override fun onReceiveResult(resultCode: Int, data: Bundle?) {
                if (resultCode == Activity.RESULT_OK) request.result.success(true)
                else request.result.error("vpn_unavailable", null, null)
            }
        }
        val intent = Intent(this, GullixVpnService::class.java)
            .putExtra(GullixVpnService.SOCKET, request.socket)
            .putExtra(GullixVpnService.RECEIVER, receiver)
        try {
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not start VPN service", error)
            request.result.error("vpn_unavailable", null, null)
        }
    }

    private companion object {
        const val TAG = "GullixVpn"
        const val VPN_PERMISSION_REQUEST = 602
    }
}
