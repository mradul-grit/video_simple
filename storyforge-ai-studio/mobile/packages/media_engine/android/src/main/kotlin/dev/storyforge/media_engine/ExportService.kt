package dev.storyforge.media_engine

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps the app process alive (and shows a notification) while an export runs, so leaving the
 * app doesn't kill it. The export itself runs in the plugin; this service only holds the process.
 * The notification shows the progress, and when the user is away a second notification says the
 * video is ready (or failed) and opens the app on tap.
 */
class ExportService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val notification = progressNotification(this, -1)
        when {
            Build.VERSION.SDK_INT >= 35 ->
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING)
            Build.VERSION.SDK_INT >= 29 ->
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            else -> startForeground(ID, notification)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_NOT_STICKY

    /** Android 15 caps media-processing services at 6 hours a day; the system calls this at the cap. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    companion object {
        private const val CHANNEL = "storyforge_export"
        private const val CHANNEL_DONE = "storyforge_export_done"
        private const val ID = 4201
        private const val ID_DONE = 4202

        @Volatile private var running = false
        @Volatile private var lastPercent = -1

        fun start(context: Context) {
            ensureChannels(context)
            lastPercent = -1
            notifications(context).cancel(ID_DONE)
            val intent = Intent(context, ExportService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
                running = true
            } catch (e: Exception) {
                // Not allowed right now (e.g. app in background): the export still runs, just without protection.
            }
        }

        /** Updates the ongoing notification; [fraction] is 0..1. Only whole-percent changes repost. */
        fun progress(context: Context, fraction: Double) {
            if (!running) return
            val percent = (fraction * 100).toInt().coerceIn(0, 100)
            if (percent == lastPercent) return
            lastPercent = percent
            runCatching { notifications(context).notify(ID, progressNotification(context, percent)) }
        }

        /** Stops the service. With [ok] non-null and the app in the background, says how it went. */
        fun stop(context: Context, ok: Boolean? = null) {
            running = false
            context.stopService(Intent(context, ExportService::class.java))
            if (ok == null || inForeground()) return
            ensureChannels(context)
            val builder = builder(context, CHANNEL_DONE)
                .setContentTitle(if (ok) "Your video is ready" else "Export failed")
                .setContentText(if (ok) "Tap to save or share it." else "Tap to open StoryForge and try again.")
                .setSmallIcon(if (ok) android.R.drawable.stat_sys_download_done else android.R.drawable.stat_notify_error)
                .setAutoCancel(true)
            openApp(context)?.let { builder.setContentIntent(it) }
            runCatching { notifications(context).notify(ID_DONE, builder.build()) }
        }

        private fun progressNotification(context: Context, percent: Int): Notification {
            ensureChannels(context)
            val builder = builder(context, CHANNEL)
                .setContentTitle("Exporting your video")
                .setContentText(if (percent < 0) "Starting\u2026" else "$percent% \u00b7 you can leave the app")
                .setSmallIcon(android.R.drawable.stat_sys_upload)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setProgress(100, percent.coerceAtLeast(0), percent < 0)
            openApp(context)?.let { builder.setContentIntent(it) }
            return builder.build()
        }

        private fun builder(context: Context, channel: String): Notification.Builder =
            if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel) else Notification.Builder(context)

        private fun notifications(context: Context) =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val manager = notifications(context)
            if (manager.getNotificationChannel(CHANNEL) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Video export", NotificationManager.IMPORTANCE_LOW),
                )
            }
            if (manager.getNotificationChannel(CHANNEL_DONE) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_DONE, "Export finished", NotificationManager.IMPORTANCE_DEFAULT),
                )
            }
        }

        private fun openApp(context: Context): PendingIntent? {
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
            launch.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            return PendingIntent.getActivity(
                context,
                0,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun inForeground(): Boolean {
            val info = ActivityManager.RunningAppProcessInfo()
            ActivityManager.getMyMemoryState(info)
            return info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        }
    }
}
