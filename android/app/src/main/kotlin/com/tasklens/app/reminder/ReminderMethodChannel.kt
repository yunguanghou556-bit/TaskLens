package com.tasklens.app.reminder

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class ReminderMethodChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val consumePendingTaskId: () -> String?
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null

    fun register() {
        channel.setMethodCallHandler(this)
        NotificationFactory.ensureChannel(activity.applicationContext)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pendingNotificationPermissionResult = null
    }

    fun notifyDeepLinkTaskId(taskId: String) {
        channel.invokeMethod("onDeepLinkTaskId", taskId)
    }

    fun handlePermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST_CODE_POST_NOTIFICATIONS) return
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingNotificationPermissionResult?.success(granted)
        pendingNotificationPermissionResult = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context = activity.applicationContext
        when (call.method) {
            "getDatabaseCanonicalPath" -> {
                result.success(ProjectionReader.getCanonicalPath(context))
            }

            "getPermissionState" -> {
                val channelState = NotificationFactory.readChannelState(context)
                val exactAllowed = AlarmScheduler.canScheduleExactAlarms(context)
                val postNotificationsGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.POST_NOTIFICATIONS
                    ) == PackageManager.PERMISSION_GRANTED
                } else {
                    true
                }
                result.success(
                    mapOf(
                        "notificationsEnabled" to channelState.notificationsEnabled,
                        "postNotificationsGranted" to postNotificationsGranted,
                        "exactAlarmAllowed" to exactAllowed,
                        "channelId" to NotificationFactory.CHANNEL_ID,
                        "channelExists" to channelState.channelExists,
                        "channelImportance" to channelState.importance,
                        "channelHasSound" to channelState.hasSound,
                        "channelVibrationEnabled" to channelState.vibrationEnabled,
                        "sdkInt" to Build.VERSION.SDK_INT
                    )
                )
            }

            "requestNotificationPermission" -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                    result.success(true)
                    return
                }
                val granted = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS
                ) == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    result.success(true)
                    return
                }
                if (pendingNotificationPermissionResult != null) {
                    result.error("permission_request_in_progress", "已有权限请求正在进行", null)
                    return
                }
                pendingNotificationPermissionResult = result
                ActivityCompat.requestPermissions(
                    activity,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQUEST_CODE_POST_NOTIFICATIONS
                )
            }

            "requestExactAlarmAccess" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                        data = Uri.parse("package:${context.packageName}")
                    }
                    activity.startActivity(intent)
                }
                result.success(null)
            }

            "openNotificationChannelSettings" -> {
                NotificationFactory.ensureChannel(context)
                val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                        putExtra(Settings.EXTRA_CHANNEL_ID, NotificationFactory.CHANNEL_ID)
                    }
                } else {
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.parse("package:${context.packageName}")
                    }
                }
                activity.startActivity(intent)
                result.success(null)
            }

            "upsert" -> {
                val notificationId = call.argument<Int>("platformNotificationId") ?: -1
                val revision = call.argument<Int>("scheduleRevision") ?: 1
                val triggerAtUtcMs = call.argument<Number>("triggerAtUtcMs")?.toLong() ?: 0L
                val outcome = AlarmScheduler.upsert(
                    context = context,
                    platformNotificationId = notificationId,
                    scheduleRevision = revision,
                    triggerAtUtcMs = triggerAtUtcMs
                )
                result.success(
                    mapOf(
                        "status" to outcome.status.wireValue,
                        "reason" to outcome.reason
                    )
                )
            }

            "cancel" -> {
                val notificationId = call.argument<Int>("platformNotificationId") ?: -1
                AlarmScheduler.cancel(context, notificationId)
                result.success(null)
            }

            "reconcile" -> {
                ioExecutor.execute {
                    val outcome = AlarmScheduler.reconcileFromProjection(context)
                    activity.runOnUiThread {
                        result.success(
                            mapOf(
                                "totalActiveFuture" to outcome.totalActiveFuture,
                                "scheduledCount" to outcome.scheduledCount,
                                "exactCount" to outcome.exactCount,
                                "inexactCount" to outcome.inexactCount,
                                "failedCount" to outcome.failedCount,
                                "status" to outcome.status
                            )
                        )
                    }
                }
            }

            "readProjectionForSpike" -> {
                val notificationId = call.argument<Int>("platformNotificationId") ?: -1
                ioExecutor.execute {
                    val readResult = ProjectionReader.readByNotificationId(context, notificationId)
                    val payload: Map<String, Any?> = when (readResult) {
                        is ProjectionReadResult.Found -> mapOf(
                            "status" to "found",
                            "platformNotificationId" to readResult.record.platformNotificationId,
                            "taskId" to readResult.record.taskId,
                            "scheduleRevision" to readResult.record.scheduleRevision,
                            "triggerAtUtcMs" to readResult.record.triggerAtUtcMs,
                            "active" to readResult.record.active,
                            "isCompleted" to readResult.record.isCompleted,
                            "projectionVersion" to readResult.record.projectionVersion
                        )
                        is ProjectionReadResult.NotFound -> mapOf("status" to "not_found")
                        is ProjectionReadResult.DatabaseMissing -> mapOf("status" to "database_missing")
                        is ProjectionReadResult.Failed -> mapOf(
                            "status" to "failed",
                            "errorCode" to readResult.errorCode
                        )
                    }
                    activity.runOnUiThread {
                        result.success(payload)
                    }
                }
            }

            "consumeInitialDeepLinkTaskId" -> {
                result.success(consumePendingTaskId())
            }

            else -> result.notImplemented()
        }
    }

    companion object {
        private const val CHANNEL_NAME = "com.tasklens.app/reminder_gateway"
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 4101
    }
}
