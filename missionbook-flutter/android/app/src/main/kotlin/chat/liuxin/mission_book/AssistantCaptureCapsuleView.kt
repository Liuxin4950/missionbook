package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.RippleDrawable
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 连续截图胶囊：悬浮球截图入口的原位置操作条。
 * 两行结构：截图/选区/长图，张数/撤销/完成/取消；长图模式切换为接下一屏/撤销/完成/取消。
 */
internal class AssistantCaptureCapsuleView(
    context: Context,
    private val onCapture: () -> Unit,
    private val onSelect: () -> Unit,
    private val onLong: () -> Unit,
    private val onPreview: () -> Unit,
    private val onUndo: () -> Unit,
    private val onDone: () -> Unit,
    private val onCancel: () -> Unit,
    private val onJoinNext: () -> Unit,
    private val onLongUndo: () -> Unit,
    private val onLongDone: () -> Unit,
    private val onLongCancel: () -> Unit,
) : LinearLayout(context) {
    private val batchRow = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private val batchRow2 = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private val longRow = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private val countButton: TextView
    private val undoButton: TextView
    private val captureButton: TextView
    private val selectButton: TextView
    private val longButton: TextView
    private val longStatus: TextView
    private val joinButton: TextView
    private val longUndoButton: TextView
    private var busy = false
    private var longMode = false
    private var lastCount = 0
    private var lastCanUndo = false
    private var lastLongCount = 1

    private val batchHandle = dragHandle()
    private val longHandle = dragHandle()

    fun setDragTouchListener(listener: View.OnTouchListener?) {
        batchHandle.setOnTouchListener(listener)
        longHandle.setOnTouchListener(listener)
    }

    private fun dragHandle(): TextView = TextView(context).apply {
        text = "⠿"
        setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textBody)
        setTextColor(AssistantNativeTheme.textSecondary)
        gravity = Gravity.CENTER
        minWidth = dp(28)
        minHeight = dp(36)
        contentDescription = "拖动截图工具栏"
    }

    init {
        orientation = VERTICAL
        setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
            dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
        background = AssistantNativeTheme.surface(
            context, AssistantNativeTheme.cardSurface,
            AssistantNativeTheme.radiusLg, AssistantNativeTheme.hairline, 1f,
        )
        elevation = dp(6).toFloat()

        captureButton = tool("截图") { if (!busy) onCapture() }
        selectButton = tool("选区") { if (!busy) onSelect() }
        longButton = tool("长图") { if (!busy) onLong() }
        batchRow.addView(batchHandle, LayoutParams(-2, -2))
        batchRow.addView(captureButton, LayoutParams(-2, -2))
        batchRow.addView(selectButton, LayoutParams(-2, -2))
        batchRow.addView(longButton, LayoutParams(-2, -2))

        batchRow2.setPadding(0, dp(4), 0, 0)
        countButton = tool("▧ 0") { if (!busy) onPreview() }.apply {
            contentDescription = "查看已截图片"
        }
        undoButton = tool("撤销") { if (!busy) onUndo() }
        val doneButton = tool("完成", primary = true) { if (!busy) onDone() }
        val cancelButton = tool("×") { if (!busy) onCancel() }.apply {
            contentDescription = "取消本批截图"
        }
        batchRow2.addView(countButton, LayoutParams(0, -2, 1f))
        batchRow2.addView(undoButton, LayoutParams(-2, -2))
        batchRow2.addView(doneButton, LayoutParams(-2, -2))
        batchRow2.addView(cancelButton, LayoutParams(-2, -2))

        val handleRow = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        longStatus = tool("预览") { if (!busy) onPreview() }.apply {
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textMetadata)
            setTextColor(AssistantNativeTheme.textPrimary)
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(AssistantNativeTheme.spaceXs), 0, dp(AssistantNativeTheme.spaceSm), 0)
        }
        joinButton = tool("接下一屏", primary = true) { if (!busy) onJoinNext() }
        longUndoButton = tool("撤销") { if (!busy) onLongUndo() }
        val longDoneButton = tool("完成") { if (!busy) onLongDone() }
        val longCancelButton = tool("×") { if (!busy) onLongCancel() }.apply {
            contentDescription = "退出长截图"
        }
        handleRow.addView(longHandle, LayoutParams(-2, -2))
        handleRow.addView(longStatus, LayoutParams(0, -2, 1f))
        handleRow.addView(joinButton, LayoutParams(-2, -2))
        handleRow.addView(longUndoButton, LayoutParams(-2, -2))
        handleRow.addView(longDoneButton, LayoutParams(-2, -2))
        handleRow.addView(longCancelButton, LayoutParams(-2, -2))
        longRow.addView(handleRow, LayoutParams(-1, -2))
        longRow.visibility = GONE

        addView(longRow, LayoutParams(-1, -2))
        addView(batchRow, LayoutParams(-1, -2))
        addView(batchRow2, LayoutParams(-1, -2))
        renderBatch(0, false, remaining = MAX_IMAGES, longMode = false)
    }

    fun renderBatch(
        count: Int,
        canUndo: Boolean,
        remaining: Int,
        longMode: Boolean = false,
        busy: Boolean = false,
    ) {
        this.busy = busy
        this.longMode = longMode
        lastCount = count
        lastCanUndo = canUndo
        batchRow.visibility = if (longMode) GONE else VISIBLE
        batchRow2.visibility = if (longMode) GONE else VISIBLE
        longRow.visibility = if (longMode) VISIBLE else GONE
        if (longMode) {
            renderLongState()
            return
        }
        countButton.text = "▧ $count"
        countButton.isEnabled = !busy && count > 0
        countButton.alpha = if (count > 0 && !busy) 1f else .45f
        undoButton.isEnabled = !busy && canUndo
        undoButton.alpha = if (canUndo && !busy) 1f else .45f
        val canAdd = !busy && count < remaining
        captureButton.isEnabled = canAdd
        selectButton.isEnabled = canAdd
        longButton.isEnabled = canAdd
        for (button in listOf(captureButton, selectButton, longButton)) {
            button.alpha = if (canAdd) 1f else .45f
        }
        contentDescription = "截图工具栏，已截取 $count 张"
    }

    fun renderLongState(count: Int = lastLongCount, canUndo: Boolean = count > 1, busy: Boolean = this.busy) {
        this.busy = busy
        this.longMode = true
        lastLongCount = count
        // 长图模式只展示长图操作行，避免普通截图按钮与“接下一屏”同时存在。
        batchRow.visibility = GONE
        batchRow2.visibility = GONE
        longRow.visibility = VISIBLE
        longStatus.text = "预览 $count"
        longStatus.contentDescription = "预览长截图，已采集 $count 屏"
        joinButton.isEnabled = !busy && count < MAX_LONG_SCREENS
        joinButton.alpha = if (!busy && count < MAX_LONG_SCREENS) 1f else .45f
        longUndoButton.isEnabled = !busy && canUndo
        longUndoButton.alpha = if (!busy && canUndo) 1f else .45f
        contentDescription = "长截图工具栏，已采集 $count 屏"
    }

    private fun tool(label: String, primary: Boolean = false, action: () -> Unit): TextView =
        TextView(context).apply {
            text = label
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textMetadata)
            setTextColor(
                if (primary) AssistantNativeTheme.onPrimary else AssistantNativeTheme.primary,
            )
            gravity = Gravity.CENTER
            minWidth = dp(44)
            minHeight = dp(36)
            setPadding(dp(AssistantNativeTheme.spaceSm), 0, dp(AssistantNativeTheme.spaceSm), 0)
            isFocusable = true
            isClickable = true
            contentDescription = label
            background = RippleDrawable(
                ColorStateList.valueOf(AssistantNativeTheme.ripple),
                AssistantNativeTheme.surface(
                    context,
                    if (primary) AssistantNativeTheme.primary else AssistantNativeTheme.primarySoft,
                    AssistantNativeTheme.radiusMd,
                ),
                null,
            )
            setOnClickListener { action() }
        }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density + .5f).toInt()

    companion object {
        const val MAX_IMAGES = 12
        const val MAX_LONG_SCREENS = 12
    }
}
