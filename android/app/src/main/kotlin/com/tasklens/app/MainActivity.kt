package com.tasklens.app

import android.content.Intent
import android.os.Bundle
import androidx.core.view.WindowCompat
import com.tasklens.app.ocr.OcrDiagnosticChannel
import com.tasklens.app.reminder.NotificationFactory
import com.tasklens.app.reminder.ReminderMethodChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var reminderChannel: ReminderMethodChannel? = null
    private var ocrDiagnosticChannel: OcrDiagnosticChannel? = null
    private var pendingDeepLinkTaskId: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        super.onCreate(savedInstanceState)
        extractDeepLink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractDeepLink(intent)
        pendingDeepLinkTaskId?.let { taskId ->
            reminderChannel?.notifyDeepLinkTaskId(taskId)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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

        val ocrDiag = OcrDiagnosticChannel(
            activity = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger
        )
        ocrDiagnosticChannel = ocrDiag
        ocrDiag.register()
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
        reminderChannel?.dispose()
        reminderChannel = null
        ocrDiagnosticChannel?.dispose()
        ocrDiagnosticChannel = null
        super.onDestroy()
    }

    private fun extractDeepLink(intent: Intent?) {
        val taskId = intent?.getStringExtra(NotificationFactory.EXTRA_TASK_ID)
        if (!taskId.isNullOrBlank()) {
            pendingDeepLinkTaskId = taskId
        }
    }
}
