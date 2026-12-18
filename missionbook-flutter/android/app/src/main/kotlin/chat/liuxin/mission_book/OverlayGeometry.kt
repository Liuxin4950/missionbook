package chat.liuxin.mission_book

/** 悬浮球边缘吸附与面板避让的纯几何规则。 */
internal object OverlayEdgeGeometry {
    fun nearEdge(x: Int, screenWidth: Int, bubbleWidth: Int, threshold: Int): Boolean {
        val maximum = (screenWidth - bubbleWidth).coerceAtLeast(0)
        return x <= threshold || x >= maximum - threshold
    }
    fun inwardDistance(left: Boolean, dx: Int): Int = if (left) dx else -dx
    fun revealedX(left: Boolean, screenWidth: Int, bubbleWidth: Int, gap: Int): Int =
        (if (left) gap else screenWidth - bubbleWidth - gap).coerceIn(0, (screenWidth - bubbleWidth).coerceAtLeast(0))
}

/** 悬浮球旁提示条（截图/语音进度共用）的屏幕坐标定位。 */
internal object OverlayHintGeometry {
    /**
     * 提示条与球垂直居中，并按球所在半屏放到球内侧；越界时夹回安全框。
     * 坐标全部使用屏幕像素，与 WindowManager 布局参数一致。
     */
    fun place(
        frameLeft: Int,
        frameTop: Int,
        frameRight: Int,
        frameBottom: Int,
        ballX: Int,
        ballY: Int,
        ballWidth: Int,
        ballHeight: Int,
        hintWidth: Int,
        hintHeight: Int,
        gap: Int,
    ): Pair<Int, Int> {
        val opensLeft = ballX + ballWidth / 2 >= (frameLeft + frameRight) / 2
        val x = (if (opensLeft) ballX - hintWidth - gap else ballX + ballWidth + gap)
            .coerceIn(frameLeft, maxOf(frameLeft, frameRight - hintWidth))
        val y = (ballY + (ballHeight - hintHeight) / 2)
            .coerceIn(frameTop, maxOf(frameTop, frameBottom - hintHeight))
        return x to y
    }
}

/** 可用区域和头像均用同一屏幕坐标；先选与头像不相交的区域，再测量面板。 */
internal object OverlayPanelPlacement {
    data class Box(val left: Int, val top: Int, val right: Int, val bottom: Int) {
        val width get() = (right - left).coerceAtLeast(0)
        val height get() = (bottom - top).coerceAtLeast(0)
    }

    data class Slot(
        val x: Int,
        val width: Int,
        val top: Int,
        val bottom: Int,
        val anchorY: Int,
        val above: Boolean,
        val centered: Boolean = false,
    ) {
        val height get() = bottom - top
        fun y(measured: Int): Int {
            val raw = when {
                centered -> anchorY - measured / 2
                above -> bottom - measured
                else -> anchorY
            }
            return raw.coerceIn(top, (bottom - measured).coerceAtLeast(top))
        }
    }

    fun choose(safe: Box, ball: Box, preferred: Int, minimum: Int, gap: Int): Slot? {
        if (safe.width == 0 || safe.height == 0) return null
        val left = ball.left - gap - safe.left
        val right = safe.right - ball.right - gap
        val width = minOf(preferred, safe.width)
        val x = (if (ball.left + ball.right >= safe.left + safe.right) ball.right - width else ball.left)
            .coerceIn(safe.left, safe.right - width)
        val upperEnd = (ball.top - gap).coerceIn(safe.top, safe.bottom)
        val lowerStart = (ball.bottom + gap).coerceIn(safe.top, safe.bottom)
        val upper = upperEnd - safe.top
        val lower = safe.bottom - lowerStart
        val side = maxOf(left, right)
        if (side >= minimum || (side > 0 && maxOf(upper, lower) < gap * 8)) {
            val w = minOf(side, width)
            val sideX = if (left >= right) ball.left - gap - w else ball.right + gap
            val ballCenterY = (ball.top + ball.bottom) / 2
            return Slot(
                sideX.coerceIn(safe.left, safe.right - w),
                w,
                safe.top,
                safe.bottom,
                ballCenterY,
                above = false,
                centered = true,
            )
        }
        return when {
            lower >= upper && lower > 0 -> Slot(x, width, lowerStart, safe.bottom, lowerStart, false)
            upper > 0 -> Slot(x, width, safe.top, upperEnd, upperEnd, true)
            else -> null
        }
    }
}
