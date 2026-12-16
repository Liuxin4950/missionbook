package chat.liuxin.mission_book

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 悬浮待处理展示的纯规则回归：
 * - 悬浮球角标文案（0 隐藏、超量收敛为 9+）；
 * - 待处理摘要的裁剪与兜底文案；
 * - “查看完整提案”按钮只在等待确认且要求人工核对时出现。
 *
 * 这里不碰 Android View 或 WindowManager，真实悬浮渲染仍需设备验收。
 */
class AssistantOverlayPendingTest {
    @Test
    fun `badge is hidden when nothing is pending`() {
        assertNull(AssistantOverlayPendingRules.badgeLabel(0))
        assertNull("负数同样视为无待处理", AssistantOverlayPendingRules.badgeLabel(-3))
    }

    @Test
    fun `badge shows exact count up to nine and caps the rest`() {
        assertEquals("1", AssistantOverlayPendingRules.badgeLabel(1))
        assertEquals("9", AssistantOverlayPendingRules.badgeLabel(9))
        assertEquals("10 之后统一收敛为 9+，避免角标撑破圆形", "9+", AssistantOverlayPendingRules.badgeLabel(10))
        assertEquals("9+", AssistantOverlayPendingRules.badgeLabel(99))
    }

    @Test
    fun `title renders the aggregated pending count`() {
        assertEquals("待处理 3", AssistantOverlayPendingRules.title(3))
    }

    @Test
    fun `visible requests skip entries without an id and fall back to a generic label`() {
        val requests = listOf(
            mapOf<Any?, Any?>("id" to "req-1", "summary" to "确认写入日程"),
            mapOf<Any?, Any?>("id" to "", "summary" to "空 id 必须丢弃"),
            mapOf<Any?, Any?>("summary" to "缺 id 必须丢弃"),
            mapOf<Any?, Any?>("id" to "req-2", "summary" to "   "),
        )
        val visible = AssistantOverlayPendingRules.visibleRequests(requests)
        assertEquals(2, visible.size)
        assertEquals("req-1" to "确认写入日程", visible[0])
        assertEquals("空摘要回到通用文案", "req-2" to "待处理请求", visible[1])
    }

    @Test
    fun `visible requests are capped to the panel capacity`() {
        val many = (1..(AssistantOverlayPendingRules.MAX_VISIBLE + 5)).map {
            mapOf<Any?, Any?>("id" to "req-$it", "summary" to "待处理 $it")
        }
        assertEquals(AssistantOverlayPendingRules.MAX_VISIBLE, AssistantOverlayPendingRules.visibleRequests(many).size)
    }

    @Test
    fun `review action only appears for waiting confirmations that require review`() {
        assertTrue(AssistantOverlayPendingRules.reviewRequired("waitingConfirmation", true))
        assertFalse("未要求人工核对时不额外给按钮", AssistantOverlayPendingRules.reviewRequired("waitingConfirmation", false))
        assertFalse("非等待确认状态不出现该动作", AssistantOverlayPendingRules.reviewRequired("executing", true))
        assertFalse("缺失标记按不需要处理", AssistantOverlayPendingRules.reviewRequired("waitingConfirmation", null))
    }
}