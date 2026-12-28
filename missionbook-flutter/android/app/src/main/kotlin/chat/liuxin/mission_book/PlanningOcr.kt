package chat.liuxin.mission_book

import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

private val ocrExecutor = Executors.newSingleThreadExecutor()
private val mainHandler = Handler(Looper.getMainLooper())
private var sharedClient: com.google.mlkit.vision.text.TextRecognizer? = null

internal fun registerPlanningOcr(messenger: BinaryMessenger) {
    MethodChannel(messenger, "mission_book/planning_ocr").setMethodCallHandler { call, result ->
        if (call.method == "status") {
            result.success(
                mapOf(
                    "available" to true,
                    "offlineReady" to true,
                    "engine" to "ML Kit 中文文字识别",
                    "languages" to listOf("chi_sim", "eng"),
                    "sizeHint" to "已随应用内置（离线可用）",
                    "note" to "识别在本地完成，不上传原页图片",
                ),
            )
            return@setMethodCallHandler
        }
        if (call.method != "recognize") {
            result.notImplemented()
            return@setMethodCallHandler
        }
        val bytes = call.arguments as? ByteArray
        if (bytes == null || bytes.isEmpty()) {
            result.error("ocr_image", "无法解码这一页", null)
            return@setMethodCallHandler
        }
        ocrExecutor.execute {
            val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            if (bitmap == null) {
                mainHandler.post { result.error("ocr_image", "无法解码这一页", null) }
                return@execute
            }
            val client = sharedClient
                ?: TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                    .also { sharedClient = it }
            client.process(InputImage.fromBitmap(bitmap, 0))
                .addOnCompleteListener { task ->
                    try {
                        if (task.isSuccessful) {
                            mainHandler.post { result.success(task.result.text) }
                        } else {
                            mainHandler.post { result.error("ocr_failed", "本机 OCR 未能识别这一页，请重试", null) }
                        }
                    } finally {
                        bitmap.recycle()
                    }
                }
        }
    }
}
