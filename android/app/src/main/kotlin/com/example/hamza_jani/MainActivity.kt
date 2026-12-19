package com.example.hamza_jani

import android.app.NotificationManager
import android.app.PictureInPictureParams
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Rational
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var videoCallConnected = false

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (videoCallConnected && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val params = PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(16, 9))
                    .build()
                enterPictureInPictureMode(params)
            } catch (error: Exception) {
                android.util.Log.w("HamzaJani", "Could not enter call picture-in-picture", error)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "hamza_jani/active_call"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val video = call.argument<Boolean>("video") ?: false
                    val intent = Intent(this, ActiveCallService::class.java)
                        .putExtra(ActiveCallService.EXTRA_VIDEO, video)
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("call_service_start_failed", error.message, null)
                    }
                }
                "stop" -> {
                    videoCallConnected = false
                    stopService(Intent(this, ActiveCallService::class.java))
                    result.success(true)
                }
                "setPipEnabled" -> {
                    videoCallConnected = call.argument<Boolean>("enabled") == true
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "hamza_jani/call_alerts"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canUseFullScreenIntent" -> {
                    val notificationManager =
                        getSystemService(NotificationManager::class.java)
                    result.success(
                        Build.VERSION.SDK_INT < 34 ||
                            (notificationManager?.canUseFullScreenIntent() == true)
                    )
                }
                "openFullScreenIntentSettings" -> {
                    if (Build.VERSION.SDK_INT >= 34) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                            Uri.parse("package:$packageName")
                        )
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("settings_unavailable", error.message, null)
                        }
                    } else {
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
