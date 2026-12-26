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
    private var activeCallChannel: MethodChannel? = null

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: android.content.res.Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        activeCallChannel?.invokeMethod("pipModeChanged", isInPictureInPictureMode)
    }

    private fun updatePictureInPictureParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val builder = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
            // Android 12+ can enter PiP as the user leaves the app. This is
            // more reliable than relying only on onUserLeaveHint(), which is
            // not delivered for every system navigation gesture.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                builder.setAutoEnterEnabled(videoCallConnected)
                builder.setSeamlessResizeEnabled(true)
            }
            setPictureInPictureParams(builder.build())
        } catch (error: Exception) {
            android.util.Log.w("HamzaJani", "Could not update call picture-in-picture parameters", error)
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (videoCallConnected && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                updatePictureInPictureParams()
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                    enterPictureInPictureMode(
                        PictureInPictureParams.Builder()
                            .setAspectRatio(Rational(16, 9))
                            .build()
                    )
                }
            } catch (error: Exception) {
                android.util.Log.w("HamzaJani", "Could not enter call picture-in-picture", error)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        activeCallChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "hamza_jani/active_call"
        )
        activeCallChannel?.setMethodCallHandler { call, result ->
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
                    updatePictureInPictureParams()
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
