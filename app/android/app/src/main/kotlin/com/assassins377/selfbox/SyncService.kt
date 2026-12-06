package com.assassins377.selfbox

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import java.util.Locale

/// Keeps the process in the foreground while a transfer runs, and, when the
/// user asks, while the screen is off. The Dart engine stays in this process.
/// Swiping the app away stops the service: there is no second Flutter engine.
class SyncService : Service() {
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            updateWake(false)
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }
        val status = intent?.getStringExtra(EXTRA_STATUS) ?: "idle"
        val notification = buildNotification(status)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }
        updateWake(status == "transfer")
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        updateWake(false)
        stopForegroundCompat()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        updateWake(false)
        super.onDestroy()
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= 24) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun updateWake(hold: Boolean) {
        val lock = wake ?: (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "selfbox:transfer")
            .also {
                it.setReferenceCounted(false)
                wake = it
            }
        if (hold) {
            if (!lock.isHeld) lock.acquire(12L * 60L * 60L * 1000L)
        } else if (lock.isHeld) {
            lock.release()
        }
    }

    private fun buildNotification(status: String): Notification {
        val ru = Locale.getDefault().language.equals("ru", ignoreCase = true)
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL,
                if (ru) "Обмен" else "Sync",
                NotificationManager.IMPORTANCE_LOW,
            )
            channel.setShowBadge(false)
            channel.description = if (ru) {
                "Приём, пока экран выключен, и передача файлов"
            } else {
                "Receiving with the screen off, and file transfers"
            }
            manager.createNotificationChannel(channel)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val text = when (status) {
            "transfer" -> if (ru) "Идёт передача" else "Transfer in progress"
            else -> if (ru) "На связи" else "Staying reachable"
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("selfbox")
            .setContentText(text)
            .setOngoing(true)
            .setContentIntent(open)
        if (Build.VERSION.SDK_INT >= 26) builder.setOnlyAlertOnce(true)
        return builder.build()
    }

    companion object {
        const val ACTION_START = "start"
        const val ACTION_STOP = "stop"
        const val EXTRA_STATUS = "status"
        private const val CHANNEL = "selfbox.sync"
        private const val NOTIF_ID = 41
    }
}
