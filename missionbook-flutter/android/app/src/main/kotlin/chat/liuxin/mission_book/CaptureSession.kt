package chat.liuxin.mission_book

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.DisplayMetrics
import android.util.Log
import android.view.WindowManager

/**
 * 一次明确授权的屏幕捕获会话：复用一个 MediaProjection 与 VirtualDisplay，
 * 按需取一帧，结束时彻底释放。只负责系统取图，不管理截图批次或悬浮界面。
 */
internal class CaptureSession(
    private val context: Context,
    resultCode: Int,
    resultData: Intent,
    private val onLost: () -> Unit,
    private val onError: (String) -> Unit = {},
) {
    private val handler = Handler(Looper.getMainLooper())
    private var projection: MediaProjection? = null
    private var display: VirtualDisplay? = null
    private var reader: ImageReader? = null
    private val pending = ArrayDeque<(Bitmap?) -> Unit>()
    private var width = 0
    private var height = 0
    private var densityDpi = 0
    private var serial = 0
    private var busy = false
    private var released = false
    private var sizeReady = Build.VERSION.SDK_INT < 34
    private var activeRequest: ((Bitmap?) -> Unit)? = null
    private var pollDeadline = 0L
    private val projectorCallback = object : MediaProjection.Callback() {
        override fun onCapturedContentResize(width: Int, height: Int) {
            if (released) return
            resize(width, height)
        }

        override fun onStop() {
            if (released) return
            released = true
            serial++
            failPending()
            releaseResources(stopProjection = false)
            onLost()
        }
    }

    init {
        try {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            val windowManager = context.getSystemService(WindowManager::class.java)
            if (Build.VERSION.SDK_INT >= 30) {
                val bounds = windowManager.currentWindowMetrics.bounds
                metrics.widthPixels = bounds.width()
                metrics.heightPixels = bounds.height()
                metrics.densityDpi = context.resources.configuration.densityDpi
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay.getRealMetrics(metrics)
            }
            width = metrics.widthPixels
            height = metrics.heightPixels
            densityDpi = metrics.densityDpi
            val manager = context.getSystemService(MediaProjectionManager::class.java)
            val created = manager.getMediaProjection(resultCode, resultData)
            checkNotNull(created) { "无法启动屏幕采集" }
            projection = created
            created.registerCallback(projectorCallback, handler)
            display = created.createVirtualDisplay(
                "MissionBookCaptureSession",
                width,
                height,
                densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                null,
                null,
                handler,
            )
            checkNotNull(display) { "无法建立虚拟屏幕" }
            if (!sizeReady) {
                handler.postDelayed({
                    if (!released && !sizeReady) {
                        sizeReady = true
                        flushPending()
                    }
                }, 500L)
            }
        } catch (error: Exception) {
            Log.e(TAG, "CaptureSession 初始化失败", error)
            released = true
            releaseResources(stopProjection = true)
            onError(error.message ?: "屏幕采集未能启动")
        }
    }

    val isReleased: Boolean get() = released

    fun capture(onResult: (Bitmap?) -> Unit) {
        if (released) {
            onResult(null)
            return
        }
        pending.addLast(onResult)
        if (sizeReady) flushPending()
    }

    private fun flushPending() {
        if (released || busy || !sizeReady) return
        val next = pending.removeFirstOrNull() ?: return
        activeRequest = next
        busy = true
        requestFrame()
    }

    private fun requestFrame() {
        if (released) return
        serial++
        val current = serial
        // 胶囊已隐藏。新 Surface 的首帧就是本次画面，静止页面可能没有第二帧。
        try {
            checkNotNull(display).surface = openReader(width, height).surface
        } catch (error: Exception) {
            Log.e(TAG, "连接截图画面失败", error)
            completeRequest(null)
            return
        }
        pollDeadline = SystemClock.uptimeMillis() + TIMEOUT_MS
        poll(current)
    }

    private fun poll(requestSerial: Int) {
        if (released || requestSerial != serial) return
        val now = SystemClock.uptimeMillis()
        val image = try {
            reader?.acquireLatestImage()
        } catch (error: Exception) {
            Log.e(TAG, "读取屏幕画面失败", error)
            null
        }
        if (image != null) {
            val bitmap = try {
                val plane = image.planes.single()
                val padded = Bitmap.createBitmap(
                    plane.rowStride / plane.pixelStride,
                    image.height,
                    Bitmap.Config.ARGB_8888,
                )
                padded.copyPixelsFromBuffer(plane.buffer)
                val cropped = Bitmap.createBitmap(padded, 0, 0, width, height)
                if (cropped !== padded) padded.recycle()
                cropped
            } catch (error: Exception) {
                Log.e(TAG, "复制屏幕画面失败", error)
                null
            } finally {
                image.close()
            }
            if (bitmap == null) {
                completeRequest(null)
            } else if (!visible(bitmap)) {
                bitmap.recycle()
                completeRequest(null)
            } else {
                completeRequest(bitmap)
            }
            return
        }
        if (now >= pollDeadline) {
            completeRequest(null)
            return
        }
        handler.postDelayed({ poll(requestSerial) }, 50L)
    }

    private fun completeRequest(bitmap: Bitmap?) {
        runCatching { display?.surface = null }
        reader?.close()
        reader = null
        val callback = activeRequest
        activeRequest = null
        busy = false
        callback?.invoke(bitmap)
        if (!released) flushPending()
    }

    private fun failPending() {
        activeRequest?.invoke(null)
        activeRequest = null
        while (pending.isNotEmpty()) pending.removeFirst().invoke(null)
        busy = false
    }

    private fun resize(newWidth: Int, newHeight: Int) {
        if (newWidth <= 0 || newHeight <= 0) return
        val first = !sizeReady
        sizeReady = true
        if (newWidth == width && newHeight == height) {
            if (first && !busy) flushPending()
            return
        }
        if (!first) {
            // 尺寸变化使进行中的帧失效：结束当前请求，保留会话供下一次取图重试。
            serial++
            failPending()
        }
        runCatching {
            display?.surface = null
            reader?.setOnImageAvailableListener(null, null)
            reader?.close()
            reader = null
            checkNotNull(display).resize(newWidth, newHeight, densityDpi)
            width = newWidth
            height = newHeight
        }.onFailure { error ->
            Log.e(TAG, "调整捕获尺寸失败", error)
            notifyError("屏幕尺寸变化后无法继续截图")
            release()
        }
        if (first && !busy) flushPending()
    }

    private fun openReader(width: Int, height: Int): ImageReader {
        val source = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 3)
        reader = source
        return source
    }

    private fun visible(bitmap: Bitmap): Boolean {
        var visible = 0
        for (row in 1..8) {
            for (column in 1..8) {
                val pixel = bitmap.getPixel(
                    column * bitmap.width / 9,
                    row * bitmap.height / 9,
                ) and 0x00FFFFFF
                // 纯黑通常是锁屏/受保护画面或隐藏控件后的空帧；深色主题页面仍有少量非黑像素。
                if (pixel > 0x080808) visible++
            }
        }
        return visible >= 2
    }

    private fun notifyError(message: String) {
        if (!released) onError(message)
    }

    fun release() {
        if (released) {
            releaseResources(stopProjection = true)
            return
        }
        released = true
        serial++
        handler.removeCallbacksAndMessages(null)
        failPending()
        releaseResources(stopProjection = true)
    }

    private fun releaseResources(stopProjection: Boolean) {
        runCatching { display?.release() }
        display = null
        runCatching { reader?.setOnImageAvailableListener(null, null) }
        runCatching { reader?.close() }
        reader = null
        val active = projection
        projection = null
        if (active != null) {
            runCatching { active.unregisterCallback(projectorCallback) }
            if (stopProjection) runCatching { active.stop() }
        }
    }

    companion object {
        private const val TAG = "AssistantCapture"
        private const val TIMEOUT_MS = 1200L
    }
}
