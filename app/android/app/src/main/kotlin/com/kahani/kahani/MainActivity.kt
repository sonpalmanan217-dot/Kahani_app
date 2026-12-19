package com.kahani.kahani

import android.os.Build
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * The only Activity (AndroidManifest.xml: android:name=".MainActivity").
 *
 * Channel `kahani/secure` (lib/services/screen_security.dart):
 *  - setSecure(bool): adds/clears FLAG_SECURE while story video is on screen
 *    (Player, Shorts), so screenshots, screen recordings, casting to
 *    non-secure displays and the recents thumbnail show black.
 *
 * Channel `kahani/install`: the Play Install Referrer, see InstallReferrer.kt.
 *
 * Channel `kahani/net` (lib/services/net_warmup.dart, NetWarmup):
 *  - warm(String baseUrl): GET `<baseUrl>/healthz` with HttpURLConnection on a
 *    background thread, read to the end and close the stream. That leaves a
 *    live TLS socket in the process-wide HttpURLConnection pool, which
 *    ExoPlayer's DefaultHttpDataSource uses too, so the next master.m3u8
 *    skips the TCP + TLS handshake. Replies true on HTTP 2xx, false otherwise.
 *    The pool keeps an idle socket for about 5 minutes, but carrier NAT can
 *    drop it sooner; Dart warms at most every 45 s (20 s on a card tap-down)
 *    so the pooled socket stays recently used. Connect/read timeouts are 3 s,
 *    and a failure disconnects, so a dead socket leaves the pool here.
 *
 * Channel `kahani/a11y` (lib/screens/player/player_chrome.dart, A11yTimeouts):
 *  - recommendedTimeoutMillis(int): the viewer's "Time to take action"
 *    setting applied to a timeout for controls and text (Android 10+; the
 *    same value on older versions), so the player's auto-hide waits longer.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kahani/secure").setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecure" -> {
                    val on = call.arguments as? Boolean ?: false
                    runOnUiThread {
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(true)
                    }
                }
                "isCaptured" -> result.success(false)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kahani/a11y").setMethodCallHandler { call, result ->
            when (call.method) {
                "recommendedTimeoutMillis" -> {
                    val original = (call.arguments as? Number)?.toInt() ?: 1000
                    val am = getSystemService(ACCESSIBILITY_SERVICE) as? AccessibilityManager
                    val ms = if (am != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        am.getRecommendedTimeoutMillis(
                            original,
                            AccessibilityManager.FLAG_CONTENT_CONTROLS or AccessibilityManager.FLAG_CONTENT_TEXT,
                        )
                    } else {
                        original
                    }
                    result.success(ms)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kahani/install").setMethodCallHandler { call, result ->
            when (call.method) {
                "installReferrer" -> InstallReferrer.handle(this, result)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kahani/net").setMethodCallHandler { call, result ->
            when (call.method) {
                "warm" -> {
                    val base = (call.arguments as? String)?.trimEnd('/')
                    if (base == null || !(base.startsWith("https://") || base.startsWith("http://"))) {
                        result.success(false)
                    } else {
                        netExecutor.execute {
                            val ok = warmSocket("$base/healthz")
                            runOnUiThread { result.success(ok) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * One GET whose body is drained and whose stream is closed (not
     * disconnect()), so the socket goes back to the keep-alive pool instead of
     * being torn down. Never throws.
     */
    private fun warmSocket(url: String): Boolean {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                // Short: a warm-up that cannot connect or read in 3 s is
                // useless, and a dead pooled socket should fail (and be
                // disconnected below) fast, not hold the single thread.
                connectTimeout = WARM_TIMEOUT_MS
                readTimeout = WARM_TIMEOUT_MS
                useCaches = false
                instanceFollowRedirects = true
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            stream?.use { s ->
                val buf = ByteArray(1024)
                while (s.read(buf) != -1) { /* drain so the connection can be reused */ }
            }
            code in 200..299
        } catch (_: Exception) {
            // A failed warm-up must not keep a broken socket around.
            conn?.disconnect()
            false
        }
    }

    private companion object {
        /** Connect and read timeout of a warm-up GET. */
        const val WARM_TIMEOUT_MS = 3_000

        /** One thread: warm-ups are rare (throttled in Dart) and must never block the UI. */
        val netExecutor = Executors.newSingleThreadExecutor { r ->
            Thread(r, "kahani-net-warm").apply { isDaemon = true }
        }
    }
}
