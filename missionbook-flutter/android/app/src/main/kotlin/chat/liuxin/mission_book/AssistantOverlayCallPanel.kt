package chat.liuxin.mission_book

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import chat.liuxin.mission_book.AssistantNativeTheme as Theme

/** 用工作区上报的阶段判断能否返回原通话，收起面板本身不改变通话状态。 */
internal fun isOngoingCall(phase: String?): Boolean = when (phase) {
    "starting", "listening", "transcribing", "thinking", "speaking" -> true
    else -> false
}

/** Renders the Dart-owned call state with the compact visual language of the chat overlay. */
internal class AssistantOverlayCallPanel(
    context: Context,
    private val onMute: (Boolean) -> Unit,
    private val onSpeaker: (Boolean) -> Unit,
    private val onStopReply: () -> Unit,
    private val onHangUp: () -> Unit,
    private val onResize: () -> Unit,
    private val onDismiss: () -> Unit,
) : LinearLayout(context) {
    private val palette = Theme.palette(context)
    private var muted = false
    private var speaker = true
    private var assistantName = "书祺"
    var expanded = false
        private set
    private var lastExpandedError: String? = null
    private var renderedMessages = emptyList<RenderedMessage>()
    private var previewMessage: RenderedMessage? = null
    private var stickToBottom = true
    private var recentMessages = emptyList<CallMessage>()
    private val dot = GradientDrawable().apply { shape = GradientDrawable.OVAL }
    private var lastDotColor: Int? = null
    private var lastControls: Pair<Boolean, Boolean>? = null
    var availableHeight = Int.MAX_VALUE
        set(value) {
            if (field == value) return
            field = value
            requestLayout()
        }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val limit = if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED)
            availableHeight else minOf(MeasureSpec.getSize(heightMeasureSpec), availableHeight)
        super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(limit, MeasureSpec.AT_MOST))
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (oldh > 0 && h != oldh) onResize()
    }

    private val title = Theme.panelTitle(context, assistantName, palette)
    private val phaseLabel = TextView(context).apply {
        text = "正在连接…"
        Theme.text(this, Theme.overlayText, palette.textSecondary, maxLines = 2)
        ellipsize = android.text.TextUtils.TruncateAt.END
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val errorBanner = TextView(context).apply {
        Theme.text(this, Theme.overlayText, palette.error, maxLines = 3)
        setPadding(dp(Theme.spaceSm), dp(Theme.spaceXs), dp(Theme.spaceSm), dp(Theme.spaceXs))
        background = Theme.surface(context, palette.errorSoft, Theme.radiusSm)
        visibility = GONE
    }
    private val messageTimeline = LinearLayout(context).apply { orientation = VERTICAL }
    private val messageScroll = object : ScrollView(context) {
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val maxHeight = dp(220)
            val available = if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED) {
                maxHeight
            } else minOf(maxHeight, MeasureSpec.getSize(heightMeasureSpec))
            super.onMeasure(
                widthMeasureSpec,
                MeasureSpec.makeMeasureSpec(available, MeasureSpec.AT_MOST),
            )
        }
    }.apply {
        isFillViewport = false
        isVerticalScrollBarEnabled = false
        overScrollMode = View.OVER_SCROLL_IF_CONTENT_SCROLLS
        addView(messageTimeline, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        visibility = GONE
        setOnScrollChangeListener { view, _, _, _, _ ->
            stickToBottom = !view.canScrollVertically(1)
        }
    }
    private val preview = LinearLayout(context).apply { orientation = VERTICAL }
    private val expand = AssistantOverlayAction(context, palette, "展开", tint = palette.primary) {
        showHistory(!expanded)
    }.apply {
        contentDescription = "展开通话记录"
        visibility = GONE
    }
    private val stopReply = Theme.panelIcon(context, R.drawable.assistant_stop,
        "停止朗读", palette, palette.primarySoft, onStopReply).apply { visibility = GONE }
    private val mute = AssistantOverlayAction(context, palette, "静音", R.drawable.assistant_mic) {
        onMute(!muted)
    }
    private val speakerToggle = AssistantOverlayAction(context, palette, "免提", R.drawable.assistant_speaker) {
        onSpeaker(!speaker)
    }
    private val hangUp = AssistantOverlayAction(context, palette, "挂断", R.drawable.assistant_call_end,
        palette.error, palette.errorSoft, onHangUp)

    init {
        orientation = VERTICAL
        Theme.styleOverlayPanel(this, palette)
        val status = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPaddingRelative(dp(Theme.overlayPanelInset), 0, 0, 0)
            val dotSize = dp(Theme.overlayPanelInset)
            dot.setColor(palette.primary)
            addView(View(context).apply { background = dot }, LayoutParams(dotSize, dotSize).apply {
                marginEnd = dp(Theme.spaceXs)
            })
            addView(phaseLabel, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        }
        // 标题和实时状态共用一个页头，未发生对话时不占用消息区。
        val header = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(LinearLayout(context).apply {
                orientation = VERTICAL
                setPadding(0, dp(Theme.spaceXs), 0, dp(Theme.spaceXs))
                addView(title)
                addView(status)
            }, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            addView(stopReply)
            addView(expand, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            addView(Theme.minimizeButton(context, "收起通话，保持通话", palette, onDismiss))
        }
        addView(header, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(errorBanner, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(preview, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 1f))
        addView(messageScroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 1f))
        addView(LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            for (button in listOf(mute, speakerToggle, hangUp)) {
                addView(button, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            }
        }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        renderPreview(null)
    }

    fun render(state: Map<*, *>, actionError: String? = null) {
        val phase = (state["phase"] as? String)?.lowercase() ?: "idle"
        val error = actionError ?: (state["error"] as? String)?.takeIf(String::isNotBlank)
        val assistantRunning = state["assistantRunning"] == true
        val canBargeIn = state["canBargeIn"] == true
        muted = state["muted"] == true
        speaker = state["speaker"] != false
        assistantName = (state["assistantName"] as? String)?.trim()?.takeIf(String::isNotEmpty) ?: "书祺"
        title.updateText(assistantName)
        title.contentDescription = "$assistantName，语音通话"

        val phaseText = when {
            error != null && phase in setOf("idle", "error", "failed") -> "通话遇到问题"
            phase == "speaking" -> "正在朗读"
            muted && phase == "listening" -> "麦克风已静音"
            phase == "starting" -> "正在连接…"
            phase == "listening" -> "正在聆听"
            phase == "transcribing" -> "正在识别你的话…"
            phase == "thinking" -> "助手正在思考…"
            phase == "ended" || phase == "idle" -> "通话已结束"
            phase == "error" || phase == "failed" -> "通话遇到问题"
            else -> "正在连接…"
        }
        val detail = when {
            error != null || phase in setOf("ended", "idle", "error", "failed") -> ""
            phase == "speaking" && muted -> ""
            assistantRunning && muted -> "规划任务仍在处理"
            phase == "speaking" && !canBargeIn -> "停止朗读后可以说话"
            assistantRunning && phase == "speaking" -> "可以随时插话"
            assistantRunning -> "可继续说话"
            muted -> "取消静音后继续对话"
            phase == "listening" -> "说完自动发送"
            phase == "transcribing" -> "识别完成后会自动发送"
            phase == "speaking" -> "可随时插话"
            else -> ""
        }
        phaseLabel.updateText(if (detail.isEmpty()) phaseText else "$phaseText · $detail")
        val dotColor = when {
            error != null || phase == "error" || phase == "failed" -> palette.error
            muted -> palette.textSecondary
            phase == "transcribing" -> palette.warning
            else -> palette.primary
        }
        if (lastDotColor != dotColor) {
            dot.setColor(dotColor)
            lastDotColor = dotColor
        }
        stopReply.visibility = if (phase == "speaking") VISIBLE else GONE
        errorBanner.updateText(error.orEmpty())
        errorBanner.visibility = if (error == null) GONE else VISIBLE
        if (error != null && error != lastExpandedError) {
            lastExpandedError = error
            showHistory(true)
        } else if (error == null) {
            lastExpandedError = null
        }

        if (lastControls != (muted to speaker)) {
            lastControls = muted to speaker
            updateControl(mute, muted, if (muted) "已静音" else "静音",
                if (muted) "取消静音" else "静音", if (muted) R.drawable.assistant_mic_off else R.drawable.assistant_mic)
            updateControl(speakerToggle, speaker, if (speaker) "免提" else "听筒",
                if (speaker) "切换到听筒" else "切换到免提",
                if (speaker) R.drawable.assistant_speaker else R.drawable.assistant_earpiece)
        }
        val controllable = isOngoingCall(phase)
        mute.isEnabled = controllable
        speakerToggle.isEnabled = controllable

        val rawMessages = state["messages"] as? List<*> ?: emptyList<Any>()
        renderMessages(rawMessages)
    }

    private fun renderMessages(raw: List<*>) {
        val messages = raw.mapNotNull { item ->
            val data = item as? Map<*, *> ?: return@mapNotNull null
            val id = data["id"] as? String ?: return@mapNotNull null
            val text = (data["text"] as? String)?.takeIf(String::isNotBlank) ?: return@mapNotNull null
            val speaker = when (data["speaker"] as? String) {
                "user" -> Speaker.User
                "assistant" -> Speaker.Assistant
                else -> return@mapNotNull null
            }
            CallMessage(id, speaker, text, data["streaming"] == true)
        }.takeLast(40)
        recentMessages = messages
        expand.visibility = if (messages.isEmpty()) GONE else VISIBLE
        if (!expanded) {
            renderPreview(messages.lastOrNull())
            return
        }
        renderTimeline(messages)
    }

    private fun renderTimeline(messages: List<CallMessage>) {
        val keepAtBottom = stickToBottom || !messageScroll.canScrollVertically(1)
        val previous = renderedMessages.associateBy { it.id to it.speaker }
        renderedMessages = messages.mapIndexed { index, message ->
            val item = previous[message.id to message.speaker]
                ?: createMessage(message, compact = false)
            updateMessage(item, message)
            if (messageTimeline.getChildAt(index) !== item.row) {
                if (item.row.parent != null) messageTimeline.removeView(item.row)
                messageTimeline.addView(item.row, index)
            }
            item
        }
        if (messageTimeline.childCount > messages.size) {
            messageTimeline.removeViews(messages.size, messageTimeline.childCount - messages.size)
        }
        if (expanded && messages.isNotEmpty() && keepAtBottom) {
            messageScroll.post { messageScroll.fullScroll(FOCUS_DOWN) }
        }
    }

    private fun renderPreview(message: CallMessage?) {
        preview.visibility = if (message == null) GONE else VISIBLE
        if (message == null) {
            if (previewMessage != null) preview.removeAllViews()
            previewMessage = null
            return
        }
        if (previewMessage?.id != message.id || preview.childCount == 0) {
            preview.removeAllViews()
            previewMessage = createMessage(message, compact = true)
            preview.addView(previewMessage!!.row)
        } else {
            updateMessage(previewMessage!!, message)
        }
    }

    private fun createMessage(message: CallMessage, compact: Boolean): RenderedMessage {
        val user = message.speaker == Speaker.User
        val role = TextView(context).apply {
            includeFontPadding = false
            Theme.text(
                this,
                Theme.textCaption,
                if (user) palette.primary else palette.textSecondary,
                bold = true, maxLines = 1,
            )
        }
        val body = TextView(context).apply {
            includeFontPadding = false
            maxWidth = dp(228)
            ellipsize = if (compact) android.text.TextUtils.TruncateAt.END else null
            // 创建时 rendered.text 已等于正文，updateMessage 不会再赋值，必须在此写入初始文本。
            text = message.text
            Theme.text(this, Theme.overlayText, palette.textPrimary, maxLines = if (compact) 2 else Int.MAX_VALUE)
        }
        val bubble = LinearLayout(context).apply {
            orientation = VERTICAL
            setPadding(dp(Theme.spaceSm), dp(Theme.spaceXs),
                dp(Theme.spaceSm), dp(Theme.spaceXs))
            background = Theme.surface(
                context,
                if (user) palette.primarySoft else palette.surfaceMuted,
                Theme.radiusMd,
            )
            // 折叠时只展示最近一句，左右位置已标明发言方，避免再重复标题里的名字。
            if (!compact) addView(role, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            addView(body, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        val row = FrameLayout(context).apply {
            addView(bubble, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                if (user) Gravity.END else Gravity.START,
            ))
            setPadding(0, 0, 0, dp(Theme.spaceXs))
        }
        val rendered = RenderedMessage(message.id, message.speaker, message.text, message.streaming, row, role, body)
        updateMessage(rendered, message)
        return rendered
    }

    private fun updateMessage(rendered: RenderedMessage, message: CallMessage) {
        if (rendered.speaker != message.speaker) return
        val name = when {
            message.speaker == Speaker.User -> "你"
            message.streaming -> "$assistantName · 正在回复"
            else -> assistantName
        }
        rendered.role.updateText(name)
        if (rendered.role.parent == null) rendered.body.contentDescription = "$name，${message.text}"
        if (rendered.text != message.text) rendered.body.text = message.text
        rendered.id = message.id
        rendered.text = message.text
        rendered.streaming = message.streaming
    }

    fun showHistory(value: Boolean) {
        if (expanded == value) return
        expanded = value
        messageScroll.visibility = if (expanded) VISIBLE else GONE
        preview.visibility = if (expanded) GONE else VISIBLE
        expand.setLabel(if (expanded) "收起" else "展开",
            if (expanded) "收起通话记录" else "展开通话记录")
        if (expanded) renderTimeline(recentMessages) else renderPreview(recentMessages.lastOrNull())
        onResize()
        if (expanded && renderedMessages.isNotEmpty()) {
            stickToBottom = true
            messageScroll.post { messageScroll.fullScroll(FOCUS_DOWN) }
        }
    }

    private fun TextView.updateText(value: String) {
        if (text.toString() != value) text = value
    }

    private fun updateControl(control: AssistantOverlayAction, active: Boolean, value: String, action: String, icon: Int) {
        control.isSelected = active
        control.setLabel(value, action)
        control.setAppearance(icon,
            if (active) palette.primary else palette.textSecondary,
            if (active) palette.primarySoft else palette.cardSurface)
    }

    private fun dp(value: Int): Int = Theme.dp(context, value)

    private enum class Speaker { User, Assistant }

    private data class CallMessage(
        val id: String,
        val speaker: Speaker,
        val text: String,
        val streaming: Boolean,
    )

    private data class RenderedMessage(
        var id: String,
        val speaker: Speaker,
        var text: String,
        var streaming: Boolean,
        val row: View,
        val role: TextView,
        val body: TextView,
    )
}
