package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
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

    private val title = TextView(context).apply {
        text = "书祺 · 语音通话"
        includeFontPadding = false
        maxLines = 1
        ellipsize = android.text.TextUtils.TruncateAt.END
        AssistantNativeTheme.text(
            this,
            AssistantNativeTheme.textBody,
            palette.textPrimary,
            bold = true,
        )
    }
    private val phaseLabel = label("正在连接…", AssistantNativeTheme.textMetadata, palette.textPrimary, true)
    private val statusDetail = label("", AssistantNativeTheme.textCaption, palette.textSecondary)
    private val statusDot = View(context)
    private val errorBanner = TextView(context).apply {
        includeFontPadding = false
        maxLines = 3
        AssistantNativeTheme.text(this, AssistantNativeTheme.textMetadata, AssistantNativeTheme.error)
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
        minWidth = dp(48)
        minHeight = dp(AssistantNativeTheme.minTouchDp)
        AssistantNativeTheme.text(this, AssistantNativeTheme.textMetadata, palette.primary, bold = true)
        setOnClickListener { setExpanded(!expanded) }
    }
    private val dismiss = iconButton("收起通话窗", R.drawable.assistant_close, palette.textSecondary) {
        onDismiss()
    }
    private val mute = control("静音", R.drawable.assistant_mic, palette.primary, palette.primarySoft) {
        onMute(!muted)
    }
    private val speakerToggle = control("免提", R.drawable.assistant_speaker, palette.primary, palette.primarySoft) {
        onSpeaker(!speaker)
    }
    private val hangUp = control("挂断", R.drawable.assistant_call_end,
        AssistantNativeTheme.error, AssistantNativeTheme.errorSoft, onHangUp)
    private val stopReply = control("停止朗读", R.drawable.assistant_speaker,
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

        addView(View(context).apply { setBackgroundColor(palette.hairline) },
            LayoutParams(LayoutParams.MATCH_PARENT, dp(1)).apply {
                topMargin = dp(AssistantNativeTheme.spaceXs)
                bottomMargin = dp(AssistantNativeTheme.spaceXs)
            })

        val statusRow = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val dotSize = dp(8)
            statusDot.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(palette.primary)
            }
            addView(statusDot, LayoutParams(dotSize, dotSize).apply {
                marginEnd = dp(AssistantNativeTheme.spaceSm)
            })
            addView(LinearLayout(context).apply {
                orientation = VERTICAL
                gravity = Gravity.CENTER_VERTICAL
                addView(phaseLabel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
                addView(statusDetail, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
            }, LayoutParams(0, dp(40), 1f))
        }
        addView(statusRow, LayoutParams(LayoutParams.MATCH_PARENT, dp(40)))

        addView(errorBanner, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
        })
        addView(preview, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
        })
        addView(messageScroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
        })

        addView(stopReply, LayoutParams(LayoutParams.MATCH_PARENT, dp(AssistantNativeTheme.minTouchDp)))
        addView(LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(mute, LayoutParams(0, dp(AssistantNativeTheme.minTouchDp), 1f).apply {
                marginEnd = dp(AssistantNativeTheme.spaceXs)
            })
            addView(speakerToggle, LayoutParams(0, dp(AssistantNativeTheme.minTouchDp), 1f).apply {
                marginStart = dp(AssistantNativeTheme.spaceXs)
                marginEnd = dp(AssistantNativeTheme.spaceXs)
            })
            addView(hangUp, LayoutParams(0, dp(AssistantNativeTheme.minTouchDp), 1f).apply {
                marginStart = dp(AssistantNativeTheme.spaceXs)
            })
        }, LayoutParams(LayoutParams.MATCH_PARENT, dp(AssistantNativeTheme.minTouchDp)).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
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
        title.text = "$assistantName · 语音通话"

        val phaseText = when {
            error != null && phase in setOf("idle", "error", "failed") -> "通话遇到问题"
            muted -> "麦克风已静音"
            phase == "starting" -> "正在连接…"
            phase == "listening" -> "正在聆听"
            phase == "transcribing" -> "正在识别你的话…"
            phase == "thinking" -> "助手正在思考…"
            phase == "speaking" -> "正在朗读回答…"
            phase == "ended" || phase == "idle" -> "通话已结束"
            phase == "error" || phase == "failed" -> "通话遇到问题"
            else -> "正在连接…"
        }
        phaseLabel.text = phaseText
        statusDetail.text = when {
            assistantRunning && muted -> "规划任务仍在处理"
            phase == "speaking" && !canBargeIn -> "回声消除未确认 · 可停止朗读后说话"
            assistantRunning && phase == "speaking" -> "回答生成中 · 你可以随时插话"
            assistantRunning -> "助手处理中 · 你仍可继续说话"
            muted -> "取消静音后继续对话"
            phase == "listening" -> "说完会自动发送"
            phase == "transcribing" -> "识别完成后会自动发送"
            phase == "speaking" -> "检测到你插话时会停止朗读"
            phase == "starting" -> "正在准备麦克风与语音服务"
            else -> ""
        }
        val dotColor = when {
            error != null -> AssistantNativeTheme.error
            muted -> palette.textSecondary
            phase == "transcribing" -> AssistantNativeTheme.warning
            else -> palette.primary
        }
        statusDot.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(dotColor)
        }
        stopReply.visibility = if (phase == "speaking") VISIBLE else GONE
        errorBanner.text = error.orEmpty()
        errorBanner.visibility = if (error == null) GONE else VISIBLE
        if (error != null && error != lastExpandedError) {
            lastExpandedError = error
            setExpanded(true)
        } else if (error == null) {
            lastExpandedError = null
        }

        setControlLabel(mute, if (muted) "取消静音" else "静音")
        (mute.getChildAt(0) as? ImageView)?.setImageResource(
            if (muted) R.drawable.assistant_mic_off else R.drawable.assistant_mic,
        )
        setControlLabel(speakerToggle, if (speaker) "免提" else "听筒")
        (speakerToggle.getChildAt(0) as? ImageView)?.setImageResource(
            if (speaker) R.drawable.assistant_speaker else R.drawable.assistant_earpiece,
        )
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
        val keepAtBottom = stickToBottom || !messageScroll.canScrollVertically(1)
        val oldIds = renderedMessages.map { it.id }
        val newIds = messages.map { it.id }
        if (oldIds != newIds) {
            messageTimeline.removeAllViews()
            renderedMessages = messages.map { message ->
                val rendered = createMessage(message, compact = false)
                messageTimeline.addView(rendered.row)
                rendered
            }
        } else {
            messages.forEachIndexed { index, message -> updateMessage(renderedMessages[index], message) }
        }
        renderPreview(messages.lastOrNull())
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
            maxLines = 1
            AssistantNativeTheme.text(
                this,
                AssistantNativeTheme.textCaption,
                if (user) palette.primary else palette.textSecondary,
                bold = true,
            )
        }
        val body = TextView(context).apply {
            includeFontPadding = false
            maxWidth = dp(228)
            maxLines = if (compact) 2 else Int.MAX_VALUE
            ellipsize = if (compact) android.text.TextUtils.TruncateAt.END else null
            // 创建时 rendered.text 已等于正文，updateMessage 不会再赋值，必须在此写入初始文本。
            text = message.text
            AssistantNativeTheme.text(this, AssistantNativeTheme.textBody, palette.textPrimary)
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
        rendered.role.text = when {
            message.speaker == Speaker.User -> "你"
            message.streaming -> "$assistantName · 正在回复"
            else -> assistantName
        }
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
        orientation = HORIZONTAL
        gravity = Gravity.CENTER
        minimumWidth = dp(AssistantNativeTheme.minTouchDp)
        minimumHeight = dp(AssistantNativeTheme.minTouchDp)
        contentDescription = title
        isClickable = true
        isFocusable = true
        background = InsetDrawable(
            AssistantNativeTheme.clickableSurface(context, fill, AssistantNativeTheme.radiusMd),
            dp(1), dp(6), dp(1), dp(6),
        )
        setPadding(dp(AssistantNativeTheme.spaceXs), 0, dp(AssistantNativeTheme.spaceXs), 0)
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
            marginStart = dp(AssistantNativeTheme.spaceXs)
        })
        setOnClickListener { if (isEnabled) action() }
    }

    private fun setControlLabel(control: LinearLayout, value: String) {
        control.contentDescription = value
        (control.getChildAt(1) as? TextView)?.text = value
    }

    private fun label(value: String, size: Float, color: Int, bold: Boolean = false) =
        TextView(context).apply {
            text = value
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            AssistantNativeTheme.text(this, size, color, bold)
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
