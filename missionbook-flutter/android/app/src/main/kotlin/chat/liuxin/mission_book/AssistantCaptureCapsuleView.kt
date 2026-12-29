package chat.liuxin.mission_book

import android.content.Context
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import chat.liuxin.mission_book.AssistantNativeTheme as Theme

/** 由原悬浮球拖动。首排工具始终可用，有截图后才展开批次操作。 */
internal class AssistantCaptureCapsuleView(
    context: Context,
    onCapture: () -> Unit,
    onSelect: () -> Unit,
    onLong: () -> Unit,
    onPreview: () -> Unit,
    onUndo: () -> Unit,
    onDone: () -> Unit,
    private val onCancel: () -> Unit,
    onJoinNext: () -> Unit,
    onLongUndo: () -> Unit,
    onLongDone: () -> Unit,
    onLongCancel: () -> Unit,
) : LinearLayout(context) {
    private val p = Theme.palette(context)
    private var longMode = false
    private val capture = tool("截图", R.drawable.assistant_capture, onCapture)
    private val select = tool("选区", R.drawable.assistant_crop, onSelect)
    private val startLong = tool("长图", R.drawable.assistant_long_capture, onLong)
    private val join = tool("接下一屏", R.drawable.assistant_long_capture, onJoinNext)
    private val preview = AssistantOverlayAction(context, p, "预览", tint = p.primary, action = onPreview)
    private val undo = AssistantOverlayAction(context, p, "撤销", tint = p.textSecondary) {
        if (longMode) onLongUndo() else onUndo()
    }
    private val done = AssistantOverlayAction(context, p, "完成", tint = p.onPrimary, fill = p.primary) {
        if (longMode) onLongDone() else onDone()
    }
    private val cancel = Theme.panelIcon(context, R.drawable.assistant_close, "退出截图", p, action = ::requestExit)
    private val mainTools = listOf(capture, select, startLong)
    private val tools = row(capture, select, startLong, join).apply { addView(cancel) }
    private val batch = row(preview, undo, done)
    private val discard = AssistantOverlayAction(context, p, "放弃", tint = p.error, fill = p.errorSoft) {
        if (longMode) onLongCancel() else onCancel()
    }
    private val confirmation = row(discard, AssistantOverlayAction(context, p, "继续截图", tint = p.primary) {
        showConfirmation(false)
    }).apply { visibility = GONE }

    // 常用字号保持短工具条。大字只按实际缺少的宽度扩展，仍受屏幕与面板上限约束。
    val preferredWidth: Int
        get() = (paddingLeft + paddingRight + cancel.layoutParams.width +
            mainTools.maxOf { it.widthWithIcon } * mainTools.size)
            .coerceIn(Theme.dp(context, Theme.overlayMinWidth), Theme.dp(context, Theme.overlayPanelWidth))

    init {
        orientation = VERTICAL
        Theme.styleOverlayPanel(this, p, toolbar = true)
        addView(tools, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(batch, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(confirmation, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        renderBatch(0, false, remaining = MAX_IMAGES, busy = false)
    }

    private fun tool(label: String, icon: Int, action: () -> Unit) =
        AssistantOverlayAction(context, p, label, icon, action = action)

    /** 空批次直接退出。已有图片时，先在原地确认，放弃按钮避开原关闭键的位置。 */
    private fun requestExit() {
        if (!cancel.isEnabled) return
        when {
            confirmation.visibility == VISIBLE -> dismissConfirmation()
            batch.visibility == VISIBLE -> showConfirmation(true)
            else -> onCancel()
        }
    }

    fun dismissConfirmation() {
        if (confirmation.visibility == VISIBLE) showConfirmation(false)
    }

    private fun showConfirmation(confirm: Boolean) {
        // 保留首排和窗口高度，避免确认时窗口移动或连续点击误触“放弃”。
        batch.visibility = if (confirm) GONE else VISIBLE
        confirmation.visibility = if (confirm) VISIBLE else GONE
    }

    private fun row(vararg buttons: View) = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        buttons.forEach { addView(it, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f)) }
    }

    fun renderBatch(count: Int, canUndo: Boolean, remaining: Int, busy: Boolean) {
        render(count, canUndo, count < remaining, busy, longCapture = false)
    }

    fun renderLongState(count: Int, canUndo: Boolean, busy: Boolean) {
        render(count, canUndo, count < MAX_LONG_SCREENS, busy, longCapture = true)
    }

    private fun render(count: Int, canUndo: Boolean, canAdd: Boolean, busy: Boolean, longCapture: Boolean) {
        if (longMode != longCapture) {
            longMode = longCapture
            cancel.setImageResource(if (longMode) R.drawable.assistant_back else R.drawable.assistant_close)
            cancel.contentDescription = if (longMode) "退出长截图" else "退出截图"
            if (android.os.Build.VERSION.SDK_INT >= 26) cancel.tooltipText = cancel.contentDescription
        }
        for (button in mainTools) {
            button.visibility = if (longMode) GONE else VISIBLE
            button.isEnabled = !busy && canAdd
        }
        join.visibility = if (longMode) VISIBLE else GONE
        join.isEnabled = !busy && canAdd
        if (longMode) preview.setLabel("预览 $count 屏", "预览长截图，已采集 $count 屏")
        else preview.setLabel("预览 $count 张", "查看已截取的 $count 张图片")
        discard.setLabel(if (longMode) "放弃长图" else "放弃 $count 张")
        dismissConfirmation()
        batch.visibility = if (count > 0) VISIBLE else GONE
        preview.isEnabled = !busy && count > 0
        undo.isEnabled = !busy && canUndo
        done.isEnabled = !busy && count > 0
        cancel.isEnabled = !busy
        contentDescription = if (longMode) "长截图工具栏，已采集 $count 屏" else "截图工具栏，已截取 $count 张"
    }

    companion object {
        const val MAX_IMAGES = 12
        const val MAX_LONG_SCREENS = 12
    }
}
