package com.kahani.kahani

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import io.flutter.plugin.common.MethodChannel

/**
 * Channel `kahani/install` (lib/services/install_handoff.dart):
 *  - installReferrer(): the Play Install Referrer string, e.g. "kahani_code=K482"
 *    (set by the share page's Play Store link), or null when there is none,
 *    the Play Store is missing/old, or anything fails. Answers exactly once.
 */
object InstallReferrer {
    fun handle(context: Context, result: MethodChannel.Result) {
        val main = Handler(Looper.getMainLooper())
        var answered = false
        fun answer(value: String?) = main.post {
            if (!answered) {
                answered = true
                result.success(value)
            }
        }

        val client = try {
            InstallReferrerClient.newBuilder(context.applicationContext).build()
        } catch (e: Exception) {
            answer(null)
            return
        }
        try {
            client.startConnection(object : InstallReferrerStateListener {
                override fun onInstallReferrerSetupFinished(responseCode: Int) {
                    val referrer = if (responseCode == InstallReferrerClient.InstallReferrerResponse.OK) {
                        try {
                            client.installReferrer?.installReferrer
                        } catch (e: Exception) {
                            null
                        }
                    } else {
                        null
                    }
                    answer(referrer)
                    try {
                        client.endConnection()
                    } catch (e: Exception) {
                    }
                }

                override fun onInstallReferrerServiceDisconnected() {
                    answer(null)
                }
            })
        } catch (e: Exception) {
            answer(null)
        }
    }
}
