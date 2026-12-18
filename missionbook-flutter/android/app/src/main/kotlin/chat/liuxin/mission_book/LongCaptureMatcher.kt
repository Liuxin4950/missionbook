package chat.liuxin.mission_book

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * 手动长截图匹配：先在缩略图上粗定位，再由调用方在原始分辨率复核。
 * 只处理像素数组，不依赖 Android；固定顶部/底部区域与重复画面分别给出明确失败原因。
 */
internal object LongCaptureMatcher {
    data class Join(val shift: Int, val bottom: Int)

    // 允许状态栏时钟和滚动条等少量像素变化。缩略图与原图使用同一比例。
    fun requiredMatches(width: Int) = width - width / 20

    private fun distance(a: Int, b: Int): Int =
        abs((a shr 16 and 255) - (b shr 16 and 255)) +
            abs((a shr 8 and 255) - (b shr 8 and 255)) +
            abs((a and 255) - (b and 255))

    fun match(previous: IntArray, next: IntArray, width: Int, height: Int): Join {
        require(width > 0 && height > 0) { "截图尺寸无效" }
        require(previous.size == width * height && next.size == previous.size) { "截图画幅不一致，请重新采集" }
        fun sameRow(y: Int): Boolean {
            var matched = 0
            val row = y * width
            for (x in 0 until width) {
                if (distance(previous[row + x], next[row + x]) < 18) matched++
            }
            return matched >= requiredMatches(width)
        }
        val maxBar = height / 3
        var top = 0
        while (top < maxBar && sameRow(top)) top++
        var bottom = 0
        while (bottom < maxBar && sameRow(height - bottom - 1)) bottom++
        // 顶部/底部固定区域之和过大时说明画面几乎静止或边界不可辨，避免吞掉全部有效内容。
        if (top + bottom >= height * 2 / 3) {
            top = 0
            bottom = 0
        }
        var changed = 0
        val changeThreshold = max(1, (width * height) / 100)
        for (index in previous.indices) {
            if (distance(previous[index], next[index]) > 18) {
                changed++
                if (changed >= changeThreshold) break
            }
        }
        require(changed >= changeThreshold) { "画面没有变化，请先向下滚动再采集" }
        val contentHeight = height - top - bottom
        require(contentHeight > 16) { "有效滚动区域过小，无法拼接" }

        val minOverlap = max(8, contentHeight / 10)
        val maxShift = contentHeight - minOverlap
        require(maxShift >= 1) { "请少滚动一些并保留上一屏的部分内容" }
        val sampleRows = min(64, contentHeight)
        val scores = DoubleArray(maxShift + 1) { Double.POSITIVE_INFINITY }
        for (shift in 1..maxShift) {
            val overlap = contentHeight - shift
            if (overlap < minOverlap) continue
            var total = 0L
            var samples = 0
            val rowsToCheck = min(sampleRows, overlap)
            for (row in 0 until rowsToCheck) {
                val y = top + if (rowsToCheck <= 1) 0 else row * (overlap - 1) / (rowsToCheck - 1)
                val prevRow = (y + shift) * width
                val nextRow = y * width
                for (x in 0 until width) {
                    total += distance(previous[prevRow + x], next[nextRow + x])
                    samples++
                }
            }
            scores[shift] = if (samples == 0) Double.POSITIVE_INFINITY else total.toDouble() / samples
        }
        var best = 1
        for (shift in 2..maxShift) {
            if (scores[shift] < scores[best]) best = shift
        }
        val bestScore = scores[best]
        val alternative = (1..maxShift)
            .filter { abs(it - best) > max(4, contentHeight / 80) }
            .minOfOrNull { scores[it] }
            ?: Double.POSITIVE_INFINITY
        require(bestScore < 16.0 && alternative > bestScore + 0.6) {
            "无法可靠拼接，请少滚动一些并保留上一屏的部分内容"
        }
        return Join(best, bottom)
    }

    /**
     * 把缩略图粗定位结果换算到原始分辨率，并给出待复核的候选偏移。
     * 调用方应使用原始像素行进一步确认，确认失败时保留上一屏结果。
     */
    fun scaleJoin(join: Join, sampleHeight: Int, fullHeight: Int): Join {
        if (sampleHeight <= 0 || fullHeight <= 0) return join
        val ratio = fullHeight.toDouble() / sampleHeight
        return Join(
            max(1, (join.shift * ratio).roundToInt()),
            (join.bottom * ratio).roundToInt().coerceAtLeast(0),
        )
    }
}
