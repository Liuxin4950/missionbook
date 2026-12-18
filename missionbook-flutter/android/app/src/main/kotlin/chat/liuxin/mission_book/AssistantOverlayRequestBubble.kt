package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.RippleDrawable
import android.text.InputFilter
import android.text.InputType
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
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
    private val actions = (request["actions"] as? List<*>)
        ?.filterIsInstance<Map<*, *>>()
        ?.filter { it["enabled"] != false }
        .orEmpty()
    private val inputs = mutableListOf<View>()
    private val status = textView("", AssistantNativeTheme.textCaption, AssistantNativeTheme.textSecondary).apply {
        visibility = GONE
    }
    private var busy = false

    init {
        orientation = VERTICAL
        setPadding(dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceSm),
            dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceMd))
        background = AssistantNativeTheme.surface(
            context, AssistantNativeTheme.cardSurface,
            AssistantNativeTheme.radiusLg, AssistantNativeTheme.hairline, 1f,
        )
        elevation = dp(6).toFloat()
        contentDescription = "助手提问"
        addView(header(), LayoutParams(-1, -2))
        val summary = (request["summary"] as? String).orEmpty().trim().ifBlank { "助手有新消息" }
        addView(textView(summary, AssistantNativeTheme.textBody, AssistantNativeTheme.textPrimary).apply {
            maxLines = 5
            ellipsize = TextUtils.TruncateAt.END
            setLineSpacing(0f, 1.15f)
            setOnClickListener { if (!busy) onOpen() }
        }, LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceXs) })

        val quick = actions.filter {
            it["takesText"] != true && it["requiresUi"] != true &&
                it["action"] != "dismiss" && it["action"] != "openReview"
        }.take(2)
        if (quick.isNotEmpty()) {
            val row = LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            quick.forEachIndexed { index, spec ->
                val button = actionButton(
                    (spec["label"] as? String) ?: "回答",
                    primary = index == 0,
                ) {
                    submit(spec, text = null)
                }
                row.addView(button, LayoutParams(0, -2, 1f).apply {
                    marginEnd = if (index < quick.lastIndex) dp(AssistantNativeTheme.spaceSm) else 0
                })
            }
            addView(row, LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceMd) })
        }

        val textSpec = actions.firstOrNull { it["takesText"] == true }
        if (textSpec != null) {
            val input = EditText(context).apply {
                hint = "补充情况…"
                textSize = AssistantNativeTheme.textMetadata
                minHeight = dp(40)
                maxLines = 3
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
                imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
                filters = arrayOf(InputFilter.LengthFilter(1000))
                setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
                    dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
                setTextColor(AssistantNativeTheme.textPrimary)
                setHintTextColor(AssistantNativeTheme.textSecondary)
                background = AssistantNativeTheme.surface(
                    context, AssistantNativeTheme.surfaceMuted, AssistantNativeTheme.radiusMd,
                )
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
            val send = TextView(context).apply {
                text = "发送"
                setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textMetadata)
                setTextColor(primaryColors())
                gravity = Gravity.CENTER
                minWidth = dp(52)
                minHeight = dp(40)
                isFocusable = true
                contentDescription = "发送补充情况"
                background = RippleDrawable(
                    ColorStateList.valueOf(AssistantNativeTheme.ripple),
                    AssistantNativeTheme.surface(context, AssistantNativeTheme.primarySoft, AssistantNativeTheme.radiusMd),
                    null,
                )
                setOnClickListener { submit(textSpec, text = input.text.toString().trim()) }
            }
            val row = LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(input, LayoutParams(0, -2, 1f))
                addView(send, LayoutParams(-2, -2).apply { marginStart = dp(AssistantNativeTheme.spaceSm) })
            }
            inputs.add(input)
            inputs.add(send)
            addView(row, LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceSm) })
        }

        val footer = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val dismiss = actions.firstOrNull { it["action"] == "dismiss" }
            if (dismiss != null) {
                addView(textButton((dismiss["label"] as? String) ?: "忽略") { submit(dismiss, text = null) })
            }
            addView(View(context), LayoutParams(0, 1, 1f))
            addView(textButton("打开") { if (!busy) onOpen() })
        }
        addView(footer, LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceXs) })
        addView(status, LayoutParams(-1, -2).apply { topMargin = dp(AssistantNativeTheme.spaceXs) })
    }

    private fun header(): View = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        addView(android.widget.ImageView(context).apply {
            setImageResource(R.drawable.assistant_book)
            imageTintList = ColorStateList.valueOf(AssistantNativeTheme.primary)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(dp(18), dp(18)))
        addView(textView(assistantName, AssistantNativeTheme.textBody, AssistantNativeTheme.textPrimary).apply {
            setTypeface(null, Typeface.BOLD)
            setPadding(dp(AssistantNativeTheme.spaceXs), 0, 0, 0)
        }, LayoutParams(0, -2, 1f))
        addView(TextView(context).apply {
            text = "×"
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textTitle)
            setTextColor(AssistantNativeTheme.textSecondary)
            gravity = Gravity.CENTER
            minWidth = dp(36)
            minHeight = dp(36)
            contentDescription = "收起提醒"
            background = RippleDrawable(
                ColorStateList.valueOf(AssistantNativeTheme.ripple),
                AssistantNativeTheme.surface(context, android.graphics.Color.TRANSPARENT, AssistantNativeTheme.radiusXxl),
                null,
            )
            setOnClickListener { if (!busy) onDismiss() }
        }, LayoutParams(-2, -2))
    }

    private fun actionButton(label: String, primary: Boolean, onClick: () -> Unit): TextView =
        TextView(context).apply {
            text = label
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textMetadata)
            setTextColor(if (primary) AssistantNativeTheme.onPrimary else AssistantNativeTheme.primary)
            gravity = Gravity.CENTER
            minHeight = dp(40)
            setPadding(dp(AssistantNativeTheme.spaceSm), 0, dp(AssistantNativeTheme.spaceSm), 0)
            isFocusable = true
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
            setOnClickListener { onClick() }
            tag = "action"
        }.also { inputs.add(it) }

    private fun textButton(label: String, onClick: () -> Unit): TextView =
        textView(label, AssistantNativeTheme.textMetadata, AssistantNativeTheme.primary).apply {
            gravity = Gravity.CENTER
            minWidth = dp(48)
            minHeight = dp(36)
            isFocusable = true
            contentDescription = label
            background = RippleDrawable(
                ColorStateList.valueOf(AssistantNativeTheme.ripple),
                AssistantNativeTheme.surface(context, android.graphics.Color.TRANSPARENT, AssistantNativeTheme.radiusMd),
                null,
            )
            setOnClickListener { onClick() }
            tag = "action"
        }.also { inputs.add(it) }

    private fun textView(text: String, size: Float, color: Int): TextView =
        TextView(context).apply {
            this.text = text
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, size)
            setTextColor(color)
            includeFontPadding = false
        }

    private fun submit(spec: Map<*, *>, text: String?) {
        if (busy) return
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
        inputs.forEach { it.isEnabled = !value; it.alpha = if (value) .5f else 1f }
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

    private fun primaryColors(): ColorStateList = ColorStateList.valueOf(AssistantNativeTheme.primary)

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density + .5f).toInt()
}
