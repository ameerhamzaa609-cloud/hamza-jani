package com.example.hamza_jani

import android.Manifest
import android.app.DownloadManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var pendingMediaResult: MethodChannel.Result? = null
    private var pendingMediaUrl: String? = null
    private var pendingMediaName: String? = null
    private var pendingMediaMime: String? = null
    private val mediaPermissionRequestCode = 9042

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "hamza_jani/media"
        ).setMethodCallHandler { call, result ->
            if (call.method != "downloadMedia") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val mediaUrl = call.argument<String>("url")?.trim().orEmpty()
            val requestedName = call.argument<String>("fileName")?.trim().orEmpty()
            val mimeType = call.argument<String>("mimeType")?.trim().orEmpty()
            if (mediaUrl.isEmpty() || requestedName.isEmpty()) {
                result.error("invalid_media", "Media URL or file name is missing.", null)
                return@setMethodCallHandler
            }

            val safeName = requestedName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                .ifEmpty { "HamzaJani_media" }

            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                    PackageManager.PERMISSION_GRANTED
            ) {
                pendingMediaResult = result
                pendingMediaUrl = mediaUrl
                pendingMediaName = safeName
                pendingMediaMime = mimeType
                requestPermissions(
                    arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                    mediaPermissionRequestCode
                )
                return@setMethodCallHandler
            }

            enqueueMediaDownload(mediaUrl, safeName, mimeType, result)
        }
    }

    private fun enqueueMediaDownload(
        mediaUrl: String,
        fileName: String,
        mimeType: String,
        result: MethodChannel.Result
    ) {
        try {
            val request = DownloadManager.Request(Uri.parse(mediaUrl))
                .setTitle(fileName)
                .setDescription("Downloading from Hamza Jani")
                .setNotificationVisibility(
                    DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED
                )
                .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, fileName)
            if (mimeType.isNotEmpty()) request.setMimeType(mimeType)
            val manager = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
            val downloadId = manager.enqueue(request)
            result.success(downloadId)
        } catch (error: Exception) {
            result.error("download_failed", error.message, null)
        }
    }

    @Deprecated("Deprecated in Android API")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != mediaPermissionRequestCode) return

        val result = pendingMediaResult
        val url = pendingMediaUrl
        val name = pendingMediaName
        val mime = pendingMediaMime
        pendingMediaResult = null
        pendingMediaUrl = null
        pendingMediaName = null
        pendingMediaMime = null

        if (result == null) return
        if (grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED &&
            url != null && name != null
        ) {
            enqueueMediaDownload(url, name, mime.orEmpty(), result)
        } else {
            result.error(
                "storage_permission_denied",
                "Storage permission is required to save this media.",
                null
            )
        }
    }
}
