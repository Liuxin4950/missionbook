package chat.liuxin.mission_book

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AssistantOverlayProcessSummaryTest {
    @Test
    fun runningAndFinishedSummariesIncludeTheOperationCount() {
        assertEquals("正在处理 · 2 项操作", AssistantOverlayProcessSummary.title(true, 2))
        assertEquals("处理过程 · 2 项操作", AssistantOverlayProcessSummary.title(false, 2))
    }

    @Test
    fun historyCollapsesCompletedReadsButKeepsActionsAndUncertainResultsVisible() {
        assertFalse(AssistantOverlayProcessSummary.shouldShowOperation(mapOf("status" to "succeeded")))
        assertTrue(AssistantOverlayProcessSummary.shouldShowOperation(mapOf("status" to "waitingConfirmation")))
        assertTrue(AssistantOverlayProcessSummary.shouldShowOperation(mapOf("status" to "unknown")))
        assertTrue(AssistantOverlayProcessSummary.shouldShowOperation(mapOf("status" to "failed")))
        assertTrue(
            AssistantOverlayProcessSummary.shouldShowOperation(
                mapOf("status" to "succeeded", "missionId" to "mission-1"),
            ),
        )
    }

    @Test
    fun operationDetailsUseTheSharedSummaryWording() {
        assertEquals(
            "读取规划文件 · 已完成",
            AssistantOverlayProcessSummary.operationLabel(
                mapOf("label" to "读取规划文件", "status" to "succeeded"),
            ),
        )
    }
}
