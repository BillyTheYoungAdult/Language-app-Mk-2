package com.will.vocab_trainer

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

// A "data sync" foreground service, so making a course's audio carries on
// with the screen off. Android allows that only while a notification shows.
// It also holds a partial wake lock (the screen can sleep, the processor
// keeps going). It does no work itself: the audio is made in Dart; this just
// keeps the app awake. Started when Generate or Generate all begins, stopped
// when the last deck is done (lib/ai/background_work.dart).
class WorkService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "Working…"
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(ID, notification(this, text), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(ID, notification(this, text))
            }
        } catch (e: Exception) {
            // Android refused (e.g. the app wasn't on screen): carry on
            // without; the work still goes on while the app is open.
            stopSelf()
            return START_NOT_STICKY
        }
        if (wakeLock == null) {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "vocab_trainer:audio").apply {
                // A safety limit, in case the app never says it's done.
                acquire(2 * 60 * 60 * 1000L)
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    companion object {
        private const val ID = 3
        private const val CHANNEL = "making_audio"
        const val EXTRA_TEXT = "text"

        fun notification(context: Context, text: String): Notification {
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                val manager = context.getSystemService(NotificationManager::class.java)
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Making audio", NotificationManager.IMPORTANCE_LOW)
                )
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            return builder
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Making your course's audio")
                .setContentText(text)
                .setOngoing(true)
                .build()
        }

        /// Changes the notification's text without restarting the service.
        fun update(context: Context, text: String) {
            context.getSystemService(NotificationManager::class.java)
                .notify(ID, notification(context, text))
        }
    }
}
