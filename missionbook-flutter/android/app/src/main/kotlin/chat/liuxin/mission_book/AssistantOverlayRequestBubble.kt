package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.InsetDrawable
import android.text.InputFilter
import android.text.InputType
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * 悬浮球旁的统一请求气泡：只呈现宿主下发的结构化请求，快捷回答、补充输入与打开
 * 都通过同一请求身份回传，不直接修改任务或白名单。
 */
internal class AssistantOverlayRequestBubble(
    context: Context,
    request: Map<*, *>,
    private val assistantName: String,
    private val onOpen: () -> Unit,
    private val onDismiss: () -> Unit,
    private val onAct: (action: String, actionId: String?, optionId: String?, text: String?) -> Unit,
    private val enableIme: () -> Unit,
) : LinearLayout(context) {
    private val actions = AssistantOverlayPendingRules.bubbleActions(request)
    private val inputs = mutableMapOf<View, Boolean>()
    private val status = textView("", AssistantNativeTheme.textCaption, AssistantNativeTheme.textSecondary).apply {
        visibility = GONE
    }
    private var busy = false
    private var heightLimit = Int.MAX_VALUE

    // WindowManager 会在初次定位之后用 WRAP_CONTENT 重新测量，始终服从悬浮球旁的可用空间。
    fun setHeightLimit(pixels: Int) {
        if (heightLimit == pixels) return
        heightLimit = pixels
        requestLayout()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val limit = if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED) {
            heightLimit
        } else minOf(heightLimit, MeasureSpec.getSize(heightMeasureSpec))
        super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(limit, MeasureSpec.AT_MOST))
    }

    init {
        orientation = VERTICAL
        setPadding(dp(AssistantNativeTheme.spaceMd), 0,
            dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceSm))
        background = AssistantNativeTheme.surface(
            context, AssistantNativeTheme.cardSurface,
            AssistantNativeTheme.radiusLg, AssistantNativeTheme.hairline, 1f,
        )
        elevation = dp(6).toFloat()
        addView(header(AssistantOverlayPendingRules.kindLabel(request["kind"] as? String)), LayoutParams(-1, -2))
        val body = LinearLayout(context).apply { orientation = VERTICAL }
        addView(ScrollView(context).apply { addView(body) }, LayoutParams(-1, -2, 1f))
        val summary = (request["summary"] as? String).orEmpty().trim().ifBlank { "助手有新消息" }
        body.addView(textView(summary, AssistantNativeTheme.textBody, AssistantNativeTheme.textPrimary).apply {
            setLineSpacing(0f, 1.15f)
            setTypeface(null, Typeface.BOLD)
            setOnClickListener { if (!busy) onOpen() }
        }, LayoutParams(-1, -2))
        val reason = (request["blockingReason"] as? String).orEmpty().trim()
        if (reason.isNotEmpty()) {
            body.addView(textView(reason, AssistantNativeTheme.textMetadata, AssistantNativeTheme.textSecondary),
                LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceXs) })
        }

        val quick = actions.filter { it["takesText"] != true }
        val choices = AssistantRequestActions(context)
        for (spec in quick) {
            val action = spec["action"] as? String ?: continue
            val enabled = spec["enabled"] != false
            val needsUi = spec["requiresUi"] == true || action == "openReview"
            val button = actionButton((spec["label"] as? String) ?: "回答", action, enabled) {
                if (needsUi) {
                    if (!busy) onOpen()
                } else {
                    submit(spec, text = null)
                }
            }
            choices.addView(button)
        }
        if (quick.none { it["requiresUi"] == true || it["action"] == "openReview" }) {
            choices.addView(actionButton("打开", "openReview") { if (!busy) onOpen() })
        }
        body.addView(choices, LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceXs) })

        val textSpec = actions.firstOrNull {
            it["takesText"] == true && it["requiresUi"] != true && it["enabled"] != false
        }
        if (textSpec != null) {
            val input = EditText(context).apply {
                hint = "补充情况…"
                textSize = AssistantNativeTheme.textMetadata
                minHeight = dp(AssistantNativeTheme.minTouchDp)
                includeFontPadding = false
                maxLines = 3
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
                imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
                filters = arrayOf(InputFilter.LengthFilter(1000))
                val inset = dp(AssistantNativeTheme.spaceXs)
                background = InsetDrawable(AssistantNativeTheme.inputSurface(context), 0, inset, 0, inset)
                setPadding(dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceSm),
                    dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceSm))
                setTextColor(AssistantNativeTheme.textPrimary)
                setHintTextColor(AssistantNativeTheme.textSecondary)
                setOnTouchListener { _, event ->
                    if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                        enableIme()
                        post {
                            requestFocus()
                            context.getSystemService(InputMethodManager::class.java)
                                ?.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
                        }
                    }
                    false
                }
                setOnEditorActionListener { _, actionId, _ ->
                    if (actionId == EditorInfo.IME_ACTION_SEND) {
                        submit(textSpec, text = text.toString().trim())
                        true
                    } else false
                }
            }
            val send = actionButton("发送", "answer") {
                submit(textSpec, text = input.text.toString().trim())
            }.apply { contentDescription = "发送补充情况" }
            val row = LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(input, LayoutParams(0, -2, 1f))
                addView(send, LayoutParams(-2, -2).apply { marginStart = dp(AssistantNativeTheme.spaceSm) })
            }
            inputs[input] = true
            body.addView(row, LayoutParams(-1, -2))
        }

        status.maxLines = 2
        status.ellipsize = TextUtils.TruncateAt.END
        addView(status, LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceXs) })
    }

    private fun header(kind: String): View = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        addView(android.widget.ImageView(context).apply {
            setImageResource(R.drawable.assistant_book)
            imageTintList = ColorStateList.valueOf(AssistantNativeTheme.primary)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(dp(AssistantNativeTheme.overlayIcon), dp(AssistantNativeTheme.overlayIcon)))
        addView(textView(assistantName, AssistantNativeTheme.textBody, AssistantNativeTheme.textPrimary).apply {
            setTypeface(null, Typeface.BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(AssistantNativeTheme.spaceXs), 0, 0, 0)
        }, LayoutParams(0, -2, 1f))
        addView(textView(kind, AssistantNativeTheme.textCaption, AssistantNativeTheme.primary).apply {
            background = AssistantNativeTheme.surface(context, AssistantNativeTheme.primarySoft, AssistantNativeTheme.radiusXxl)
            setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
                dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
        }, LayoutParams(-2, -2))
        addView(android.widget.ImageButton(context).apply {
            setImageResource(R.drawable.assistant_close)
            imageTintList = ColorStateList.valueOf(AssistantNativeTheme.textSecondary)
            contentDescription = "收起提醒"
            AssistantNativeTheme.styleOverlayIcon(this, AssistantNativeTheme.cardSurface)
            setOnClickListener { if (!busy) onDismiss() }
        }, LayoutParams(dp(AssistantNativeTheme.minTouchDp), dp(AssistantNativeTheme.minTouchDp)))
    }

    private fun actionButton(label: String, action: String, enabled: Boolean = true, onClick: () -> Unit): TextView =
        TextView(context).apply {
            text = label
            AssistantNativeTheme.styleAction(this, action, enabled)
            isFocusable = enabled
            contentDescription = label
            setOnClickListener { if (enabled && !busy) onClick() }
        }.also { inputs[it] = enabled }

    private fun textView(text: String, size: Float, color: Int): TextView =
        TextView(context).apply {
            this.text = text
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, size)
            setTextColor(color)
            includeFontPadding = false
        }

    private fun submit(spec: Map<*, *>, text: String?) {
        if (busy || spec["enabled"] == false) return
        val action = spec["action"] as? String ?: return
        val optionId = spec["optionId"] as? String
        val actionId = (spec["actionId"] as? String)
            ?: if (optionId != null) "$action:$optionId" else action
        if (spec["takesText"] == true && text.isNullOrBlank()) {
            showError("请先输入补充情况")
            return
        }
        setBusy(true, "提交中…")
        onAct(action, actionId, optionId, text?.takeIf { spec["takesText"] == true })
    }

    fun setBusy(value: Boolean, message: String? = null) {
        busy = value
        inputs.forEach { (view, enabled) ->
            view.isEnabled = enabled && !value
            view.alpha = if (value) .5f else 1f
        }
        if (message != null) {
            status.text = message
            status.setTextColor(AssistantNativeTheme.textSecondary)
            status.visibility = VISIBLE
        } else {
            status.visibility = GONE
        }
    }

    fun showError(message: String) {
        setBusy(false)
        status.text = message
        status.setTextColor(AssistantNativeTheme.error)
        status.visibility = VISIBLE
    }


    private fun dp(value: Int): Int = AssistantNativeTheme.dp(context, value)
}

/** 气泡与聊天卡片共用；按文字的实际测量宽度换行，长选项可独占一行并折行。 */
internal class AssistantRequestActions(context: Context) : ViewGroup(context) {
    private val gap = AssistantNativeTheme.dp(context, AssistantNativeTheme.spaceXs)

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val widthSpec = MeasureSpec.makeMeasureSpec(width, MeasureSpec.AT_MOST)
        val heightSpec = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        for (index in 0 until childCount) {
            val child = getChildAt(index)
            child.measure(widthSpec, heightSpec)
        }
        setMeasuredDimension(width, resolveSize(rows(width, layout = false), heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        rows(right - left, layout = true)
    }

    private fun rows(width: Int, layout: Boolean): Int {
        var x = 0
        var y = 0
        var rowHeight = 0
        for (index in 0 until childCount) {
            val child = getChildAt(index)
            if (x > 0 && x + child.measuredWidth > width) {
                y += rowHeight
                x = 0
                rowHeight = 0
            }
            if (layout) {
                val start = if (layoutDirection == LAYOUT_DIRECTION_RTL) width - x - child.measuredWidth else x
                child.layout(start, y, start + child.measuredWidth, y + child.measuredHeight)
            }
            x += child.measuredWidth + gap
            rowHeight = maxOf(rowHeight, child.measuredHeight)
        }
        return y + rowHeight
    }
}
