package com.tasklens.app.reminder

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.tasklens.app.MainActivity
import com.tasklens.app.R

data class ChannelStateSnapshot(
    val notificationsEnabled: Boolean,
    val channelExists: Boolean,
    val importance: Int,
    val hasSound: Boolean,
    val vibrationEnabled: Boolean
)

object NotificationFactory {
    private val pattern = longArrayOf(0, 450, 220, 450, 220, 650)
    fun preferences(context: Context) =
        context.getSharedPreferences("reminder_delivery", Context.MODE_PRIVATE)

    fun urgent(context: Context) = preferences(context).getBoolean("urgent", false)
    private fun vibrate(context: Context) = preferences(context).getBoolean("vibrate", true)
    fun channelId(context: Context): String {
        val base = if (urgent(context)) "task_alarm" else "task_deadline_reminders"
        return if (vibrate(context)) base else base + "_sound_only"
    }

    private fun tone(context: Context) = if (urgent(context))
        android.provider.Settings.System.DEFAULT_ALARM_ALERT_URI
    else android.provider.Settings.System.DEFAULT_NOTIFICATION_URI
    const val EXTRA_TASK_ID = "task_id"

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(channelId(context)) != null) {
            return
        }
        val channel = NotificationChannel(
            channelId(context),
            (if (urgent(context)) "截止闹钟" else "任务截止提醒") +
                (if (vibrate(context)) "（振动）" else "（仅声音）"),
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "TaskLens 截止时间到期前提醒通知（声音与震动由系统通知渠道控制）"
            val usage = if (urgent(context)) android.media.AudioAttributes.USAGE_ALARM
                else android.media.AudioAttributes.USAGE_NOTIFICATION
            setSound(tone(context), android.media.AudioAttributes.Builder().setUsage(usage).build())
            if (vibrate(context)) vibrationPattern = pattern
            enableVibration(vibrate(context))
            enableLights(true)
        }
        manager.createNotificationChannel(channel)
    }

    fun readChannelState(context: Context): ChannelStateSnapshot {
        ensureChannel(context)
        val notificationsEnabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return ChannelStateSnapshot(
                notificationsEnabled = notificationsEnabled,
                channelExists = true,
                importance = NotificationManagerCompat.IMPORTANCE_HIGH,
                hasSound = true,
                vibrationEnabled = vibrate(context)
            )
        }
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = manager.getNotificationChannel(channelId(context))
        return if (channel == null) {
            ChannelStateSnapshot(
                notificationsEnabled = notificationsEnabled,
                channelExists = false,
                importance = NotificationManager.IMPORTANCE_NONE,
                hasSound = false,
                vibrationEnabled = false
            )
        } else {
            ChannelStateSnapshot(
                notificationsEnabled = notificationsEnabled,
                channelExists = true,
                importance = channel.importance,
                hasSound = channel.sound != null,
                vibrationEnabled = channel.shouldVibrate()
            )
        }
    }

    fun showReminderNotification(
        context: Context,
        platformNotificationId: Int,
        taskId: String,
        title: String,
        body: String
    ) {
        ensureChannel(context)
        val tapIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_TASK_ID, taskId)
        }
        val tapPendingIntent = PendingIntent.getActivity(
            context,
            platformNotificationId,
            tapIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(context, channelId(context))
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title.ifBlank { "任务即将截止" })
            .setContentText(body.ifBlank { "请打开 TaskLens 查看任务详情" })
            .setStyle(NotificationCompat.BigTextStyle().bigText(body.ifBlank { "请打开 TaskLens 查看任务详情" }))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .apply {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    val stream = if (urgent(context)) android.media.AudioManager.STREAM_ALARM
                        else android.media.AudioManager.STREAM_NOTIFICATION
                    setSound(tone(context), stream)
                    if (vibrate(context)) setVibrate(pattern)
                }
            }
            .setAutoCancel(true)
            .setContentIntent(tapPendingIntent)
            .build()

        try {
            NotificationManagerCompat.from(context).notify(platformNotificationId, notification)
        } catch (_: SecurityException) {
            // Android 13+ 未授予 POST_NOTIFICATIONS 时安全忽略，不崩溃
        }
    }
}
