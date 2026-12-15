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
    fun channelId(context: Context, withVibration: Boolean = vibrate(context)): String {
        val base = if (urgent(context)) "task_alarm" else "task_deadline_reminders"
        return if (withVibration) base else base + "_sound_only"
    }

    private fun tone(context: Context) = if (urgent(context))
        android.provider.Settings.System.DEFAULT_ALARM_ALERT_URI
    else android.provider.Settings.System.DEFAULT_NOTIFICATION_URI
    const val EXTRA_TASK_ID = "task_id"

    fun ensureChannel(context: Context, withVibration: Boolean = vibrate(context)) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(channelId(context, withVibration)) != null) {
            return
        }
        val channel = NotificationChannel(
            channelId(context, withVibration),
            (if (urgent(context)) "截止闹钟" else "任务截止提醒") +
                (if (withVibration) "（振动）" else "（仅声音）"),
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "TaskLens 截止时间到期前提醒通知（声音与震动由系统通知渠道控制）"
            val usage = if (urgent(context)) android.media.AudioAttributes.USAGE_ALARM
                else android.media.AudioAttributes.USAGE_NOTIFICATION
            setSound(tone(context), android.media.AudioAttributes.Builder().setUsage(usage).build())
            if (withVibration) vibrationPattern = pattern
            enableVibration(withVibration)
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

    data class ActivePulse(val id: Int, val task: String, val title: String, val until: Long)
    @Volatile var active: ActivePulse? = null
        private set
    private var runningMotor: android.os.Vibrator? = null

    fun vibrationMuted(context: Context, task: String) =
        preferences(context).getBoolean("quiet_task_$task", false)

    fun mutedTaskIds(context: Context): List<String> =
        preferences(context).all.entries
            .filter { it.key.startsWith("quiet_task_") && it.value == true }
            .map { it.key.removePrefix("quiet_task_") }
            .filter { it.isNotEmpty() }

    @Synchronized fun replaceMutedTaskIds(context: Context, taskIds: Set<String>) {
        val prefs = preferences(context)
        val editor = prefs.edit()
        for (key in prefs.all.keys) {
            if (key.startsWith("quiet_task_")) {
                editor.remove(key)
            }
        }
        for (id in taskIds) {
            if (id.isNotBlank()) {
                editor.putBoolean("quiet_task_$id", true)
            }
        }
        editor.apply()
    }

    @Synchronized fun clearPendingMutes(context: Context) {
        pending(context).edit().clear().apply()
    }

    @Synchronized fun setVibrationMuted(context: Context, task: String, muted: Boolean) {
        val editor = preferences(context).edit()
        if (muted) editor.putBoolean("quiet_task_$task", true)
        else editor.remove("quiet_task_$task")
        editor.apply()
        if (muted && active?.task == task) stop(context)
    }

    @Synchronized fun stopFromDialog(context: Context, pulse: ActivePulse, future: Boolean) {
        if (active !== pulse) return
        if (future) setVibrationMuted(context, pulse.task, true)
        else stop(context)
    }

    const val DISMISS = "com.tasklens.app.DISMISS"
    const val MUTE = "com.tasklens.app.MUTE"

    fun pending(context: Context) =
        context.getSharedPreferences("pending_reminder_mutes", Context.MODE_PRIVATE)

    fun muted(context: Context, taskId: String, revision: Int) =
        pending(context).contains("$revision:$taskId")

    @Synchronized fun dismiss(context: Context, id: Int) {
        NotificationManagerCompat.from(context).cancel(id)
        if (active?.id == id) stop(context)
    }

    private val activeUntil: Long get() = active?.until ?: 0L
    @Volatile var onPulse: (() -> Unit)? = null

    @Synchronized fun stop(context: Context) {
        val current = active
        active = null
        if (current != null && current.until > android.os.SystemClock.elapsedRealtime()) {
            // 通知渠道和应用可能分别启动了振动，两者均需取消。
            NotificationManagerCompat.from(context).cancel(current.id)
            runCatching { runningMotor?.cancel() }
        }
        runningMotor = null
        onPulse?.invoke()
    }

    @Suppress("DEPRECATION")
    @Synchronized fun pulse(context: Context, id: Int = -1, task: String = "", title: String = ""): String = runCatching {
        val state = readChannelState(context)
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        val alarm = urgent(context)
        val filter = manager.currentInterruptionFilter
        val audio = requireNotNull(context.getSystemService(android.media.AudioManager::class.java))
        val reminder = id > 0
        val motor = motor(context.applicationContext)
        if (!reminder && activeUntil > android.os.SystemClock.elapsedRealtime()) {
            return "请先停止当前提醒"
        }
        // 有限波形由系统计时，退出应用也无需依靠 Dart 定时器终止。
        val timings = if (reminder) longArrayOf(
            0, 800, 250, 800, 250, 800, 250, 800, 250, 800
        ) else pattern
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
                    runningMotor = motor
                    active = ActivePulse(id, task, title, android.os.SystemClock.elapsedRealtime() + timings.sum())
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
        val shouldPulse = vibrate(context) && !vibrationMuted(context, taskId)
        if (!shouldPulse && vibrate(context)) {
            val original = readChannelState(context)
            if (!original.notificationsEnabled || original.importance == NotificationManager.IMPORTANCE_NONE) return
        }
        ensureChannel(context, shouldPulse)
        val notification = NotificationCompat.Builder(context, channelId(context, shouldPulse))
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
                    if (shouldPulse) setVibrate(pattern)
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
            if (shouldPulse) pulse(context, platformNotificationId, taskId, title)
        } catch (_: SecurityException) {
            // Android 13+ 未授予 POST_NOTIFICATIONS 时安全忽略，不崩溃
        }
    }
}
