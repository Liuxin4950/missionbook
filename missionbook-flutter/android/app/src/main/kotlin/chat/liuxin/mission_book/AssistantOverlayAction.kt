package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.view.Gravity
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import chat.liuxin.mission_book.AssistantNativeTheme as Theme

/** 悬浮面板的行内操作。图标与文字居中为一组，整格接收触摸与键盘焦点。 */
internal class AssistantOverlayAction(
    context: Context,
    private val colors: Theme.Palette,
    label: String,
    icon: Int = 0,
    tint: Int = colors.textPrimary,
    fill: Int = colors.cardSurface,
    action: () -> Unit,
) : LinearLayout(context) {
    private val glyph = ImageView(context).apply {
        isDuplicateParentStateEnabled = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val caption = TextView(context).apply {
        Theme.text(this, Theme.overlayText, tint, maxLines = 2)
        gravity = Gravity.CENTER
        isDuplicateParentStateEnabled = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER
        isFocusable = true
        minimumHeight = Theme.dp(context, Theme.minTouchDp)
        minimumWidth = minimumHeight
        val size = Theme.dp(context, Theme.overlayIcon)
        addView(glyph, LayoutParams(size, size).apply { marginEnd = Theme.dp(context, Theme.spaceXs) })
        addView(caption, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        setAppearance(icon, tint, fill)
        setLabel(label)
        setOnClickListener { action() }
    }

    fun setLabel(label: String, description: String = label) {
        if (caption.text != label) caption.text = label
        contentDescription = description
    }

    override fun getAccessibilityClassName(): CharSequence = android.widget.Button::class.java.name

    val widthWithIcon: Int
        get() {
            val icon = glyph.layoutParams as LayoutParams
            val labelWidth = kotlin.math.ceil(caption.paint.measureText(caption.text.toString())).toInt()
            return paddingLeft + paddingRight + icon.width + icon.marginEnd + labelWidth
        }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // 空间不足时保留完整文字，不压缩系统字号，也不把两字操作挤成竖排。
        val fits = MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED ||
            widthWithIcon <= MeasureSpec.getSize(widthMeasureSpec)
        glyph.visibility = if (glyph.drawable != null && fits) VISIBLE else GONE
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    fun setAppearance(icon: Int, tint: Int, fill: Int) {
        val inks = ColorStateList(
            arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf()),
            intArrayOf(colors.onDisabled, tint),
        )
        glyph.setImageResource(icon)
        glyph.imageTintList = inks
        caption.setTextColor(inks)
        background = Theme.actionSurface(context, fill, colors)
        val x = Theme.dp(context, Theme.spaceXs)
        val y = Theme.dp(context, Theme.spaceSm)
        setPadding(x, y, x, y)
    }
}
