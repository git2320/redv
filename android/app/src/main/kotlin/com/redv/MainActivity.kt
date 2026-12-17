package com.redv

import android.app.ActivityManager
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Debug
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val networkChannel = "com.redv/network"
    private val memoryChannel = "com.redv/memory"
    private val intentChannel = "com.redv/intents"
    private var pendingLink: String? = null
    private var intentChannelRef: MethodChannel? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        pendingLink = extractLink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = extractLink(intent)
        pendingLink = link
        if (link != null) intentChannelRef?.invokeMethod("newLink", link)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, networkChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isMetered" -> result.success(isMetered())
                    else -> result.notImplemented()
                }
            }

        // Memory stats for the in-app performance monitor.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, memoryChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "stats" -> {
                        try {
                            result.success(memoryStats())
                        } catch (e: Exception) {
                            result.error("memory", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // yt-dlp probe bridge (bundled Python + yt-dlp, see YtdlpBridge).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.redv/ytdlp")
            .setMethodCallHandler(YtdlpBridge(this)::handle)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.redv/pip")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enter" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                enterPictureInPictureMode(PictureInPictureParams.Builder().build())
                            }
                            result.success(null)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        val intents = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, intentChannel)
        intentChannelRef = intents
        intents.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPendingLink" -> {
                        result.success(pendingLink)
                        pendingLink = null
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun extractLink(intent: Intent?): String? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)
            Intent.ACTION_VIEW -> intent.dataString
            else -> null
        }
    }

    private fun memoryStats(): Map<String, Any> {
        val runtime = Runtime.getRuntime()
        val javaUsed = runtime.totalMemory() - runtime.freeMemory()
        val javaMax = runtime.maxMemory()
        val info = Debug.MemoryInfo()
        Debug.getMemoryInfo(info)
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val sys = ActivityManager.MemoryInfo()
        am.getMemoryInfo(sys)
        return mapOf<String, Any>(
            "javaUsed" to javaUsed,
            "javaMax" to javaMax,
            "pss" to info.totalPss.toLong() * 1024L,
            "dalvikPss" to info.dalvikPss.toLong() * 1024L,
            "nativePss" to info.nativePss.toLong() * 1024L,
            "privateDirty" to info.totalPrivateDirty.toLong() * 1024L,
            "systemTotal" to sys.totalMem,
            "systemAvailable" to sys.availMem,
            "threshold" to sys.threshold,
            "lowMemory" to sys.lowMemory,
        )
    }

    private fun isMetered(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val caps = cm.getNetworkCapabilities(cm.activeNetwork)
            if (caps == null) return false
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        } catch (e: Exception) {
            false
        }
    }
}
