package chat.liuxin.mission_book

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureAndStitchTest {
    @Test
    fun `full screen selection allows direct drag to crop and restores full on tiny tap`() {
        val selection = CaptureSelection()
        selection.bounds(1000f, 800f)
        selection.full()
        assertTrue(selection.isFull)

        // 轻点未拖动，松手后恢复全屏选区
        selection.begin(500f, 400f, 24f)
        selection.drag(505f, 404f)
        selection.finish(24f)
        assertTrue(selection.isFull)

        // 直接在屏幕中划选区域，无需先切“局部”
        selection.begin(200f, 150f, 24f)
        selection.drag(700f, 550f)
        selection.finish(24f)
        assertFalse(selection.isFull)
        assertEquals(CaptureSelection.Box(200f, 150f, 700f, 550f), selection.box)
    }

    @Test
    fun `side panel placement vertically centers on the floating ball`() {
        val safe = OverlayPanelPlacement.Box(0, 100, 1080, 2200)
        val ball = OverlayPanelPlacement.Box(1000, 1000, 1056, 1056)
        val slot = OverlayPanelPlacement.choose(safe, ball, preferred = 600, minimum = 400, gap = 20)
        requireNotNull(slot)
        assertTrue(slot.centered)
        // 球心在 1028，面板高 400 时应居于 828 附近
        assertEquals(828, slot.y(400))
    }

    @Test(expected = IllegalArgumentException::class)
    fun `unchanged page cannot add a second screen`() {
        val page = IntArray(64 * 160) { it * 317 }
        LongCaptureMatcher.match(page, page.copyOf(), 64, 160)
    }

    @Test(expected = IllegalArgumentException::class)
    fun `repeating rows with multiple equal offsets must not silently stitch`() {
        fun page(offset: Int) = IntArray(64 * 160) { ((it / 64 + offset) % 12) * 0x121212 }
        LongCaptureMatcher.match(page(0), page(5), 64, 160)
    }

    @Test
    fun `static bars tolerate small clock changes at both resolutions`() {
        assertEquals(61, LongCaptureMatcher.requiredMatches(64))
        assertEquals(1026, LongCaptureMatcher.requiredMatches(1080))
    }

    @Test
    fun `long capture matcher finds scroll shift despite static top and bottom bars`() {
        val width = 32
        val height = 200
        val topStatic = 24
        val bottomStatic = 20
        val shift = 50
        val prev = IntArray(width * height)
        val next = IntArray(width * height)

        fun contentPixel(y: Int, x: Int): Int {
            val r = (y * 17 + x * 31) and 0xFF
            val g = (y * 43 + x * 13 + 70) and 0xFF
            val b = (y * 29 + x * 53 + 140) and 0xFF
            return (0xFF shl 24) or (r shl 16) or (g shl 8) or b
        }

        for (y in 0 until height) {
            for (x in 0 until width) {
                val idx = y * width + x
                when {
                    y < topStatic -> {
                        prev[idx] = 0xFF202020.toInt()
                        next[idx] = 0xFF202020.toInt()
                    }
                    y >= height - bottomStatic -> {
                        prev[idx] = 0xFF101010.toInt()
                        next[idx] = 0xFF101010.toInt()
                    }
                    else -> {
                        prev[idx] = contentPixel(y, x)
                        next[idx] = contentPixel(y + shift, x)
                    }
                }
            }
        }

        val join = LongCaptureMatcher.match(prev, next, width, height)
        assertEquals(shift, join.shift)
        assertEquals(bottomStatic, join.bottom)
    }
}
