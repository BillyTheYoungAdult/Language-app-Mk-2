package com.will.vocab_trainer

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

// A "microphone" foreground service. Android only lets an app use the
// microphone in the background (screen locked) while one is running, and it
// must show a notification. It does nothing else: the recording itself happens
// in Dart (the record package). Started when a session with pronunciation
// grading begins, stopped when it ends.
//
// It's separate from audio_service's playback service on purpose: on
// Android 14+, a service declared for the microphone can't even start without
// the microphone permission, which would break every session for someone who
// never turned grading on.
class MicService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(ID, notification)
            }
        } catch (e: Exception) {
            // No microphone permission (Android 14+ checks it here): carry on
            // without; grading then only works with the screen on.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Pronunciation grading", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("Pronunciation grading")
            .setContentText("Listens during your turn, then stops.")
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val ID = 2
        private const val CHANNEL = "pronunciation_grading"
    }
}
