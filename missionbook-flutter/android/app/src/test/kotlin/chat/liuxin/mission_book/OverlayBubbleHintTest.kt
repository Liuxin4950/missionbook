package chat.liuxin.mission_book

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class OverlayBubbleHintTest {
    @Test
    fun `return to call is only available during an ongoing call`() {
        for (phase in listOf("starting", "listening", "transcribing", "thinking", "speaking")) {
            assertTrue(phase, isOngoingCall(phase))
        }
        for (phase in listOf(null, "idle", "ended", "error", "failed", "unknown")) {
            assertFalse(phase, isOngoingCall(phase))
        }
    }

    @Test
    fun `wire voice phases map to labels and ignore inactive states`() {
        val starting = OverlayVoiceStatus.fromWire(mapOf("phase" to "starting", "seconds" to 0))
        assertEquals("正在准备麦克风", starting?.label)
        assertTrue(starting!!.active)

        val listening = OverlayVoiceStatus.fromWire(mapOf("phase" to "listening", "seconds" to 83))
        assertEquals("正在录音 1:23", listening?.label)

        val transcribing = OverlayVoiceStatus.fromWire(mapOf("phase" to "transcribing", "seconds" to 83))
        assertEquals("正在识别语音", transcribing?.label)

        assertNull(OverlayVoiceStatus.fromWire(mapOf("phase" to "idle", "seconds" to 0)))
        assertNull(OverlayVoiceStatus.fromWire(mapOf("phase" to "cancelling", "seconds" to 0)))
        assertNull(OverlayVoiceStatus.fromWire(mapOf("phase" to "unknown", "seconds" to 0)))
        assertNull(OverlayVoiceStatus.fromWire(null))
        assertFalse(OverlayVoiceStatus("idle", 0).active)
    }

    @Test
    fun `elapsed seconds are clamped and formatted as minutes and seconds`() {
        assertEquals("0:00", OverlayVoiceStatus.formatElapsed(-5))
        assertEquals("0:09", OverlayVoiceStatus.formatElapsed(9))
        assertEquals("1:02", OverlayVoiceStatus.formatElapsed(62))
    }

    @Test
    fun `hint sits inside the ball and clamps to the safe frame`() {
        // 球在屏幕右侧时提示放到球的左边，并与球垂直居中。
        val right = OverlayHintGeometry.place(
            frameLeft = 0,
            frameTop = 0,
            frameRight = 1000,
            frameBottom = 800,
            ballX = 900,
            ballY = 300,
            ballWidth = 56,
            ballHeight = 56,
            hintWidth = 160,
            hintHeight = 40,
            gap = 8,
        )
        assertEquals(900 - 160 - 8 to 300 + 8, right)

        // 球在屏幕左侧时提示放到球的右边。
        val left = OverlayHintGeometry.place(
            frameLeft = 0,
            frameTop = 0,
            frameRight = 1000,
            frameBottom = 800,
            ballX = 12,
            ballY = 300,
            ballWidth = 56,
            ballHeight = 56,
            hintWidth = 160,
            hintHeight = 40,
            gap = 8,
        )
        assertEquals(12 + 56 + 8 to 308, left)

        // 靠近底边时夹回安全框；窄屏时左右也不能越界。
        val clamped = OverlayHintGeometry.place(
            frameLeft = 10,
            frameTop = 20,
            frameRight = 210,
            frameBottom = 120,
            ballX = 100,
            ballY = 100,
            ballWidth = 56,
            ballHeight = 56,
            hintWidth = 160,
            hintHeight = 40,
            gap = 8,
        )
        assertEquals(10 to 80, clamped)
    }
}
