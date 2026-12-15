package com.tasklens.app.reminder

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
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
        val pendingResult = pendingNotificationPermissionResult ?: return
        pendingNotificationPermissionResult = null

        val context = activity.applicationContext
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        val notificationsEnabled = NotificationManagerCompat.from(context).areNotificationsEnabled()

        if (granted) {
            if (notificationsEnabled) {
                pendingResult.success(
                    mapOf(
                        "outcome" to "granted",
                        "granted" to true,
                        "notificationsEnabled" to true,
                        "openedSettings" to false
                    )
                )
            } else {
                val opened = openAppNotificationSettings()
                pendingResult.success(
                    mapOf(
                        "outcome" to "openedSettings",
                        "granted" to true,
                        "notificationsEnabled" to false,
                        "openedSettings" to opened
                    )
                )
            }
            return
        }

        val shouldShowAfter = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ActivityCompat.shouldShowRequestPermissionRationale(
                activity,
                Manifest.permission.POST_NOTIFICATIONS
            )
        } else {
            false
        }

        if (!shouldShowAfter) {
            // 权限被永久拒绝或系统拦截弹窗时，直接降级跳转系统应用通知设置页
            val opened = openAppNotificationSettings()
            pendingResult.success(
                mapOf(
                    "outcome" to "openedSettings",
                    "granted" to false,
                    "notificationsEnabled" to notificationsEnabled,
                    "openedSettings" to opened
                )
            )
        } else {
            pendingResult.success(
                mapOf(
                    "outcome" to "denied",
                    "granted" to false,
                    "notificationsEnabled" to notificationsEnabled,
                    "openedSettings" to false
                )
            )
        }
    }

    private fun openAppNotificationSettings(): Boolean {
        val context = activity.applicationContext
        val primary = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            }
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:${context.packageName}")
            }
        }
        return try {
            activity.startActivity(primary)
            true
        } catch (_: ActivityNotFoundException) {
            val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:${context.packageName}")
            }
            try {
                activity.startActivity(fallback)
                true
            } catch (_: Exception) {
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context = activity.applicationContext
        when (call.method) {
            "hasAutoStartShortcut" -> result.success(
                Build.MANUFACTURER.lowercase() in setOf("xiaomi", "redmi", "poco")
            )
            "taskVibration" -> {
                val task = call.argument<String>("task") ?: return result.error("invalid", "缺少任务", null)
                call.argument<Boolean>("muted")?.let {
                    NotificationFactory.setVibrationMuted(context, task, it)
                }
                result.success(NotificationFactory.vibrationMuted(context, task))
            }
            "getMutedTaskIds" -> result.success(NotificationFactory.mutedTaskIds(context))
            "replaceMutedTaskIds" -> {
                val ids = (call.argument<List<*>>("taskIds") ?: emptyList<Any>())
                    .filterIsInstance<String>()
                    .toSet()
                NotificationFactory.replaceMutedTaskIds(context, ids)
                result.success(null)
            }
            "clearPendingReminderMutes" -> {
                NotificationFactory.clearPendingMutes(context)
                result.success(null)
            }
            "testPulse" -> result.success(NotificationFactory.pulse(context))
            "configureDelivery" -> {
                NotificationFactory.preferences(context).edit()
                    .putBoolean("urgent", call.argument<Boolean>("urgent") == true)
                    .putBoolean("vibrate", call.argument<Boolean>("vibrate") != false)
                    .apply()
                if (call.argument<Boolean>("vibrate") == false) NotificationFactory.stop(context)
                NotificationFactory.ensureChannel(context)
                result.success(null)
            }
            "openBackgroundSettings" -> {
                val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    android.net.Uri.parse("package:" + context.packageName))
                val target = if (call.argument<Boolean>("auto") == true)
                    Intent().setClassName("com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartManagementActivity")
                else details
                result.success(runCatching { activity.startActivity(target) }.isSuccess ||
                    runCatching { activity.startActivity(details) }.isSuccess)
            }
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
                val shouldShowRationale = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    ActivityCompat.shouldShowRequestPermissionRationale(
                        activity,
                        Manifest.permission.POST_NOTIFICATIONS
                    )
                } else {
                    false
                }
                result.success(
                    mapOf(
                        "notificationsEnabled" to channelState.notificationsEnabled,
                        "postNotificationsGranted" to postNotificationsGranted,
                        "shouldShowNotificationRationale" to shouldShowRationale,
                        "exactAlarmAllowed" to exactAllowed,
                        "channelId" to NotificationFactory.channelId(context),
                        "channelExists" to channelState.channelExists,
                        "channelImportance" to channelState.importance,
                        "channelHasSound" to channelState.hasSound,
                        "channelVibrationEnabled" to channelState.vibrationEnabled,
                        "sdkInt" to Build.VERSION.SDK_INT
                    )
                )
            }

            "requestNotificationPermission" -> {
                val notificationsEnabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                    if (notificationsEnabled) {
                        result.success(
                            mapOf(
                                "outcome" to "alreadyGranted",
                                "granted" to true,
                                "notificationsEnabled" to true,
                                "openedSettings" to false
                            )
                        )
                    } else {
                        val opened = openAppNotificationSettings()
                        result.success(
                            mapOf(
                                "outcome" to "openedSettings",
                                "granted" to false,
                                "notificationsEnabled" to false,
                                "openedSettings" to opened
                            )
                        )
                    }
                    return
                }

                val granted = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS
                ) == PackageManager.PERMISSION_GRANTED

                if (granted) {
                    if (notificationsEnabled) {
                        result.success(
                            mapOf(
                                "outcome" to "alreadyGranted",
                                "granted" to true,
                                "notificationsEnabled" to true,
                                "openedSettings" to false
                            )
                        )
                    } else {
                        val opened = openAppNotificationSettings()
                        result.success(
                            mapOf(
                                "outcome" to "openedSettings",
                                "granted" to true,
                                "notificationsEnabled" to false,
                                "openedSettings" to opened
                            )
                        )
                    }
                    return
                }

                if (pendingNotificationPermissionResult != null) {
                    result.success(
                        mapOf(
                            "outcome" to "inProgress",
                            "granted" to false,
                            "notificationsEnabled" to notificationsEnabled,
                            "openedSettings" to false
                        )
                    )
                    return
                }
                pendingNotificationPermissionResult = result
                ActivityCompat.requestPermissions(
                    activity,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQUEST_CODE_POST_NOTIFICATIONS
                )
            }

            "openAppNotificationSettings" -> {
                val opened = openAppNotificationSettings()
                result.success(opened)
            }

            "requestExactAlarmAccess" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                        data = Uri.parse("package:${context.packageName}")
                    }
                    try {
                        activity.startActivity(intent)
                    } catch (_: ActivityNotFoundException) {
                        val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = Uri.parse("package:${context.packageName}")
                        }
                        activity.startActivity(fallback)
                    }
                }
                result.success(null)
            }

            "openNotificationChannelSettings" -> {
                NotificationFactory.ensureChannel(context)
                val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                        putExtra(Settings.EXTRA_CHANNEL_ID, NotificationFactory.channelId(context))
                    }
                } else {
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.parse("package:${context.packageName}")
                    }
                }
                try {
                    activity.startActivity(intent)
                } catch (_: ActivityNotFoundException) {
                    openAppNotificationSettings()
                }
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
