package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.StateListDrawable
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import chat.liuxin.mission_book.AssistantNativeTheme as Theme
import kotlin.math.ceil

/** 普通截图和长图共用两行四列。切换模式只替换首行采集工具，拖柄和下排操作不移动。 */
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
    private val p = Theme.palette(context)
    private var longMode = false
    private val handle = TextView(context).apply {
        text = "⠿"
        Theme.text(this, Theme.textBody, p.textSecondary)
        gravity = Gravity.CENTER
        minHeight = dp(Theme.minTouchDp)
        contentDescription = "拖动截图工具栏"
    }
    private val capture = tool("截图", action = onCapture)
    private val select = tool("选区", action = onSelect)
    private val startLong = tool("长图", action = onLong)
    private val join = tool("接下一屏", action = onJoinNext)
    private val preview = tool("0 张", action = onPreview)
    private val undo = tool("撤销") { if (longMode) onLongUndo() else onUndo() }
    private val done = tool("完成", primary = true) { if (longMode) onLongDone() else onDone() }
    private val cancel = tool("×") { if (longMode) onLongCancel() else onCancel() }

    init {
        orientation = VERTICAL
        val pad = dp(Theme.spaceXs)
        setPadding(pad, pad, pad, pad)
        // 预留两位计数的空间，避免大字号或第 10 张截图导致窗口跳动。
        val countWidth = ceil(preview.paint.measureText("$MAX_IMAGES 张")).toInt()
        minimumWidth = 4 * maxOf(dp(Theme.minTouchDp), countWidth + dp(Theme.spaceMd)) + pad * 2
        background = Theme.surface(context, p.cardSurface, Theme.radiusLg, p.hairline, 1f)
        elevation = dp(6).toFloat()

        val tools = row(handle, capture, select, startLong)
        tools.addView(join, LayoutParams(0, LayoutParams.MATCH_PARENT, 3f))
        addView(tools, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(row(preview, undo, done, cancel), LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        renderBatch(0, false, remaining = MAX_IMAGES, busy = false)
    }

    private fun row(vararg buttons: TextView) = LinearLayout(context).apply {
        orientation = HORIZONTAL
        buttons.forEach { addView(it, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f)) }
    }

    fun setDragTouchListener(listener: View.OnTouchListener?) {
        handle.setOnTouchListener(listener)
    }

    fun renderBatch(count: Int, canUndo: Boolean, remaining: Int, busy: Boolean) {
        render(count, canUndo, count < remaining, busy, longCapture = false)
    }

    fun renderLongState(count: Int, canUndo: Boolean, busy: Boolean) {
        render(count, canUndo, count < MAX_LONG_SCREENS, busy, longCapture = true)
    }

    private fun render(count: Int, canUndo: Boolean, canAdd: Boolean, busy: Boolean, longCapture: Boolean) {
        longMode = longCapture
        for (button in listOf(capture, select, startLong)) {
            button.visibility = if (longMode) GONE else VISIBLE
            button.isEnabled = !busy && canAdd
        }
        join.visibility = if (longMode) VISIBLE else GONE
        join.isEnabled = !busy && canAdd
        preview.text = if (longMode) "$count 屏" else "$count 张"
        preview.contentDescription = if (longMode) "预览长截图，已采集 $count 屏" else "查看已截取的 $count 张图片"
        preview.isEnabled = !busy && count > 0
        undo.isEnabled = !busy && canUndo
        done.isEnabled = !busy && count > 0
        cancel.isEnabled = !busy
        cancel.contentDescription = if (longMode) "退出长截图" else "取消本批截图"
        contentDescription = if (longMode) "长截图工具栏，已采集 $count 屏" else "截图工具栏，已截取 $count 张"
    }

    private fun tool(label: String, primary: Boolean = false, action: () -> Unit): TextView =
        TextView(context).apply {
            text = label
            Theme.text(this, if (label == "×") Theme.textTitle else Theme.textMetadata)
            val disabled = intArrayOf(-android.R.attr.state_enabled)
            val enabledColor = if (primary) p.onPrimary else p.primary
            setTextColor(ColorStateList(arrayOf(disabled, intArrayOf()), intArrayOf(p.onDisabled, enabledColor)))
            gravity = Gravity.CENTER
            minHeight = dp(Theme.minTouchDp)
            isFocusable = true
            val fill = if (primary) p.primary else p.primarySoft
            val surface = StateListDrawable().apply {
                addState(disabled, Theme.surface(context, p.surfaceMuted, Theme.radiusSm))
                addState(intArrayOf(), Theme.clickableSurface(context, fill, Theme.radiusSm))
            }
            // 内缩可见底色，保留整格触控区。
            val x = dp(Theme.spaceXs / 2)
            val y = dp(Theme.spaceXs)
            background = InsetDrawable(surface, x, y, x, y)
            setOnClickListener { action() }
        }

    private fun dp(value: Int): Int = Theme.dp(context, value)

    companion object {
        const val MAX_IMAGES = 12
        const val MAX_LONG_SCREENS = 12
    }
}
