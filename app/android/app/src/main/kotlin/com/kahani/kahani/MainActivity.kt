package com.kahani.kahani

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The only Activity (AndroidManifest.xml: android:name=".MainActivity").
 *
 * Channel `kahani/secure` (lib/services/screen_security.dart):
 *  - setSecure(bool): adds/clears FLAG_SECURE while story video is on screen
 *    (Player, Shorts), so screenshots, screen recordings, casting to
 *    non-secure displays and the recents thumbnail show black.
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
    }
}
