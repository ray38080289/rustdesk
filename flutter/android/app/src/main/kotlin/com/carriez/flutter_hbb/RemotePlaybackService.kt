package com.carriez.flutter_hbb

import ffi.FFI
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

// Remote audio already plays through Rust in this process. Only keep the
// foreground lifetime here, independently of screen sharing and input focus.
class RemotePlaybackService : Service() {
    companion object {
        private const val CHANNEL = "desktop_remote_audio"
        private const val ID = 73024
        private const val STOP = "com.carriez.flutter_hbb.desktop.STOP_PLAYBACK"
        private var requested = false
        private var running = false
        private var error = ""
        var changed: (() -> Unit)? = null

        private fun preferences(context: Context) =
            context.getSharedPreferences("desktop_pointer", Context.MODE_PRIVATE)

        fun remember(context: Context, enabled: Boolean) {
            preferences(context).edit().putBoolean("backgroundAudio", enabled).apply()
        }

        fun state(context: Context): Map<String, Any> {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val visible = NotificationManagerCompat.from(context).areNotificationsEnabled() &&
                (Build.VERSION.SDK_INT < 26 ||
                    manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE)
            return mapOf("enabled" to preferences(context).getBoolean("backgroundAudio", false),
                "running" to running, "pending" to (requested && !running),
                "error" to error, "notifications" to visible)
        }

        fun set(activity: Activity, enabled: Boolean) {
            error = ""
            val intent = Intent(activity, RemotePlaybackService::class.java)
            if (!enabled) {
                requested = false
                activity.stopService(intent)
                return
            }
            if (requested) return
            if (activity.isFinishing || activity.isDestroyed || !activity.hasWindowFocus()) {
                error = "請先回到遠端視窗再開啟"
                return
            }
            requested = true
            try {
                if (Build.VERSION.SDK_INT >= 26) activity.startForegroundService(intent)
                else activity.startService(intent)
            } catch (e: RuntimeException) {
                requested = false
                FFI.logWarning("Background audio start failed: ${e.javaClass.simpleName}")
                error = "無法啟動背景音訊"
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) remember(this, false)
        if (intent?.action == STOP || !requested) {
            requested = false
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "遠端背景音訊", NotificationManager.IMPORTANCE_LOW))
            }
            val stop = PendingIntent.getService(this, ID,
                Intent(this, RemotePlaybackService::class.java).setAction(STOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val notification = NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_lock_silent_mode_off)
                .setContentTitle("RustDesk Desktop")
                .setContentText("遠端背景音訊已開啟")
                .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
                .setOngoing(true)
                .setSilent(true)
                .addAction(android.R.drawable.ic_media_pause, "停止背景播放", stop)
                .build()
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else {
                startForeground(ID, notification)
            }
            running = true
        } catch (e: RuntimeException) {
            requested = false
            FFI.logWarning("Audio foreground service failed: ${e.javaClass.simpleName}")
            error = "前景服務啟動失敗"
            stopSelf()
        }
        changed?.invoke()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        requested = false
        changed?.invoke()
        super.onDestroy()
    }
}
