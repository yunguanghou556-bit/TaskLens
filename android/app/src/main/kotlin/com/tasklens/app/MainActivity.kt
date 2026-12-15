package com.tasklens.app

import com.tasklens.app.reminder.HabitReceiver
import android.content.Intent
import android.os.Bundle
import androidx.core.view.WindowCompat
import com.tasklens.app.reminder.NotificationFactory
import com.tasklens.app.reminder.ReminderReceiver
import com.tasklens.app.reminder.ReminderMethodChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

private object NativeImage {
    init { System.loadLibrary("tasklens_image") }
    external fun prepare(bitmap: android.graphics.Bitmap): Int
}

class MainActivity : FlutterActivity() {
    private var shareChannel: io.flutter.plugin.common.MethodChannel? = null
    private var sharedText: String? = null
    private var stopDialog: android.app.AlertDialog? = null
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    private val refresh = Runnable { showStopButton() }
    private val habitListener: () -> Unit = { shareChannel?.invokeMethod("habitChanged", null) }
    private var exportResult: io.flutter.plugin.common.MethodChannel.Result? = null
    private var csv: String? = null

    @Deprecated("FlutterActivity activity result bridge")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 7302) {
            super.onActivityResult(requestCode,resultCode,data)
            return
        }
        val result = exportResult ?: return
        val content = csv.orEmpty()
        exportResult = null
        csv = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        kotlin.concurrent.thread {
            val written = runCatching {
                checkNotNull(contentResolver.openOutputStream(uri,"wt")).use { it.write(content.toByteArray()) }
            }
            handler.post {
                if (written.isSuccess) result.success(true) else result.error("write","导出失败",null)
            }
        }
    }
    private val muteListener: () -> Unit = { shareChannel?.invokeMethod("muted", null) }
    private val listener: () -> Unit = { handler.post(refresh) }

    override fun onResume() {
        super.onResume()
        HabitReceiver.changed = habitListener
        ReminderReceiver.onMute = muteListener
        muteListener()
        NotificationFactory.onPulse = listener
        showStopButton()
    }

    override fun onPause() {
        if (HabitReceiver.changed === habitListener) HabitReceiver.changed = null
        if (ReminderReceiver.onMute === muteListener) ReminderReceiver.onMute = null
        if (NotificationFactory.onPulse === listener) NotificationFactory.onPulse = null
        handler.removeCallbacks(refresh)
        stopDialog?.dismiss()
        stopDialog = null
        super.onPause()
    }

    private fun showStopButton() {
        if (isFinishing || isDestroyed || NotificationFactory.onPulse !== listener) return
        val pulse = NotificationFactory.active
        val remaining = (pulse?.until ?: 0L) - android.os.SystemClock.elapsedRealtime()
        handler.removeCallbacks(refresh)
        stopDialog?.dismiss()
        stopDialog = null
        if (pulse == null || remaining <= 0) return
        stopDialog = android.app.AlertDialog.Builder(this, android.R.style.Theme_Material_Light_Dialog_Alert)
            .setTitle(pulse.title.ifBlank { "任务提醒" })
            .setMessage("振动最多 5 秒。关闭后续振动仍会保留通知和声音。")
            .setCancelable(false)
            .setPositiveButton("停止本次振动") { _, _ ->
                NotificationFactory.stopFromDialog(this, pulse, false)
            }
            .setNegativeButton("此任务以后不振动") { _, _ ->
                NotificationFactory.stopFromDialog(this, pulse, true)
                shareChannel?.invokeMethod("quietTask", pulse.task)
            }
            .show()
        handler.postDelayed(refresh, remaining)
    }

    private fun receiveText(source: Intent?) {
        if (source?.action != Intent.ACTION_SEND || source.type != "text/plain") return
        sharedText = source.getCharSequenceExtra(Intent.EXTRA_TEXT)?.take(30000)?.toString()
        source.removeExtra(Intent.EXTRA_TEXT)
        shareChannel?.invokeMethod("incoming", null)
    }

    private var reminderChannel: ReminderMethodChannel? = null
    private var pendingDeepLinkTaskId: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        super.onCreate(savedInstanceState)
        receiveText(intent)
        extractDeepLink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receiveText(intent)
        extractDeepLink(intent)
        pendingDeepLinkTaskId?.let { taskId ->
            reminderChannel?.notifyDeepLinkTaskId(taskId)
        }
    }

    // 仅压缩上传副本。超长图和旋转照片保留原样。
    private fun compactImage(path: String): ByteArray? {
        val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(path, bounds)
        val w = bounds.outWidth
        val h = bounds.outHeight
        if (w <= 0 || h <= 0 || maxOf(w, h) > 4L * minOf(w, h)) return null
        if (bounds.outMimeType == "image/jpeg" &&
            android.media.ExifInterface(path).getAttributeInt("Orientation", 1) > 1) return null
        val options = android.graphics.BitmapFactory.Options().apply { inSampleSize = 1; inMutable = true }
        while (maxOf(w,h) / options.inSampleSize >= 4096) options.inSampleSize *= 2
        val bitmap = android.graphics.BitmapFactory.decodeFile(path, options) ?: return null
        try {
            val scale = maxOf(2048.0 / maxOf(w,h), 900.0 / minOf(w,h)).coerceAtMost(1.0)
            val scaled = android.graphics.Bitmap.createScaledBitmap(bitmap,
                minOf(bitmap.width, (w * scale).toInt()), minOf(bitmap.height, (h * scale).toInt()), true)
            try {
                // Work only on a decoded upload copy. Keep the original if it has transparency.
                val quality = if (scaled.isMutable) {
                    runCatching { NativeImage.prepare(scaled) }.getOrDefault(86)
                } else 86
                if (quality == 0) return null
                val out = java.io.ByteArrayOutputStream()
                return if (scaled.compress(android.graphics.Bitmap.CompressFormat.JPEG, quality, out))
                    out.toByteArray() else null
            } finally {
                if (scaled !== bitmap) scaled.recycle()
            }
        } finally {
            bitmap.recycle()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = io.flutter.plugin.common.MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "tasklens/share"
        ).also { bridge ->
            bridge.setMethodCallHandler { call, result ->
                when (call.method) {
                    "habitTest" -> runCatching {
                        result.success(HabitReceiver.test(this,call.arguments == true))
                    }.onFailure { result.error("test","无法发送测试通知",null) }
                    "habitSettings" -> runCatching {
                        HabitReceiver.settings(this,call.arguments == true)
                        result.success(null)
                    }.onFailure { result.error("settings","无法打开通知通道",null) }
                    "habitSync" -> {
                        HabitReceiver.refresh(this,call.arguments as String)
                        result.success(null)
                    }
                    "habitPending" -> result.success(HabitReceiver.pending(this).toList())
                    "habitAck" -> {
                        HabitReceiver.ack(this,(call.arguments as List<*>).filterIsInstance<String>())
                        result.success(null)
                    }
                    "habitClearPending" -> {
                        HabitReceiver.clearPending(this)
                        result.success(null)
                    }
                    "habitCsv" -> {
                        if (exportResult != null) {
                            result.error("busy","正在导出",null)
                        } else {
                            exportResult = result
                            csv = call.arguments as String
                            runCatching {
                                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "text/csv"
                                    putExtra(Intent.EXTRA_TITLE,"TaskLens-打卡.csv")
                                },7302)
                            }.onFailure {
                                csv = null
                                exportResult = null
                                result.error("intent","无法打开文件管理器",null)
                            }
                        }
                    }
                    "compactImage" -> {
                        val path = call.arguments as String
                        kotlin.concurrent.thread {
                            val bytes = runCatching { compactImage(path) }.getOrNull()
                            handler.post { result.success(bytes) }
                        }
                    }
                    "openUpdates" -> runCatching {
                        val defaultUrl = "https://thoughtless-mole-d8e6mfu94e17736-1560728185.tcloudbaseapp.com/#download"
                        val rawUrl = (call.arguments as? String)?.trim().orEmpty()
                        val parsed = android.net.Uri.parse(rawUrl)
                        val safeUrl = if (parsed.scheme.equals("https", ignoreCase = true) && !parsed.host.isNullOrBlank()) {
                            parsed
                        } else {
                            android.net.Uri.parse(defaultUrl)
                        }
                        startActivity(Intent(Intent.ACTION_VIEW, safeUrl))
                        result.success(null)
                    }.onFailure { result.error("browser", "无法打开浏览器", null) }
                    "versionName" -> result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    "pendingMutes" -> result.success(NotificationFactory.pending(this).all.keys.toList())
                    "ackMute" -> {
                        NotificationFactory.pending(this).edit()
                            .remove(call.argument<String>("key")).apply()
                        result.success(null)
                    }
                    "receive" -> {
                        result.success(sharedText)
                        sharedText = null
                    }
                    "send" -> runCatching {
                        val file = java.io.File(requireNotNull(call.argument<String>("path")))
                        val uri = androidx.core.content.FileProvider.getUriForFile(
                            this, "$packageName.aiImages", file
                        )
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = contentResolver.getType(uri) ?: "image/*"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_TEXT, call.argument<String>("prompt"))
                            clipData = android.content.ClipData.newUri(contentResolver, "截图", uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(send, "选择豆包或 DeepSeek"))
                        result.success(null)
                    }.onFailure { result.error("share", "无法分享图片", null) }
                    else -> result.notImplemented()
                }
            }
        }
        val channel = ReminderMethodChannel(
            activity = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger,
            consumePendingTaskId = {
                val id = pendingDeepLinkTaskId
                pendingDeepLinkTaskId = null
                id
            }
        )
        reminderChannel = channel
        channel.register()

    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        reminderChannel?.handlePermissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        shareChannel?.setMethodCallHandler(null)
        reminderChannel?.dispose()
        reminderChannel = null
        super.onDestroy()
    }

    private fun extractDeepLink(intent: Intent?) {
        val taskId = intent?.getStringExtra(NotificationFactory.EXTRA_TASK_ID)
        if (!taskId.isNullOrBlank()) {
            pendingDeepLinkTaskId = taskId
        }
    }
}
