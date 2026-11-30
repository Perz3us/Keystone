// Copyright (C) 2026 The Keystone authors
// SPDX-License-Identifier: GPL-3.0-or-later

package com.perz3us.keystone

import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Display
import android.view.View
import android.view.ViewGroup
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterFragmentActivity() {
    private val beeper by lazy { ToneBeeper() }
    private var pendingLanResult: MethodChannel.Result? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        chooseHighestRefreshRate()
    }

    override fun onPostCreate(savedInstanceState: Bundle?) {
        super.onPostCreate(savedInstanceState)
        enableScrollCapture()
    }

    override fun onResume() {
        super.onResume()
        chooseHighestRefreshRate()
        enableScrollCapture()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            chooseHighestRefreshRate()
            enableScrollCapture()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "com.perz3us.keystone/app_lifecycle")
            .setMethodCallHandler { call, result -> handleApp(call, result) }
        MethodChannel(messenger, "com.perz3us.keystone/local_network_permission")
            .setMethodCallHandler { call, result -> handleLocalNetwork(call, result) }
    }

    private fun handleApp(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "exitApp" -> reply(result, "EXIT_ERROR") {
                moveTaskToBack(true)
                finish()
            }
            "moveTaskToBack" -> reply(result, "MOVE_ERROR") { moveTaskToBack(true) }
            "openWifiSettings" -> reply(result, "SETTINGS_ERROR") {
                startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))
            }
            "shareText" -> reply(result, "SHARE_ERROR") {
                val send = Intent(Intent.ACTION_SEND)
                send.type = "text/plain"
                send.putExtra(Intent.EXTRA_TEXT, call.arguments as String)
                startActivity(Intent.createChooser(send, null))
            }
            "openNotificationSettings" -> reply(result, "SETTINGS_ERROR") {
                val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                intent.putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                startActivity(intent)
            }
            "multicastLock" -> reply(result, "MULTICAST_ERROR") {
                setMulticastLock(call.arguments == true)
            }
            "tone" -> {
                beeper.play(call.argument<Double>("hz") ?: 440.0, call.argument<Int>("ms") ?: 150)
                result.success(null)
            }
            "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
            "installApk" -> installApk(call.argument<String>("path")!!, call.argument<String>("sha256"), result)
            else -> result.notImplemented()
        }
    }

    private fun handleLocalNetwork(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkLocalNetworkPermission" -> result.success(localNetworkGranted())
            "requestLocalNetworkPermission" -> {
                if (localNetworkGranted()) {
                    result.success(true)
                } else {
                    pendingLanResult = result
                    ActivityCompat.requestPermissions(this, arrayOf(LOCAL_NETWORK_PERMISSION), LOCAL_NETWORK_REQUEST)
                }
            }
            "openAppSettings" -> reply(result, "SETTINGS_ERROR") {
                val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                intent.data = Uri.fromParts("package", packageName, null)
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
            }
            else -> result.notImplemented()
        }
    }

    private inline fun reply(result: MethodChannel.Result, errorCode: String, action: () -> Any?) {
        val value = try {
            action()
        } catch (e: Exception) {
            result.error(errorCode, e.message, null)
            return
        }
        result.success(if (value is Boolean) value else true)
    }

    private fun localNetworkGranted(): Boolean =
        Build.VERSION.SDK_INT < LOCAL_NETWORK_MIN_SDK ||
            ContextCompat.checkSelfPermission(this, LOCAL_NETWORK_PERMISSION) == PackageManager.PERMISSION_GRANTED

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == LOCAL_NETWORK_REQUEST) {
            pendingLanResult?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            pendingLanResult = null
        }
    }

    private fun setMulticastLock(held: Boolean) {
        val lock = multicastLock ?: run {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            wifi.createMulticastLock("keystone-discovery").also {
                it.setReferenceCounted(false)
                multicastLock = it
            }
        }
        if (held) lock.acquire() else if (lock.isHeld) lock.release()
    }

    private fun installApk(path: String, expectedSha256: String?, result: MethodChannel.Result) {
        Thread {
            try {
                val apk = File(path)
                if (expectedSha256 != null && !sha256(apk).equals(expectedSha256, ignoreCase = true)) {
                    apk.delete()
                    runOnUiThread { result.error("BAD_HASH", "The download is damaged", null) }
                    return@Thread
                }
                val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                val view = Intent(Intent.ACTION_VIEW)
                view.setDataAndType(uri, "application/vnd.android.package-archive")
                view.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                runOnUiThread { reply(result, "INSTALL_ERROR") { startActivity(view) } }
            } catch (e: Exception) {
                runOnUiThread { result.error("INSTALL_ERROR", e.message, null) }
            }
        }.start()
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun enableScrollCapture() {
        try {
            applyScrollCapture(window.decorView)
            findViewById<View>(android.R.id.content)?.let { applyScrollCaptureToTree(it) }
        } catch (_: Exception) {
        }
    }

    private fun applyScrollCaptureToTree(root: View) {
        applyScrollCapture(root)
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) applyScrollCaptureToTree(root.getChildAt(i))
        }
    }

    private fun applyScrollCapture(view: View) {
        view.isScrollContainer = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            view.scrollCaptureHint = View.SCROLL_CAPTURE_HINT_INCLUDE
        }
    }

    private fun currentDisplay(): Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        }

    private fun chooseHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val display = currentDisplay() ?: return
            val current = display.mode
            val modes = display.supportedModes ?: return
            val sameSize = modes.filter {
                it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight
            }
            val target = sameSize.maxByOrNull { it.refreshRate } ?: modes.maxByOrNull { it.refreshRate } ?: return
            val params = window.attributes
            if (params.preferredDisplayModeId != target.modeId) {
                params.preferredDisplayModeId = target.modeId
                window.attributes = params
            }
        } catch (_: Exception) {
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW || level == ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            warnMemoryPressure()
        }
    }

    override fun onLowMemory() {
        super.onLowMemory()
        warnMemoryPressure()
    }

    private fun warnMemoryPressure() {
        flutterEngine?.systemChannel?.sendMemoryPressureWarning()
    }

    private companion object {
        const val LOCAL_NETWORK_PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
        const val LOCAL_NETWORK_REQUEST = 1001
        const val LOCAL_NETWORK_MIN_SDK = 37
    }
}
