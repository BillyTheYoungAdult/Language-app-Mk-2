package com.will.vocab_trainer

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// AudioServiceActivity is a FlutterActivity that shares its Flutter engine with
// audio_service's background service, so Dart code keeps running when the
// screen is locked.
//
// Also connects the Dart side to its Android services and permissions: the
// service that keeps audio-making going with the screen off
// (lib/support/background_work.dart), the microphone service for grading with
// the screen locked (lib/grading/microphone.dart), and the notifications
// permission (lib/support/notifications.dart).
class MainActivity : AudioServiceActivity() {
    /// The Dart side's "may I show notifications?", waiting for your answer.
    private var pendingPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val context = applicationContext

        MethodChannel(messenger, "vocab_trainer/background_work")
            .setMethodCallHandler { call, result ->
                val intent = Intent(context, WorkService::class.java)
                val text = call.arguments as? String ?: ""
                when (call.method) {
                    "start" -> startService(context, intent.putExtra(WorkService.EXTRA_TEXT, text), result)
                    "update" -> {
                        WorkService.update(context, text)
                        result.success(null)
                    }
                    "stop" -> {
                        context.stopService(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, "vocab_trainer/mic_service")
            .setMethodCallHandler { call, result ->
                val intent = Intent(context, MicService::class.java)
                when (call.method) {
                    "start" -> startService(context, intent, result)
                    "stop" -> {
                        context.stopService(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, "vocab_trainer/notifications")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enabled" -> result.success(notificationsEnabled())
                    "request" -> requestNotifications(result)
                    "openSettings" -> {
                        openNotificationSettings()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun notificationsEnabled(): Boolean =
        if (Build.VERSION.SDK_INT >= 24) {
            getSystemService(NotificationManager::class.java).areNotificationsEnabled()
        } else {
            true
        }

    /// Shows Android's "Allow notifications?" (Android 13 and later). If
    /// you've already said no twice, Android doesn't show it and answers no
    /// straight away; the Dart side then offers the settings instead.
    private fun requestNotifications(result: MethodChannel.Result) {
        val needsAsking = Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        if (!needsAsking || pendingPermission != null) {
            result.success(notificationsEnabled())
            return
        }
        pendingPermission = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATIONS_REQUEST) {
            pendingPermission?.success(
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
            pendingPermission = null
        }
    }

    /// This app's page in Android's notification settings.
    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
        }
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun startService(context: Context, intent: Intent, result: MethodChannel.Result) {
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
            result.success(null)
        } catch (e: Exception) {
            // E.g. Android refusing because the app isn't on screen. The work
            // still goes on while the app is open.
            result.error("start_failed", e.message, null)
        }
    }

    companion object {
        private const val NOTIFICATIONS_REQUEST = 4801
    }
}
