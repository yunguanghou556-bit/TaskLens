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

    @Suppress("DEPRECATION")
    fun motor(context: Context): android.os.Vibrator = if (Build.VERSION.SDK_INT >= 31) {
        requireNotNull(context.getSystemService(android.os.VibratorManager::class.java)).defaultVibrator
    } else context.getSystemService(Context.VIBRATOR_SERVICE) as android.os.Vibrator

    private var activeId = -1
    const val DISMISS = "com.tasklens.app.DISMISS"
    const val MUTE = "com.tasklens.app.MUTE"

    fun pending(context: Context) =
        context.getSharedPreferences("pending_reminder_mutes", Context.MODE_PRIVATE)

    fun muted(context: Context, taskId: String, revision: Int) =
        pending(context).contains("$revision:$taskId")

    @Synchronized fun dismiss(context: Context, id: Int) {
        NotificationManagerCompat.from(context).cancel(id)
        if (activeId == id) stop(context)
    }

    @Volatile var activeUntil = 0L
        private set
    @Volatile var onPulse: (() -> Unit)? = null

    @Synchronized fun stop(context: Context) {
        if (activeUntil > android.os.SystemClock.elapsedRealtime()) motor(context).cancel()
        activeUntil = 0L
        onPulse?.invoke()
    }

    @Suppress("DEPRECATION")
    @Synchronized fun pulse(context: Context, reminder: Boolean = false): String = runCatching {
        val state = readChannelState(context)
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        val alarm = urgent(context)
        val filter = manager.currentInterruptionFilter
        val audio = requireNotNull(context.getSystemService(android.media.AudioManager::class.java))
        val motor = motor(context)
        if (!reminder && activeUntil > android.os.SystemClock.elapsedRealtime()) {
            return "请先停止当前提醒"
        }
        // 30 个周期，每周期 750 ms 振动、250 ms 间隔。最后一段后不再重复。
        val timings = if (reminder) LongArray(60) {
            when { it == 0 -> 0L; it % 2 == 1 -> 750L; else -> 250L }
        } else pattern
        when {
            !motor.hasVibrator() -> "未检测到振动器"
            !vibrate(context) -> "请先打开应用内震动开关"
            !state.notificationsEnabled || !state.vibrationEnabled ||
                state.importance < NotificationManager.IMPORTANCE_DEFAULT ->
                "请允许通知、提高通知重要性并开启渠道振动"
            filter != NotificationManager.INTERRUPTION_FILTER_ALL &&
                !(alarm && filter == NotificationManager.INTERRUPTION_FILTER_ALARMS) ->
                "勿扰模式已开启，未追加振动"
            !alarm && audio.ringerMode == android.media.AudioManager.RINGER_MODE_SILENT ->
                "手机当前处于静音模式"
            else -> {
                val attrs = android.media.AudioAttributes.Builder().setUsage(
                    if (alarm) android.media.AudioAttributes.USAGE_ALARM
                    else android.media.AudioAttributes.USAGE_NOTIFICATION
                ).build()
                if (Build.VERSION.SDK_INT >= 26) {
                    val effect = android.os.VibrationEffect.createWaveform(
                        timings, IntArray(timings.size) { if (it % 2 == 1) 255 else 0 }, -1
                    )
                    if (Build.VERSION.SDK_INT >= 33) {
                        motor.vibrate(effect, android.os.VibrationAttributes.Builder()
                            .setUsage(if (alarm) android.os.VibrationAttributes.USAGE_ALARM
                                else android.os.VibrationAttributes.USAGE_NOTIFICATION).build())
                    } else motor.vibrate(effect, attrs)
                } else motor.vibrate(timings, -1, attrs)
                if (reminder) {
                    activeUntil = android.os.SystemClock.elapsedRealtime() + timings.sum()
                    onPulse?.invoke()
                }
                "已请求三段振动。若无感觉，请检查系统通知振动强度和省电限制"
            }
        }
    }.getOrDefault("振动请求失败，请检查系统设置")

    @Synchronized fun showReminderNotification(
        context: Context,
        platformNotificationId: Int,
        taskId: String,
        revision: Int,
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

        if (muted(context, taskId, revision)) return
        fun actionIntent(name: String): PendingIntent {
            val target = Intent(context, ReminderReceiver::class.java).apply {
                action = name
                putExtra(AlarmScheduler.EXTRA_NOTIFICATION_ID, platformNotificationId)
                putExtra(AlarmScheduler.EXTRA_SCHEDULE_REVISION, revision)
                putExtra(EXTRA_TASK_ID, taskId)
            }
            return PendingIntent.getBroadcast(context, platformNotificationId, target,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val dismiss = actionIntent(DISMISS)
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
            .addAction(R.drawable.ic_notification, "关闭本次", dismiss)
            .addAction(R.drawable.ic_notification, "关闭后续", actionIntent(MUTE))
            .setDeleteIntent(dismiss)
            .setAutoCancel(true)
            .setContentIntent(tapPendingIntent)
            .build()

        try {
            NotificationManagerCompat.from(context).notify(platformNotificationId, notification)
            activeId = platformNotificationId
            pulse(context, reminder = true)
        } catch (_: SecurityException) {
            // Android 13+ 未授予 POST_NOTIFICATIONS 时安全忽略，不崩溃
        }
    }
}
