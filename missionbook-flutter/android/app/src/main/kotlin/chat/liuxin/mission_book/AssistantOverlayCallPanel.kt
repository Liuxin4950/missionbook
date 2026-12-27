package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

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
    private val palette = AssistantNativeTheme.callPalette(context)
    private var muted = false
    private var speaker = true
    private var assistantName = "书祺"
    private var expanded = false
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


    private val title = TextView(context).apply {
        text = "书祺 · 语音通话"
        includeFontPadding = false
        maxLines = 1
        ellipsize = android.text.TextUtils.TruncateAt.END
        AssistantNativeTheme.text(
            this,
            AssistantNativeTheme.textBody,
            palette.textPrimary,
            bold = true, maxLines = 1,
        )
    }
    private val phaseLabel = label("正在连接…", AssistantNativeTheme.textBody, palette.textPrimary, true).apply {
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val statusDetail = label("", AssistantNativeTheme.textMetadata, palette.textSecondary).apply { maxLines = 2 }
    private val statusDot = View(context)
    private val errorBanner = TextView(context).apply {
        includeFontPadding = false
        maxLines = 3
        AssistantNativeTheme.text(this, AssistantNativeTheme.textMetadata, AssistantNativeTheme.error, maxLines = 3)
        setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
            dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
        background = AssistantNativeTheme.surface(
            context,
            AssistantNativeTheme.errorSoft,
            AssistantNativeTheme.radiusSm,
        )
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
    private val expand = TextView(context).apply {
        gravity = Gravity.CENTER
        text = "展开"
        contentDescription = "展开通话记录"
        minWidth = dp(AssistantNativeTheme.minTouchDp)
        minHeight = dp(AssistantNativeTheme.minTouchDp)
        AssistantNativeTheme.text(this, AssistantNativeTheme.textMetadata, palette.primary, bold = true)
        setOnClickListener { setExpanded(!expanded) }
    }
    private val dismiss = iconButton("最小化通话窗，保持通话", R.drawable.assistant_minimize, palette.textSecondary) {
        onDismiss()
    }
    private val mute = control("静音", R.drawable.assistant_mic, palette.primary, palette.primarySoft) {
        onMute(!muted)
    }
    private val speakerToggle = control("免提", R.drawable.assistant_speaker, palette.primary, palette.primarySoft) {
        onSpeaker(!speaker)
    }
    private val hangUp = control("挂断", R.drawable.assistant_call_end,
        AssistantNativeTheme.onPrimary, AssistantNativeTheme.error, onHangUp)
    private val stopReply = control("停止朗读", R.drawable.assistant_stop,
        palette.primary, palette.primarySoft, onStopReply).apply { visibility = GONE }

    init {
        orientation = VERTICAL
        val inset = dp(AssistantNativeTheme.spaceSm)
        setPadding(inset, dp(AssistantNativeTheme.spaceXs), inset, inset)
        background = AssistantNativeTheme.surface(
            context,
            palette.cardSurface,
            AssistantNativeTheme.radiusLg,
            palette.hairline,
            1f,
        )
        elevation = dp(4).toFloat()

        val header = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(title, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            addView(expand, LayoutParams(LayoutParams.WRAP_CONTENT, dp(AssistantNativeTheme.minTouchDp)))
            addView(dismiss, LayoutParams(dp(AssistantNativeTheme.minTouchDp), dp(AssistantNativeTheme.minTouchDp)))
        }
        addView(header, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        val statusRow = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(AssistantNativeTheme.minTouchDp)
            setPadding(inset, dp(AssistantNativeTheme.spaceXs), inset, dp(AssistantNativeTheme.spaceXs))
            background = AssistantNativeTheme.surface(context, palette.surfaceMuted, AssistantNativeTheme.radiusMd)
            val dotSize = dp(AssistantNativeTheme.spaceSm)
            dot.setColor(palette.primary)
            statusDot.background = dot
            addView(statusDot, LayoutParams(dotSize, dotSize).apply {
                marginEnd = dp(AssistantNativeTheme.spaceSm)
            })
            addView(LinearLayout(context).apply {
                orientation = VERTICAL
                gravity = Gravity.CENTER_VERTICAL
                addView(phaseLabel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
                addView(statusDetail, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
            }, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            addView(stopReply, LayoutParams(LayoutParams.WRAP_CONTENT, dp(AssistantNativeTheme.minTouchDp)))
        }
        addView(statusRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        addView(errorBanner, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
        })
        addView(preview, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 1f).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
        })
        addView(messageScroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 1f).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
        })

        val controls = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            val gap = dp(AssistantNativeTheme.spaceXs)
            for (button in listOf(mute, speakerToggle, hangUp)) {
                addView(button, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                    if (button != mute) marginStart = gap
                    if (button != hangUp) marginEnd = gap
                })
            }
        }
        addView(controls, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(AssistantNativeTheme.spaceSm)
        })
        renderPreview(null)
    }

    fun render(state: Map<*, *>) {
        val phase = (state["phase"] as? String)?.lowercase() ?: "idle"
        val error = (state["error"] as? String)?.takeIf(String::isNotBlank)
        val assistantRunning = state["assistantRunning"] == true
        val canBargeIn = state["canBargeIn"] == true
        muted = state["muted"] == true
        speaker = state["speaker"] != false
        assistantName = (state["assistantName"] as? String)?.trim()?.takeIf(String::isNotEmpty) ?: "书祺"
        title.updateText("$assistantName · 语音通话")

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
        phaseLabel.updateText(phaseText)
        val detail = when {
            phase == "speaking" && muted -> "麦克风已静音"
            assistantRunning && muted -> "规划任务仍在处理"
            phase == "speaking" && !canBargeIn -> "停止朗读后可以说话"
            assistantRunning && phase == "speaking" -> "可以随时插话"
            assistantRunning -> "助手处理中 · 你仍可继续说话"
            muted -> "取消静音后继续对话"
            phase == "listening" -> "说完会自动发送"
            phase == "transcribing" -> "识别完成后会自动发送"
            phase == "speaking" -> "检测到你插话时会停止朗读"
            phase == "starting" -> "正在准备麦克风与语音服务"
            else -> ""
        }
        statusDetail.updateText(detail)
        statusDetail.visibility = if (detail.isEmpty()) GONE else VISIBLE
        val dotColor = when {
            error != null -> AssistantNativeTheme.error
            muted -> palette.textSecondary
            phase == "transcribing" -> AssistantNativeTheme.warning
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
            setExpanded(true)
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
        val controllable = phase !in setOf("idle", "ended", "error", "failed")
        mute.isEnabled = controllable
        mute.alpha = if (mute.isEnabled) 1f else .55f
        speakerToggle.isEnabled = controllable
        speakerToggle.alpha = if (speakerToggle.isEnabled) 1f else .55f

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
        if (message == null) {
            if (previewMessage != null || preview.childCount == 0) {
                preview.removeAllViews()
                preview.addView(TextView(context).apply {
                    text = "说完一句后会自动发送，对话会显示在这里"
                    includeFontPadding = false
                    maxLines = 2
                    AssistantNativeTheme.text(this, AssistantNativeTheme.textCaption, palette.textSecondary)
                    setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceSm),
                        dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceSm))
                    background = AssistantNativeTheme.surface(context, palette.surfaceMuted,
                        AssistantNativeTheme.radiusMd)
                }, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
                previewMessage = null
            }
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
            AssistantNativeTheme.text(
                this,
                AssistantNativeTheme.textCaption,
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
            AssistantNativeTheme.text(this, AssistantNativeTheme.textBody, palette.textPrimary, maxLines = if (compact) 2 else Int.MAX_VALUE)
            setLineSpacing(dp(AssistantNativeTheme.spaceXs).toFloat(), 1f)
        }
        val bubble = LinearLayout(context).apply {
            orientation = VERTICAL
            setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
                dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
            background = AssistantNativeTheme.surface(
                context,
                if (user) palette.primarySoft else palette.surfaceMuted,
                AssistantNativeTheme.radiusMd,
            )
            addView(role, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            addView(body, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        val row = FrameLayout(context).apply {
            addView(bubble, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                if (user) Gravity.END else Gravity.START,
            ))
            setPadding(0, 0, 0, dp(AssistantNativeTheme.spaceXs))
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
        if (rendered.text != message.text) rendered.body.text = message.text
        rendered.id = message.id
        rendered.text = message.text
        rendered.streaming = message.streaming
    }

    private fun setExpanded(value: Boolean) {
        if (expanded == value) return
        expanded = value
        messageScroll.visibility = if (expanded) VISIBLE else GONE
        preview.visibility = if (expanded) GONE else VISIBLE
        expand.text = if (expanded) "折叠" else "展开"
        expand.contentDescription = if (expanded) "折叠通话记录" else "展开通话记录"
        if (expanded) renderTimeline(recentMessages) else renderPreview(recentMessages.lastOrNull())
        onResize()
        if (expanded && renderedMessages.isNotEmpty()) {
            stickToBottom = true
            messageScroll.post { messageScroll.fullScroll(FOCUS_DOWN) }
        }
    }

    private fun iconButton(description: String, icon: Int, tint: Int, action: () -> Unit) =
        ImageView(context).apply {
            contentDescription = description
            setImageResource(icon)
            imageTintList = ColorStateList.valueOf(tint)
            AssistantNativeTheme.styleOverlayIcon(this, palette.cardSurface)
            isClickable = true
            isFocusable = true
            setOnClickListener { action() }
        }

    private fun control(
        title: String,
        icon: Int,
        tint: Int,
        fill: Int,
        action: () -> Unit,
    ) = LinearLayout(context).apply {
        val inline = icon == R.drawable.assistant_stop
        orientation = if (inline) HORIZONTAL else VERTICAL
        gravity = Gravity.CENTER
        minimumWidth = dp(AssistantNativeTheme.minTouchDp)
        minimumHeight = dp(AssistantNativeTheme.minTouchDp)
        contentDescription = title
        isClickable = true
        isFocusable = true
        background = AssistantNativeTheme.clickableSurface(context, fill, AssistantNativeTheme.radiusMd)
        val inset = dp(AssistantNativeTheme.spaceSm)
        setPadding(if (inline) inset else 0, inset, if (inline) inset else 0, inset)
        val glyph = ImageView(context).apply {
            setImageResource(icon)
            imageTintList = ColorStateList.valueOf(tint)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        addView(glyph, LayoutParams(dp(AssistantNativeTheme.overlayIcon), dp(AssistantNativeTheme.overlayIcon)))
        addView(TextView(context).apply {
            text = title
            includeFontPadding = false
            AssistantNativeTheme.text(this, AssistantNativeTheme.textMetadata, tint, bold = true)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            if (inline) marginStart = dp(AssistantNativeTheme.spaceXs) else topMargin = dp(AssistantNativeTheme.spaceXs)
        })
        setOnClickListener { if (isEnabled) action() }
    }

    private fun TextView.updateText(value: String) {
        if (text.toString() != value) text = value
    }

    private fun updateControl(control: LinearLayout, active: Boolean, value: String, action: String, icon: Int) {
        control.contentDescription = action
        control.isSelected = active
        val color = if (active) palette.primary else palette.textSecondary
        control.background = AssistantNativeTheme.clickableSurface(context,
            if (active) palette.primarySoft else palette.surfaceMuted, AssistantNativeTheme.radiusMd)
        (control.getChildAt(0) as ImageView).apply {
            setImageResource(icon)
            imageTintList = ColorStateList.valueOf(color)
        }
        (control.getChildAt(1) as TextView).apply {
            updateText(value)
            setTextColor(color)
        }
    }

    private fun label(value: String, size: Float, color: Int, bold: Boolean = false) =
        TextView(context).apply {
            text = value
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            AssistantNativeTheme.text(this, size, color, bold, maxLines = 1)
        }

    private fun dp(value: Int): Int = AssistantNativeTheme.dp(context, value)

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
