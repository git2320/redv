package com.redv

import android.app.Activity
import android.os.Handler
import android.os.Looper
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Runs the bundled yt-dlp/Python build off the platform thread.
 *
 * Only probing is exposed: yt-dlp returns the page's direct media URLs (plus
 * the per-format HTTP headers, including `Cookie` when a cookie file is given).
 * redv downloads those with its own queue, so progress, cancel, thumbnails,
 * deduplication, muxing and the vault keep working, and no second FFmpeg build
 * has to ship in the APK.
 */
class YtdlpBridge(private val activity: Activity) {
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> run(result) {
                initEngine()
                version()
            }

            "update" -> run(result) {
                YoutubeDL.getInstance().updateYoutubeDL(
                    activity.applicationContext,
                    YoutubeDL.UpdateChannel.STABLE,
                )
                version()
            }

            "cancel" -> {
                val id = call.argument<String>("id") ?: PROBE_ID
                val canceled = try {
                    YoutubeDL.getInstance().destroyProcessById(id)
                } catch (e: Throwable) {
                    false
                }
                result.success(canceled)
            }

            "probe" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrBlank()) {
                    result.error("bad_args", "Missing page URL", null)
                    return
                }
                val cookies = call.argument<String>("cookies")
                run(result) { probe(url, cookies) }
            }

            else -> result.notImplemented()
        }
    }

    private fun initEngine() {
        YoutubeDL.getInstance().init(activity.applicationContext)
    }

    private fun version(): String {
        val name = YoutubeDL.getInstance().versionName(activity.applicationContext)
        return if (name.isNullOrBlank()) "yt-dlp" else name.trim()
    }

    /** Asks yt-dlp for the page's metadata and every direct format URL. */
    private fun probe(url: String, cookies: String?): String {
        val request = YoutubeDLRequest(url)
        request.addOption("--dump-single-json")
        request.addOption("--no-warnings")
        request.addOption("--no-playlist")
        request.addOption("--skip-download")
        request.addOption("--no-progress")
        request.addOption("--socket-timeout", 20)
        request.addOption("--extractor-retries", 1)
        request.addOption("--no-mtime")
        if (!cookies.isNullOrBlank()) {
            request.addOption("--cookies", cookies)
        }
        val response = YoutubeDL.getInstance().execute(request, PROBE_ID)
        if (response.exitCode != 0) {
            throw IllegalStateException(failureText(response.err, response.out))
        }
        val out = response.out
        if (out.isNullOrBlank()) {
            throw IllegalStateException(failureText(response.err, ""))
        }
        return out
    }

    /** The last few useful lines of yt-dlp's stderr, for the snackbar. */
    private fun failureText(err: String?, out: String?): String {
        val lines = (err ?: out ?: "")
            .split('\n')
            .map { it.trim() }
            .filter { it.isNotEmpty() }
        val tail = lines.takeLast(3).joinToString("\n")
        return if (tail.isEmpty()) "yt-dlp failed." else tail
    }

    private fun run(result: MethodChannel.Result, block: () -> String) {
        executor.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: Throwable) {
                val message = (e.message ?: e.toString()).trim().take(1500)
                main.post { result.error("ytdlp_error", message, null) }
            }
        }
    }

    private companion object {
        const val PROBE_ID = "redv_probe"
    }
}
