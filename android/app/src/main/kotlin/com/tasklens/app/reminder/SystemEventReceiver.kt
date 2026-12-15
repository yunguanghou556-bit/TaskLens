package com.tasklens.app.reminder

import android.app.AlarmManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import java.util.concurrent.Executors

class SystemEventReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action !in SUPPORTED_ACTIONS) {
            return
        }

        val appContext = context.applicationContext
        val pendingResult = goAsync()
        executor.execute {
            try {
                NotificationFactory.ensureChannel(appContext)
                HabitReceiver.refresh(appContext)
                val outcome = AlarmScheduler.reconcileFromProjection(appContext)
                Log.i(
                    TAG,
                    "reconciled action=$action status=${outcome.status} scheduled=${outcome.scheduledCount}"
                )
            } catch (e: Exception) {
                Log.w(TAG, "reconcile_failed action=$action err=${e.javaClass.simpleName}")
            } finally {
                pendingResult.finish()
            }
        }
    }

    companion object {
        private const val TAG = "TaskLensSystemRx"
        private val SUPPORTED_ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED
        )
        private val executor = Executors.newSingleThreadExecutor()
    }
}
