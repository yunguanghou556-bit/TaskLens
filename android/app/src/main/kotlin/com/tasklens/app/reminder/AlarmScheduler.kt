package com.tasklens.app.reminder

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

enum class AlarmScheduleStatus(val wireValue: String) {
    EXACT_SCHEDULED("exactScheduled"),
    INEXACT_SCHEDULED("inexactScheduled"),
    PERMISSION_DENIED("permissionDenied"),
    FAILED("failed")
}

data class AlarmScheduleOutcome(
    val status: AlarmScheduleStatus,
    val reason: String? = null
)

data class ReconcileOutcome(
    val totalActiveFuture: Int,
    val scheduledCount: Int,
    val exactCount: Int,
    val inexactCount: Int,
    val failedCount: Int,
    val status: String
)

object AlarmScheduler {
    const val ACTION_REMINDER_TRIGGER = "com.tasklens.app.ACTION_REMINDER_TRIGGER"
    const val EXTRA_NOTIFICATION_ID = "platform_notification_id"
    const val EXTRA_SCHEDULE_REVISION = "schedule_revision"
    const val MAX_ACTIVE_ALARMS = 400

    fun canScheduleExactAlarms(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return true
        }
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return alarmManager.canScheduleExactAlarms()
    }

    fun upsert(
        context: Context,
        platformNotificationId: Int,
        scheduleRevision: Int,
        triggerAtUtcMs: Long
    ): AlarmScheduleOutcome {
        if (platformNotificationId <= 0) {
            return AlarmScheduleOutcome(AlarmScheduleStatus.FAILED, "invalid_platform_notification_id")
        }

        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pendingIntent = buildTriggerPendingIntent(
            context = context,
            platformNotificationId = platformNotificationId,
            scheduleRevision = scheduleRevision
        )

        val exactAllowed = canScheduleExactAlarms(context)
        if (exactAllowed) {
            try {
                if (NotificationFactory.urgent(context)) {
                    val show = PendingIntent.getActivity(
                        context, 0, Intent(context, com.tasklens.app.MainActivity::class.java),
                        PendingIntent.FLAG_IMMUTABLE
                    )
                    alarmManager.setAlarmClock(
                        AlarmManager.AlarmClockInfo(triggerAtUtcMs, show), pendingIntent
                    )
                } else alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtUtcMs,
                    pendingIntent
                )
                return AlarmScheduleOutcome(AlarmScheduleStatus.EXACT_SCHEDULED)
            } catch (_: SecurityException) {
                // 权限在检查后被撤销，安全降级到非精确提醒
            } catch (e: Exception) {
                return AlarmScheduleOutcome(
                    AlarmScheduleStatus.FAILED,
                    "exact_alarm_error_${e.javaClass.simpleName}"
                )
            }
        }

        return try {
            alarmManager.setAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                triggerAtUtcMs,
                pendingIntent
            )
            AlarmScheduleOutcome(
                status = AlarmScheduleStatus.INEXACT_SCHEDULED,
                reason = "exact_alarm_not_granted_degraded_to_inexact"
            )
        } catch (e: Exception) {
            AlarmScheduleOutcome(
                status = AlarmScheduleStatus.FAILED,
                reason = "inexact_alarm_error_${e.javaClass.simpleName}"
            )
        }
    }

    fun cancel(context: Context, platformNotificationId: Int) {
        if (platformNotificationId <= 0) return
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            action = ACTION_REMINDER_TRIGGER
        }
        val existing = PendingIntent.getBroadcast(
            context,
            platformNotificationId,
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (existing != null) {
            alarmManager.cancel(existing)
            existing.cancel()
        }
    }

    fun reconcileFromProjection(context: Context): ReconcileOutcome {
        val nowMs = System.currentTimeMillis()
        val queryResult = ProjectionReader.readFutureActiveProjections(
            context = context,
            nowUtcMs = nowMs,
            limit = MAX_ACTIVE_ALARMS
        )
        val records = queryResult.getOrElse {
            return ReconcileOutcome(
                totalActiveFuture = 0,
                scheduledCount = 0,
                exactCount = 0,
                inexactCount = 0,
                failedCount = 1,
                status = "projection_read_failed"
            )
        }

        var exactCount = 0
        var inexactCount = 0
        var failedCount = 0

        for (record in records) {
            if (NotificationFactory.muted(context, record.taskId, record.scheduleRevision)) continue
            val outcome = upsert(
                context = context,
                platformNotificationId = record.platformNotificationId,
                scheduleRevision = record.scheduleRevision,
                triggerAtUtcMs = record.triggerAtUtcMs
            )
            when (outcome.status) {
                AlarmScheduleStatus.EXACT_SCHEDULED -> exactCount++
                AlarmScheduleStatus.INEXACT_SCHEDULED -> inexactCount++
                AlarmScheduleStatus.PERMISSION_DENIED,
                AlarmScheduleStatus.FAILED -> failedCount++
            }
        }

        return ReconcileOutcome(
            totalActiveFuture = records.size,
            scheduledCount = exactCount + inexactCount,
            exactCount = exactCount,
            inexactCount = inexactCount,
            failedCount = failedCount,
            status = if (failedCount == 0) "ok" else "partial_failed"
        )
    }

    private fun buildTriggerPendingIntent(
        context: Context,
        platformNotificationId: Int,
        scheduleRevision: Int
    ): PendingIntent {
        val intent = Intent(context, ReminderReceiver::class.java).apply {
            action = ACTION_REMINDER_TRIGGER
            putExtra(EXTRA_NOTIFICATION_ID, platformNotificationId)
            putExtra(EXTRA_SCHEDULE_REVISION, scheduleRevision)
        }
        return PendingIntent.getBroadcast(
            context,
            platformNotificationId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}
