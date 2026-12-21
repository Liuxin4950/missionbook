package chat.liuxin.mission_book

/** Small projection helpers for the collapsed Android overlay tool history. */
internal object AssistantOverlayProcessSummary {
    fun title(running: Boolean, count: Int): String {
        if (count == 0) return "思考过程"
        val state = if (running) "正在处理" else "处理过程"
        return "$state · $count 项操作"
    }

    fun operationLabel(operation: Map<*, *>, compact: Boolean = false): String {
        val label = operation["label"] as? String ?: "操作"
        if (compact && operation["status"] == "succeeded") return label
        val status = when (operation["status"]) {
            "succeeded" -> "已完成"
            "failed" -> "未完成"
            "waitingConfirmation" -> "待确认"
            "unknown" -> "结果待核对"
            else -> "进行中"
        }
        return "$label · $status"
    }

    fun shouldShowOperation(operation: Map<*, *>): Boolean = when (operation["status"]) {
        "waitingConfirmation", "unknown", "failed" -> true
        "succeeded" -> operation["missionId"] is String
        else -> false
    }
}
