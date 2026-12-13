package com.kahani.kahani

import android.provider.Settings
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
 *
 * Channel `kahani/install`: the Play Install Referrer, see InstallReferrer.kt.
 *
 * Channel `kahani/platform` (lib/services/platform_extras.dart):
 *  - isTestLab(): true on Firebase Test Lab devices, which also run Google
 *    Play's pre-launch report robots. Ads stay off there, so robots never
 *    load or tap live AdMob ads (invalid traffic on our account).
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kahani/platform").setMethodCallHandler { call, result ->
            when (call.method) {
                "isTestLab" -> result.success(isTestLab())
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kahani/install").setMethodCallHandler { call, result ->
            when (call.method) {
                "installReferrer" -> InstallReferrer.handle(this, result)
                else -> result.notImplemented()
            }
        }
    }

    /** Firebase Test Lab (and Play pre-launch report) devices set this system setting. */
    private fun isTestLab(): Boolean =
        try {
            Settings.System.getString(contentResolver, "firebase.test.lab") == "true"
        } catch (e: Exception) {
            false
        }
}
