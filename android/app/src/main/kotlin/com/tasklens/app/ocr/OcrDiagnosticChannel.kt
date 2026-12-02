package com.tasklens.app.ocr

import android.app.Activity
import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.SystemClock
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * OCR 分阶段诊断通道：
 * 独立验证图片加载、识别器初始化、processImage 三个阶段，
 * 并返回脱敏后的异常类型、消息与堆栈摘要（严禁返回识别文本正文）。
 */
class OcrDiagnosticChannel(
    private val activity: Activity,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val ioExecutor = Executors.newSingleThreadExecutor()

    fun register() {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "diagnoseStages" -> {
                val imagePath = call.argument<String>("imagePath")
                ioExecutor.execute {
                    val stages = runThreeStageDiagnostics(activity.applicationContext, imagePath)
                    activity.runOnUiThread {
                        result.success(stages)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun runThreeStageDiagnostics(
        context: Context,
        imagePath: String?
    ): List<Map<String, Any?>> {
        val reports = mutableListOf<Map<String, Any?>>()
        var loadedImage: InputImage? = null
        var client: TextRecognizer? = null

        // Stage 1: 图片加载
        val s1Start = SystemClock.elapsedRealtime()
        try {
            if (imagePath.isNullOrBlank()) {
                throw IllegalArgumentException("imagePath is null or blank")
            }
            val file = File(imagePath)
            if (!file.exists()) {
                throw IllegalStateException("image file does not exist")
            }
            val fileBytes = file.length()
            if (fileBytes <= 0L) {
                throw IllegalStateException("image file is empty")
            }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            loadedImage = InputImage.fromFilePath(context, Uri.fromFile(file))
            reports.add(
                mapOf(
                    "stage" to "image_load",
                    "passed" to true,
                    "durationMs" to (SystemClock.elapsedRealtime() - s1Start).toInt(),
                    "summary" to "bytes=$fileBytes, size=${bounds.outWidth}x${bounds.outHeight}, mime=${bounds.outMimeType ?: "unknown"}"
                )
            )
        } catch (t: Throwable) {
            reports.add(
                failureMap(
                    stage = "image_load",
                    durationMs = (SystemClock.elapsedRealtime() - s1Start).toInt(),
                    throwable = t
                )
            )
        }

        // Stage 2: 识别器初始化
        val s2Start = SystemClock.elapsedRealtime()
        try {
            Class.forName("com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions")
            Class.forName("com.google.mlkit.vision.text.internal.TextRegistrar")
            val options = ChineseTextRecognizerOptions.Builder().build()
            client = TextRecognition.getClient(options)
            reports.add(
                mapOf(
                    "stage" to "recognizer_init",
                    "passed" to true,
                    "durationMs" to (SystemClock.elapsedRealtime() - s2Start).toInt(),
                    "summary" to "ChineseTextRecognizerOptions + TextRecognition.getClient OK"
                )
            )
        } catch (t: Throwable) {
            reports.add(
                failureMap(
                    stage = "recognizer_init",
                    durationMs = (SystemClock.elapsedRealtime() - s2Start).toInt(),
                    throwable = t
                )
            )
        }

        // Stage 3: processImage
        val s3Start = SystemClock.elapsedRealtime()
        val image = loadedImage
        val recognizer = client
        if (image == null || recognizer == null) {
            reports.add(
                mapOf(
                    "stage" to "process_image",
                    "passed" to false,
                    "durationMs" to 0,
                    "summary" to "skipped_due_to_previous_stage_failure",
                    "exceptionType" to "Skipped",
                    "message" to "前置阶段失败，未执行 process"
                )
            )
        } else {
            try {
                val textResult = Tasks.await(recognizer.process(image), 15, TimeUnit.SECONDS)
                reports.add(
                    mapOf(
                        "stage" to "process_image",
                        "passed" to true,
                        "durationMs" to (SystemClock.elapsedRealtime() - s3Start).toInt(),
                        "summary" to "blocks=${textResult.textBlocks.size}"
                    )
                )
            } catch (e: ExecutionException) {
                reports.add(
                    failureMap(
                        stage = "process_image",
                        durationMs = (SystemClock.elapsedRealtime() - s3Start).toInt(),
                        throwable = e.cause ?: e
                    )
                )
            } catch (t: Throwable) {
                reports.add(
                    failureMap(
                        stage = "process_image",
                        durationMs = (SystemClock.elapsedRealtime() - s3Start).toInt(),
                        throwable = t
                    )
                )
            } finally {
                try {
                    recognizer.close()
                } catch (_: Throwable) {
                }
            }
        }

        return reports
    }

    private fun failureMap(
        stage: String,
        durationMs: Int,
        throwable: Throwable
    ): Map<String, Any?> {
        val root = generateSequence(throwable) { it.cause }.last()
        val stackLines = root.stackTrace
            .take(10)
            .joinToString("\n") { frame ->
                "at ${frame.className}.${frame.methodName}(${frame.fileName ?: "?"}:${frame.lineNumber})"
            }
        val rawMsg = root.message ?: throwable.message ?: ""
        val sanitizedMsg = rawMsg
            .replace(Regex("/data/[^\\s]+"), "<app_private_path>")
            .replace(Regex("/storage/[^\\s]+"), "<external_path>")
            .take(300)

        return mapOf(
            "stage" to stage,
            "passed" to false,
            "durationMs" to durationMs,
            "exceptionType" to root.javaClass.name,
            "message" to sanitizedMsg,
            "stackPreview" to stackLines
        )
    }

    companion object {
        private const val CHANNEL_NAME = "com.tasklens.app/ocr_diagnostics"
    }
}
