package com.tasklens.app.reminder

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import java.util.concurrent.Executors

class ReminderReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != AlarmScheduler.ACTION_REMINDER_TRIGGER) {
            return
        }

        val notificationId = intent.getIntExtra(AlarmScheduler.EXTRA_NOTIFICATION_ID, -1)
        val intentRevision = intent.getIntExtra(AlarmScheduler.EXTRA_SCHEDULE_REVISION, -1)
        if (notificationId <= 0 || intentRevision <= 0) {
            Log.w(TAG, "ignored_invalid_intent id=$notificationId rev=$intentRevision")
            return
        }

        val appContext = context.applicationContext
        val pendingResult = goAsync()
        executor.execute {
            try {
                handleReminderTrigger(appContext, notificationId, intentRevision)
            } finally {
                pendingResult.finish()
            }
        }
    }

    private fun handleReminderTrigger(
        context: Context,
        notificationId: Int,
        intentRevision: Int
    ) {
        when (val readResult = ProjectionReader.readByNotificationId(context, notificationId)) {
            is ProjectionReadResult.Found -> {
                val record = readResult.record
                if (!record.active || record.isCompleted) {
                    Log.i(TAG, "suppressed_inactive_or_completed id=$notificationId")
                    return
                }
                if (record.scheduleRevision != intentRevision) {
                    Log.i(
                        TAG,
                        "suppressed_stale_revision id=$notificationId expected=${record.scheduleRevision} got=$intentRevision"
                    )
                    return
                }

                val nowMs = System.currentTimeMillis()
                // 若系统时间被大幅回拨导致尚未到达触发时间，则重新对账排期，不提前发通知
                if (nowMs + EARLY_DRIFT_TOLERANCE_MS < record.triggerAtUtcMs) {
                    Log.i(TAG, "suppressed_early_clock id=$notificationId")
                    AlarmScheduler.reconcileFromProjection(context)
                    return
                }

                NotificationFactory.showReminderNotification(
                    context = context,
                    platformNotificationId = record.platformNotificationId,
                    taskId = record.taskId,
                    title = record.titleSnapshot,
                    body = record.bodySnapshot
                )
                AlarmScheduler.reconcileFromProjection(context)
            }

            is ProjectionReadResult.NotFound -> {
                Log.i(TAG, "suppressed_not_found id=$notificationId")
            }

            is ProjectionReadResult.DatabaseMissing -> {
                Log.w(TAG, "suppressed_db_missing id=$notificationId")
            }

            is ProjectionReadResult.Failed -> {
                // 数据库读取失败时不发未经验证的旧通知
                Log.w(TAG, "suppressed_db_read_failed id=$notificationId code=${readResult.errorCode}")
            }
        }
    }

    companion object {
        private const val TAG = "TaskLensReminderRx"
        private const val EARLY_DRIFT_TOLERANCE_MS = 5_000L
        private val executor = Executors.newSingleThreadExecutor()
    }
}
