package com.example.hamza_jani

import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Rational
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var callChannel: MethodChannel? = null
    private var videoCallActive = false
    private var pendingSetupPermissionResult: MethodChannel.Result? = null

    private val pipHangupReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ACTION_PIP_HANGUP) {
                callChannel?.invokeMethod("pipHangup", null)
            }
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        val filter = IntentFilter(ACTION_PIP_HANGUP)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(pipHangupReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(pipHangupReceiver, filter)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        callChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "hamza_jani/call_alerts"
        )
        callChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "createPersonalShortcut" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.error("unsupported", "Personal home-screen shortcuts require Android 8.0 or newer.", null)
                    } else {
                        try {
                            val imagePath = call.argument<String>("imagePath")
                            if (imagePath.isNullOrBlank()) {
                                result.error("missing_image", "Choose a picture first.", null)
                            } else {
                                result.success(createPersonalShortcut(imagePath))
                            }
                        } catch (error: Exception) {
                            result.error("shortcut_failed", error.message, null)
                        }
                    }
                }
                "canUseFullScreenIntent" -> {
                    val notificationManager = getSystemService(NotificationManager::class.java)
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
                "getSetupStatus" -> result.success(getSetupStatus())
                "requestSetupPermissions" -> requestSetupPermissions(result)
                "openNotificationSettings" -> openSettingsIntent(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName), result
                )
                "openBatterySettings" -> openSettingsIntent(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")), result
                )
                "setCallActive" -> {
                    videoCallActive = call.argument<Boolean>("active") == true
                    result.success(true)
                }
                "enterPictureInPicture" -> result.success(enterCallPictureInPicture())
                else -> result.notImplemented()
            }
        }
    }

    @android.annotation.TargetApi(26)
    private fun createPersonalShortcut(imagePath: String): Boolean {
        val manager = getSystemService(ShortcutManager::class.java)
        if (manager?.isRequestPinShortcutSupported != true) return false

        val source = BitmapFactory.decodeFile(imagePath)
            ?: throw IllegalArgumentException("The selected picture could not be opened.")
        val side = 192
        // Leave a one-pixel border outside the crop so createBitmap always returns a separate bitmap.
        val scale = maxOf((side + 1).toFloat() / source.width, (side + 1).toFloat() / source.height)
        val scaledWidth = (source.width * scale).toInt().coerceAtLeast(side)
        val scaledHeight = (source.height * scale).toInt().coerceAtLeast(side)
        val scaled = Bitmap.createScaledBitmap(source, scaledWidth, scaledHeight, true)
        val left = (scaledWidth - side) / 2
        val top = (scaledHeight - side) / 2
        val iconBitmap = Bitmap.createBitmap(scaled, left, top, side, side)
        if (scaled !== source) scaled.recycle()
        source.recycle()

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val shortcut = ShortcutInfo.Builder(this, "hamza_jani_personal_home_icon")
            .setShortLabel("Hamza Jani")
            .setLongLabel("Hamza Jani")
            .setIcon(Icon.createWithBitmap(iconBitmap))
            .setIntent(launchIntent)
            .build()
        return manager.requestPinShortcut(shortcut, null)
    }

    private fun getSetupStatus(): Map<String, Boolean> {
        val notificationManager = getSystemService(NotificationManager::class.java)
        val systemNotificationsEnabled = Build.VERSION.SDK_INT < 24 ||
            notificationManager?.areNotificationsEnabled() == true
        val notifications = if (Build.VERSION.SDK_INT >= 33) {
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == android.content.pm.PackageManager.PERMISSION_GRANTED
        } else {
            systemNotificationsEnabled
        }
        val fullScreen = Build.VERSION.SDK_INT < 34 || (notificationManager?.canUseFullScreenIntent() == true)
        val powerManager = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        val batteryUnrestricted = Build.VERSION.SDK_INT < 23 || powerManager.isIgnoringBatteryOptimizations(packageName)
        return mapOf(
            "notifications" to (notifications && systemNotificationsEnabled),
            "fullScreen" to fullScreen,
            "microphone" to (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED),
            "camera" to (checkSelfPermission(android.Manifest.permission.CAMERA) == android.content.pm.PackageManager.PERMISSION_GRANTED),
            "batteryUnrestricted" to batteryUnrestricted
        )
    }

    private fun requestSetupPermissions(result: MethodChannel.Result) {
        if (pendingSetupPermissionResult != null) {
            result.error("request_in_progress", "A permission request is already in progress.", null)
            return
        }
        val requested = mutableListOf(android.Manifest.permission.RECORD_AUDIO, android.Manifest.permission.CAMERA)
        val missing = requested.filter {
            checkSelfPermission(it) != android.content.pm.PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            result.success(getSetupStatus())
            return
        }
        pendingSetupPermissionResult = result
        requestPermissions(missing.toTypedArray(), SETUP_PERMISSION_REQUEST)
    }

    private fun openSettingsIntent(intent: Intent, result: MethodChannel.Result) {
        try {
            startActivity(intent)
            result.success(true)
        } catch (error: Exception) {
            result.error("settings_unavailable", error.message, null)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == SETUP_PERMISSION_REQUEST) {
            pendingSetupPermissionResult?.success(getSetupStatus())
            pendingSetupPermissionResult = null
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (videoCallActive) enterCallPictureInPicture()
    }

    private fun enterCallPictureInPicture(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !videoCallActive) return false
        return try {
            val hangupIntent = PendingIntent.getBroadcast(
                this,
                7301,
                Intent(ACTION_PIP_HANGUP).setPackage(packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val hangupAction = RemoteAction(
                Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
                "End call",
                "End call",
                hangupIntent
            )
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(9, 16))
                .setActions(listOf(hangupAction))
                .build()
            enterPictureInPictureMode(params)
        } catch (error: Exception) {
            android.util.Log.w("HamzaJani", "Could not enter call picture-in-picture", error)
            false
        }
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(pipHangupReceiver)
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    companion object {
        private const val ACTION_PIP_HANGUP = "com.example.hamza_jani.PIP_HANGUP"
        private const val SETUP_PERMISSION_REQUEST = 7421
    }
}
