package chat.liuxin.mission_book

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** 手动长截图的原始分辨率复核与最终合成；调用方负责在后台线程执行。 */
internal object LongCaptureVerifier {
    private const val THUMB_WIDTH = 64
    private const val MAX_HEIGHT = 20000

    data class Thumb(val pixels: IntArray, val width: Int, val height: Int)

    fun thumb(bitmap: Bitmap): Thumb {
        val width = min(THUMB_WIDTH, bitmap.width).coerceAtLeast(1)
        val height = max(1, (bitmap.height.toLong() * width / bitmap.width).toInt())
        val scaled = Bitmap.createScaledBitmap(bitmap, width, height, true)
        val pixels = IntArray(width * height)
        scaled.getPixels(pixels, 0, width, 0, 0, width, height)
        if (scaled !== bitmap) scaled.recycle()
        return Thumb(pixels, width, height)
    }

    fun scaleToWidth(bitmap: Bitmap, targetWidth: Int): Bitmap {
        if (bitmap.width <= targetWidth) return bitmap
        val height = max(1, (bitmap.height.toLong() * targetWidth / bitmap.width).toInt())
        return Bitmap.createScaledBitmap(bitmap, targetWidth, height, true)
    }

    fun outputHeight(frames: List<Bitmap>, joins: List<LongCaptureMatcher.Join>): Int {
        if (frames.isEmpty()) return 0
        var total = frames.first().height
        for (join in joins) total += join.shift
        return total
    }

    /** 先在缩略图粗定位，再在原始分辨率逐行校验并细化偏移；不可靠时抛出原因。 */
    fun match(previous: Bitmap, next: Bitmap): LongCaptureMatcher.Join {
        require(previous.width == next.width && previous.height == next.height) {
            "屏幕方向或尺寸已改变，请结束本段后重新截图"
        }
        val a = thumb(previous)
        val b = thumb(next)
        val coarse = LongCaptureMatcher.match(a.pixels, b.pixels, a.width, a.height)
        val width = previous.width
        val height = previous.height
        val (top, bottom) = detectBars(previous, next)
        val contentHeight = height - top - bottom
        require(contentHeight > 16) { "有效滚动区域过小，无法拼接" }
        val minOverlap = max(8, contentHeight / 10)
        val scaledShift = LongCaptureMatcher.scaleJoin(coarse, a.height, height).shift
        val search = max(6, height / a.height * 2)
        var bestShift = -1
        var bestScore = Double.POSITIVE_INFINITY
        var bestAlternative = Double.POSITIVE_INFINITY
        val previousRow = IntArray(width)
        val nextRow = IntArray(width)
        val scores = mutableListOf<Pair<Int, Double>>()
        for (delta in -search..search) {
            val shift = scaledShift + delta
            if (shift <= 0 || shift > contentHeight - minOverlap) continue
            val overlap = contentHeight - shift
            val rows = min(20, overlap)
            var total = 0L
            var samples = 0
            for (row in 0 until rows) {
                val nextY = top + if (rows <= 1) 0 else row * (overlap - 1) / (rows - 1)
                val prevY = nextY + shift
                previous.getPixels(previousRow, 0, width, 0, prevY, width, 1)
                next.getPixels(nextRow, 0, width, 0, nextY, width, 1)
                for (x in 0 until width) {
                    val p = previousRow[x]
                    val q = nextRow[x]
                    total += abs((p shr 16 and 255) - (q shr 16 and 255)) +
                        abs((p shr 8 and 255) - (q shr 8 and 255)) +
                        abs((p and 255) - (q and 255))
                    samples++
                }
            }
            val score = if (samples == 0) Double.POSITIVE_INFINITY else total.toDouble() / samples
            scores.add(shift to score)
            if (score < bestScore) {
                bestShift = shift
                bestScore = score
            }
        }
        for ((shift, score) in scores) {
            if (abs(shift - bestShift) > max(8, height / 100)) {
                bestAlternative = min(bestAlternative, score)
            }
        }
        require(bestShift > 0 && bestScore < 12.0 && bestAlternative > bestScore + 0.4) {
            "无法可靠拼接，请少滚动一些并保留上一屏的部分内容"
        }
        // 固定底部区域使用原始分辨率结果，避免缩略图取整造成残边。
        val verifiedBottom = if (coarse.bottom == 0) 0 else bottom
        return LongCaptureMatcher.Join(bestShift, verifiedBottom)
    }

    private fun detectBars(previous: Bitmap, next: Bitmap): Pair<Int, Int> {
        val width = previous.width
        val height = previous.height
        val rowA = IntArray(width)
        val rowB = IntArray(width)
        val required = LongCaptureMatcher.requiredMatches(width)
        fun sameRow(y: Int): Boolean {
            previous.getPixels(rowA, 0, width, 0, y, width, 1)
            next.getPixels(rowB, 0, width, 0, y, width, 1)
            var matched = 0
            for (x in 0 until width) {
                val p = rowA[x]
                val q = rowB[x]
                val distance = abs((p shr 16 and 255) - (q shr 16 and 255)) +
                    abs((p shr 8 and 255) - (q shr 8 and 255)) +
                    abs((p and 255) - (q and 255))
                if (distance < 18) matched++
            }
            return matched >= required
        }
        val maxBar = height / 3
        var top = 0
        while (top < maxBar && sameRow(top)) top++
        var bottom = 0
        while (bottom < maxBar && sameRow(height - bottom - 1)) bottom++
        if (top + bottom >= height * 2 / 3) return 0 to 0
        return top to bottom
    }

    /**
     * 按已确认的帧与每步偏移合成最终长图。分段绘制，只分配一次完整输出；
     * 高度或内存超出限制时抛出中文原因，由调用方保留原截图。
     */
    fun compose(frames: List<Bitmap>, joins: List<LongCaptureMatcher.Join>, maxBytes: Long): Bitmap {
        require(frames.isNotEmpty()) { "没有可合成的画面" }
        require(joins.size == frames.size - 1) { "长截图分段信息不完整" }
        val width = frames.first().width
        val height = outputHeight(frames, joins)
        require(height <= MAX_HEIGHT) { "长截图已达高度上限，请完成后分段提问" }
        require(width.toLong() * height * 4 <= maxBytes) { "长截图占用内存较多，请先完成" }
        val output = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        canvas.drawBitmap(frames.first(), 0f, 0f, paint)
        var kept = frames.first().height
        for (index in 1 until frames.size) {
            val frame = frames[index]
            require(frame.width == width && frame.height == frames.first().height) {
                "截图尺寸不一致，无法拼接"
            }
            val join = joins[index - 1]
            val start = frame.height - join.bottom - join.shift
            val y = kept - join.bottom
            canvas.drawBitmap(
                frame,
                Rect(0, start, width, frame.height),
                Rect(0, y, width, y + frame.height - start),
                paint,
            )
            kept += join.shift
        }
        return output
    }
}
