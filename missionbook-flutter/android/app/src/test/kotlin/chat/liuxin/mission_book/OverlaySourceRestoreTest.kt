package chat.liuxin.mission_book

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 工作包 A 的纯逻辑回归：
 * - capture ticket 与发起来源绑定，ticket 不匹配时丢弃；
 * - 来源（圆形菜单 / 已有会话 / 主动提醒）在成功、取消、授权拒绝、投影失效、失败下都恢复来源；
 * - 截图恢复与主动通知分流，捕获中/待提醒互斥；
 * - 圆形动作顺序与菜单几何（含左右镜像）。
 *
 * 这里不碰 Android View、WindowManager 或 MediaProjection，真机窗口行为仍需设备验收。
 */
class OverlaySourceRestoreTest {
    @Test
    fun `main window hides all overlay surfaces without reopening collapsed capture tools`() {
        for (capture in listOf(true, false)) {
            for (expanded in listOf(true, false)) {
                for (visible in listOf(true, false)) {
                    assertEquals(OverlaySurface.Hidden, overlaySurface(true, capture, visible, expanded))
                }
            }
        }
        assertEquals(OverlaySurface.Bubble, overlaySurface(false, false, false, false))
        assertEquals(OverlaySurface.Hidden, overlaySurface(false, true, false, true))
        assertEquals(OverlaySurface.Bubble, overlaySurface(false, true, true, false))
        assertEquals(OverlaySurface.BubbleAndTools, overlaySurface(false, true, true, true))
    }

    private val allOutcomes = CaptureOutcome.values().toList()

    @Test
    fun `quick actions origin shows a bubble after delivery and restores the menu otherwise`() {
        for (outcome in allOutcomes) {
            assertEquals(
                "圆形菜单来源在 $outcome 时应恢复到对应的可用表面",
                if (outcome == CaptureOutcome.Delivered) OverlayRestorePlan.Bubble
                else OverlayRestorePlan.QuickActions,
                CaptureRestoreRules.plan(CaptureOrigin.QuickActions, outcome),
            )
        }
    }

    @Test
    fun `conversation origin keeps the original draft and only flags delivered on success`() {
        val origin = CaptureOrigin.Conversation("draft-42", "notice-7")
        assertEquals("draft-42", origin.draftKey)
        assertEquals("notice-7", origin.noticeId)
        for (outcome in allOutcomes) {
            val plan = CaptureRestoreRules.plan(origin, outcome) as OverlayRestorePlan.Conversation
            assertEquals("从会话发起的截图必须回到发起时的草稿", "draft-42", plan.draftKey)
            assertEquals(
                "只有成功交付才显示已交付图片",
                outcome == CaptureOutcome.Delivered,
                plan.deliveredImage,
            )
        }
    }

    @Test
    fun `notice origin restores the same notice surface even after cancellation`() {
        for (outcome in allOutcomes) {
            val plan = CaptureRestoreRules.plan(CaptureOrigin.Notice("notice-9"), outcome)
            assertEquals(OverlayRestorePlan.Notice("notice-9"), plan)
        }
    }

    @Test
    fun `unknown origin only restores the bubble and never guesses a panel`() {
        for (outcome in allOutcomes) {
            assertEquals(OverlayRestorePlan.Bubble, CaptureRestoreRules.plan(null, outcome))
        }
    }

    @Test
    fun `capture ticket binding rejects mismatched and missing tickets`() {
        val binding = CaptureTicketBinding("ticket-a", CaptureOrigin.QuickActions)
        assertTrue(binding.matches("ticket-a"))
        assertFalse("来自其它截图的迟到回调不能恢复当前来源", binding.matches("ticket-b"))
        assertFalse(binding.matches(null))
        assertFalse(binding.matches(""))
        // 会话来源的 ticket 同样只认精确身份。
        assertTrue(CaptureTicketBinding("ticket-b", CaptureOrigin.Conversation("draft-1")).matches("ticket-b"))
    }

    @Test
    fun `notice presentation is blocked while capturing or while a notice is pending`() {
        assertTrue(CaptureRestoreRules.noticeAllowed(takingCapture = false, noticePending = false, overlaysAllowed = true))
        assertFalse("截图进行中不能插入主动提醒", CaptureRestoreRules.noticeAllowed(true, false, true))
        assertFalse("同一提醒未处理完不能重复插入", CaptureRestoreRules.noticeAllowed(false, true, true))
        assertFalse("没有悬浮权限不能假装已显示", CaptureRestoreRules.noticeAllowed(false, false, false))
    }

    @Test
    fun `primary and more action order is fixed`() {
        assertEquals(
            listOf("文字", "通话", "截图", "更多"),
            AssistantOverlayQuickMenu.primaryActions.map { it.label },
        )
        assertEquals(
            listOf("会话", "感知", "关闭", "返回"),
            AssistantOverlayQuickMenu.moreActions.map { it.label },
        )
    }

    private fun boxOf(width: Int, height: Int) = OverlayPanelPlacement.Box(0, 0, width, height)
    private val avatar = AssistantNativeTheme.overlayAvatar
    private fun ballOf(left: Int, top: Int) = OverlayPanelPlacement.Box(left, top, left + avatar, top + avatar)

    @Test
    fun `chat call and capture avoid the avatar after dragging changing height or rotating`() {
        val gap = AssistantNativeTheme.overlayPanelGap
        val min = AssistantNativeTheme.overlayMinWidth
        for ((width, height) in listOf(320 to 620, 394 to 850, 850 to 394, 1024 to 720)) {
            val safe = OverlayPanelPlacement.Box(gap, gap, width - gap, height - gap)
            for (x in listOf(0, (width - avatar) / 2, width - avatar)) {
                for (y in listOf(0, (height - avatar) / 2, height - avatar)) {
                    val ball = ballOf(x, y)
                    for (preferred in listOf(min, AssistantNativeTheme.overlayPanelWidth)) {
                        val slot = requireNotNull(OverlayPanelPlacement.choose(safe, ball, preferred, min, gap))
                        assertTrue(slot.width in min..preferred)
                        assertTrue(slot.x >= safe.left && slot.x + slot.width <= safe.right)
                        for (content in listOf(48, 96, 104, 320)) {
                            val h = minOf(content, slot.height)
                            val top = slot.y(h)
                            assertTrue(top >= safe.top && top + h <= safe.bottom)
                            assertTrue("面板不得盖住悬浮球 $ball $slot",
                                slot.x + slot.width + gap <= ball.left || slot.x >= ball.right + gap ||
                                    top + h + gap <= ball.top || top >= ball.bottom + gap)
                        }
                    }
                }
            }
        }
    }

    @Test
    fun `menu opens inward with four non-overlapping buttons`() {
        val frame = boxOf(1000, 2000)
        val ball = ballOf(frame.right - avatar, 600)
        val placement = AssistantOverlayQuickMenu.place(frame, ball) { it }
        requireNotNull(placement)
        assertEquals("四个动作的布置", 4, placement.buttons.size)
        for (button in placement.buttons) {
            assertTrue(
                "动作必须完整落在可用区域内：$button",
                button.left >= frame.left && button.top >= frame.top &&
                    button.right <= frame.right && button.bottom <= frame.bottom,
            )
            assertTrue("动作要在主球内侧，不遮挡头像触控", button.right <= ball.left)
        }
        for (i in placement.buttons.indices) {
            for (j in i + 1 until placement.buttons.size) {
                val a = placement.buttons[i]
                val b = placement.buttons[j]
                val overlap = a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom
                assertFalse("动作之间不能重叠：$a / $b", overlap)
            }
        }
        assertTrue("动作按上到下排布", placement.buttons.first().top < placement.buttons.last().top)
    }

    @Test
    fun `pending action keeps the same round menu at either screen edge`() {
        val frame = boxOf(360, 720)
        for (ball in listOf(ballOf(0, 0), ballOf(frame.right - avatar, frame.bottom - avatar))) {
            val menu = requireNotNull(AssistantOverlayQuickMenu.place(frame, ball, 6) { it })
            assertEquals(6, menu.buttons.size)
            assertTrue(menu.buttons.zipWithNext().all { (a, b) -> a.bottom < b.top })
            assertTrue(menu.buttons.all {
                it.top >= frame.top && it.bottom <= frame.bottom &&
                    (it.right <= ball.left || it.left >= ball.right)
            })
        }
    }

    @Test
    fun `menu mirrors exactly when the bubble is docked on the left`() {
        val frame = boxOf(1000, 2000)
        val right = requireNotNull(AssistantOverlayQuickMenu.place(frame, ballOf(frame.right - avatar, 600)) { it })
        val left = requireNotNull(AssistantOverlayQuickMenu.place(frame, ballOf(0, 600)) { it })
        assertEquals(right.buttons.size, left.buttons.size)
        for (index in right.buttons.indices) {
            val mirrored = right.buttons[index]
            val actual = left.buttons[index]
            assertEquals("第 $index 个动作的纵向位置不随左右镜像改变", mirrored.top, actual.top)
            assertEquals(
                "左右镜像后的横向位置应关于屏幕中线对称",
                frame.width - mirrored.right,
                actual.left,
            )
            assertTrue("左侧球展开时动作在主球内侧", actual.left >= avatar)
        }
    }

    @Test
    fun `middle pair has the same visible gap as its neighbours`() {
        for (scale in listOf(1f, 2.625f, 3f)) {
            val dp = { n: Int -> (n * scale + .5f).toInt() }
            val frame = boxOf(dp(360), dp(720))
            for (left in listOf(0, 360 - avatar)) for (top in listOf(0, 300, 720 - avatar)) {
                val ball = OverlayPanelPlacement.Box(dp(left), dp(top), dp(left + avatar), dp(top + avatar))
                for (count in 4..6) {
                    val menu = requireNotNull(AssistantOverlayQuickMenu.place(frame, ball, count, dp))
                    val gaps = menu.buttons.zipWithNext().map { (a,b) ->
                        assertTrue(a.bottom < b.top)
                        kotlin.math.hypot((a.left-b.left).toDouble(),(a.top-b.top).toDouble()) - a.width
                    }
                    assertTrue("unexpected gaps: $gaps", gaps.all { kotlin.math.abs(it - dp(16)) <= 1 })
                }
            }
        }
    }

    @Test
    fun `short landscape uses compact pitch without overlapping targets`() {
        val menu = requireNotNull(AssistantOverlayQuickMenu.place(boxOf(720, 280), ballOf(0, 130), 5) { it })
        assertTrue(menu.buttons.zipWithNext().all { (a,b) -> a.bottom + 4 <= b.top })
        assertTrue(menu.window.top >= 0 && menu.window.bottom <= 280)
    }

    @Test
    fun `menu placement refuses frames that cannot hold the arc`() {
        // 可用宽度连一个动作球加半径都放不下时，必须拒绝而不是画出残缺菜单。
        val narrow = boxOf(120, 400)
        assertNull(AssistantOverlayQuickMenu.place(narrow, ballOf(64, 160)) { it })
    }
}
