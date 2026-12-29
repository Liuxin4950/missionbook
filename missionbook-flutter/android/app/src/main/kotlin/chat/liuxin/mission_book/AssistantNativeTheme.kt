package chat.liuxin.mission_book

import android.animation.TimeInterpolator
import android.animation.ValueAnimator
import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.RippleDrawable
import android.graphics.drawable.StateListDrawable
import android.os.Build
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.animation.PathInterpolator
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ImageView
import android.widget.TextView
import org.json.JSONObject
import java.io.File
import kotlin.math.roundToLong

/**
 * 悬浮助手所有 App 自绘表面的唯一语义令牌来源。
 *
 * 悬浮快捷动作、聊天面板、截图工具栏/长截图控制条、录音与识别面板、主动通知都在这里取色、
 * 取间距和圆角，避免各文件散落硬编码。值对应 Flutter 的 `AppColors`/`AppTypography`/`AppLayout`；
 * 原生取不到全局主题，因此集中复制一份并只在这一个文件里维护。
 */
internal object AssistantNativeTheme {
    // 颜色：与 lib/core/theme/colors.dart 的浅色语义角色一一对应（仅在这里组装色板）。
    private const val pageBackground = 0xFFF7F8F5.toInt()
    private const val cardSurface = 0xFFFFFFFF.toInt()
    private const val surfaceMuted = 0xFFF0F2EE.toInt()
    private const val primary = 0xFF244D3D.toInt()
    private const val primarySoft = 0xFFEEF2EC.toInt()
    private const val primaryPressed = 0xFF1B3B2F.toInt()
    private const val accent = 0xFFD9F28B.toInt()
    private const val accentSoft = 0xFFF1F6E6.toInt()
    private const val onPrimary = 0xFFFFFFFF.toInt()
    private const val textPrimary = 0xFF282E2A.toInt()
    private const val textSecondary = 0xFF626A64.toInt()
    private const val hairline = 0xFFE0E5DD.toInt()
    private const val outline = 0xFF626A64.toInt()
    private const val disabled = 0xFFE4E7DF.toInt()
    private const val onDisabled = 0xFF5E675F.toInt()
    private const val error = 0xFFA35448.toInt()
    private const val errorSoft = 0xFFF8EAE6.toInt()
    private const val warning = 0xFF805D28.toInt()
    private const val warningSoft = 0xFFF4EBDD.toInt()
    private const val shadow = 0x33000000
    // 媒体画布与选区叠在截图上，控制条随应用主题切换。
    const val mediaBackground = 0xFF000000.toInt()
    const val onMedia = 0xFFFFFFFF.toInt()
    const val selectionScrim = 0x660E1B14
    const val selectionOutline = 0xFF78AC8B.toInt()
    /** 轻按压/焦点反馈的默认水波纹，与快捷动作原有效果一致。 */
    private const val ripple = 0x33244D3D

    // 字号（sp）：对应 AppTypography 的 calendarLabel/metadata/readingBody。
    const val textCaption = 11f
    const val textMetadata = 12f
    const val textBody = 14f

    // 间距（dp）：对应 AppLayout 的 spaceXs..spaceXl。
    const val spaceXs = 4
    const val spaceSm = 8
    const val spaceMd = 12
    const val spaceLg = 16
    const val spaceXl = 24

    // 圆角（dp）：对应 AppLayout radiusSm..radiusXxl。
    const val radiusSm = 8f
    const val radiusMd = 12f
    const val radiusLg = 16f
    const val radiusXl = 20f
    const val radiusXxl = 24f

    /** 普通触控下限；外观令牌不另立更小的点击标准。 */
    const val minTouchDp = 48

    // 与 Flutter AppMetrics 对齐。图形、反馈面和实际命中范围分别度量。
    const val overlayIcon = 20
    const val overlayMenuIcon = 18
    const val overlayStatusIcon = 16
    private const val overlayIconDiameter = 32
    const val overlayMenuWidth = 160
    const val overlayPanelWidth = 280
    const val overlayMinWidth = 240
    const val overlayPanelInset = spaceMd / 2
    const val overlayPanelGap = spaceSm
    const val overlayText = textMetadata
    const val overlayTitle = textBody
    const val overlayAvatar = 52
    const val overlayActionHeight = 36
    const val onMediaScrim = 0xB316241D.toInt()

    data class Palette(
        val pageBackground: Int,
        val cardSurface: Int,
        val surfaceMuted: Int,
        val primary: Int,
        val primarySoft: Int,
        val primaryPressed: Int,
        val accent: Int,
        val accentSoft: Int,
        val onPrimary: Int,
        val textPrimary: Int,
        val textSecondary: Int,
        val hairline: Int,
        val outline: Int,
        val disabled: Int,
        val onDisabled: Int,
        val error: Int,
        val errorSoft: Int,
        val warning: Int,
        val warningSoft: Int,
        val shadow: Int,
        val ripple: Int,
    )

    private val lightPalette = Palette(
        pageBackground = pageBackground,
        cardSurface = cardSurface,
        surfaceMuted = surfaceMuted,
        primary = primary,
        primarySoft = primarySoft,
        primaryPressed = primaryPressed,
        accent = accent,
        accentSoft = accentSoft,
        onPrimary = onPrimary,
        textPrimary = textPrimary,
        textSecondary = textSecondary,
        hairline = hairline,
        outline = outline,
        disabled = disabled,
        onDisabled = onDisabled,
        error = error,
        errorSoft = errorSoft,
        warning = warning,
        warningSoft = warningSoft,
        shadow = shadow,
        ripple = ripple,
    )

    private val darkPalette = Palette(
        pageBackground = 0xFF121513.toInt(),
        cardSurface = 0xFF1B211D.toInt(),
        surfaceMuted = 0xFF252B26.toInt(),
        primary = 0xFFA8CFB8.toInt(),
        primarySoft = 0xFF26332B.toInt(),
        primaryPressed = 0xFFC2E0CD.toInt(),
        accent = 0xFFD9F28B.toInt(),
        accentSoft = 0xFF2C3220.toInt(),
        onPrimary = 0xFF12231A.toInt(),
        textPrimary = 0xFFE7EBE6.toInt(),
        textSecondary = 0xFFA2AAA3.toInt(),
        hairline = 0xFF333A34.toInt(),
        outline = 0xFF8D958E.toInt(),
        disabled = 0xFF2B312C.toInt(),
        onDisabled = 0xFF79817A.toInt(),
        error = 0xFFE4A79C.toInt(),
        errorSoft = 0xFF3C2824.toInt(),
        warning = 0xFFDAB879.toInt(),
        warningSoft = 0xFF393022.toInt(),
        shadow = 0x66000000,
        ripple = 0x33A8CFB8,
    )

    /** 跟随应用内保存的 `page_theme.txt`；未指定或 `system` 时回退系统深浅色。 */
    fun isDark(context: Context): Boolean {
        val preference = runCatching {
            File(context.filesDir, "page_theme.txt").takeIf { it.exists() }
                ?.readText()?.trim()?.lowercase().orEmpty()
        }.getOrDefault("system")
        return when (preference) {
            "dark" -> true
            "light" -> false
            else -> {
                val nightMode =
                    context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
                nightMode == Configuration.UI_MODE_NIGHT_YES
            }
        }
    }

    /** 与 `UiScalePreference` 保持一致，读取 `page_ui_scale.txt`。 */
    fun uiScaleFactor(context: Context): Float {
        val preference = runCatching {
            File(context.filesDir, "page_ui_scale.txt").takeIf { it.exists() }
                ?.readText()?.trim()?.lowercase().orEmpty()
        }.getOrDefault("medium")
        return when (preference) {
            "small" -> 0.9f
            "high" -> 1.1f
            else -> 1.0f
        }
    }

    fun palette(context: Context): Palette = if (isDark(context)) darkPalette else lightPalette

    fun dp(context: Context, value: Int): Int =
        (value * context.resources.displayMetrics.density + .5f).toInt()

    fun dpFloat(context: Context, value: Int): Float =
        value * context.resources.displayMetrics.density

    /** 纯色圆角面，用于面板、行底和按钮底；圆角按 dp 传入并在内部换算 px。 */
    fun surface(
        context: Context,
        color: Int,
        radiusDp: Float = radiusLg,
        strokeColor: Int? = null,
        strokeDp: Float = 0f,
    ): GradientDrawable {
        val density = context.resources.displayMetrics.density
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            setColor(color)
            cornerRadius = radiusDp * density
            if (strokeColor != null && strokeDp > 0f) {
                setStroke((strokeDp * density).toInt().coerceAtLeast(1), strokeColor)
            }
        }
    }

    /** 可点表面：底色 + 水波纹；内容形状与 [surface] 使用同一圆角基准。 */
    fun clickableSurface(
        context: Context,
        color: Int,
        radiusDp: Float,
        rippleColor: Int = palette(context).ripple,
    ): RippleDrawable = RippleDrawable(
        ColorStateList.valueOf(rippleColor),
        surface(context, color, radiusDp),
        // 透明底也按控件轮廓裁剪悬停和按压反馈。
        surface(context, android.graphics.Color.WHITE, radiusDp),
    )

    fun iconSurface(context: Context, fill: Int, diameter: Int = overlayIconDiameter) = InsetDrawable(
        clickableSurface(context, fill, radiusXxl),
        dp(context, (minTouchDp - diameter) / 2),
    )

    fun styleOverlayIcon(view: ImageView, fill: Int, diameter: Int = overlayIconDiameter) {
        // InsetDrawable 会改写 View 的 padding，必须最后设置图形尺寸。
        view.background = iconSurface(view.context, fill, diameter)
        view.scaleType = ImageView.ScaleType.FIT_CENTER
        val inset = dp(view.context, (minTouchDp - overlayIcon) / 2)
        view.setPadding(inset, inset, inset, inset)
    }

    /** 同一块卡片承载标题和内容。上下两排按钮的透明命中边缘已提供行间距。 */
    fun styleOverlayPanel(view: View, colors: Palette, toolbar: Boolean = false) {
        val context = view.context
        view.background = surface(context, colors.cardSurface, radiusLg, colors.hairline, 1f)
        view.elevation = dp(context, spaceXs).toFloat()
        val inset = dp(context, overlayPanelInset)
        view.setPadding(inset, 0, inset, if (toolbar) 0 else inset)
    }

    fun panelTitle(context: Context, label: String, colors: Palette) = TextView(context).apply {
        text = label
        AssistantNativeTheme.text(this, overlayTitle, colors.textPrimary, bold = true, maxLines = 1)
        ellipsize = android.text.TextUtils.TruncateAt.END
        setPaddingRelative(dp(context, overlayPanelInset), 0, 0, 0)
    }

    fun panelIcon(context: Context, icon: Int, label: String, colors: Palette,
                  fill: Int = colors.cardSurface, action: () -> Unit) = ImageButton(context).apply {
        val touch = dp(context, minTouchDp)
        layoutParams = LinearLayout.LayoutParams(touch, touch)
        setImageResource(icon)
        imageTintList = ColorStateList.valueOf(colors.textSecondary)
        contentDescription = label
        if (Build.VERSION.SDK_INT >= 26) tooltipText = label
        styleOverlayIcon(this, fill)
        setOnClickListener { action() }
    }

    fun minimizeButton(context: Context, label: String, colors: Palette, action: () -> Unit) =
        panelIcon(context, R.drawable.assistant_minimize, label, colors, action = action)

    /** 一行内的状态色只占 36dp，触控和文字缩放仍由外层的实际高度决定。 */
    fun actionSurface(context: Context, fill: Int, colors: Palette): InsetDrawable {
        val x = dp(context, spaceXs / 2)
        val y = dp(context, (minTouchDp - overlayActionHeight) / 2)
        val states = StateListDrawable().apply {
            addState(intArrayOf(-android.R.attr.state_enabled),
                android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT))
            addState(intArrayOf(), clickableSurface(context, fill, radiusMd, colors.ripple))
        }
        return InsetDrawable(states, x, y, x, y)
    }

    fun inputSurface(context: Context): StateListDrawable {
        val p = palette(context)
        return StateListDrawable().apply {
            addState(
                intArrayOf(android.R.attr.state_focused),
                surface(context, p.cardSurface, radiusMd, p.primary, 1.5f),
            )
            addState(intArrayOf(), surface(context, p.surfaceMuted, radiusMd, p.hairline, 1f))
        }
    }

    /** 统一卡片式输入容器：与 Flutter ChatComposerSurface 一致的浅底大圆角细描边外观。 */
    fun composerCardSurface(context: Context): GradientDrawable {
        val p = palette(context)
        return surface(context, p.cardSurface, radiusXl, p.hairline, 1f)
    }

    fun styleAction(view: TextView, action: String, enabled: Boolean = true) {
        val p = palette(view.context)
        val positive = action == "approve" || action == "answer"
        val negative = action == "reject" || action == "dismiss"
        val fill = when {
            !enabled -> p.disabled
            positive -> p.primarySoft
            negative -> p.errorSoft
            else -> p.surfaceMuted
        }
        val foreground = when {
            !enabled -> p.onDisabled
            positive -> p.primary
            negative -> p.error
            else -> p.textPrimary
        }
        text(view, textMetadata, foreground, bold = positive)
        view.gravity = android.view.Gravity.CENTER
        view.minHeight = dp(view.context, minTouchDp)
        view.minWidth = dp(view.context, minTouchDp)
        view.isEnabled = enabled
        val inset = dp(view.context, spaceSm)
        view.background = actionSurface(view.context, fill, p)
        view.setPadding(inset, inset, inset, inset)
    }

    /** 统一设置 TextView 的字号（叠加界面比例）与颜色，避免各面板各自换算。 */
    fun text(
        view: TextView,
        sp: Float,
        color: Int? = null,
        bold: Boolean = false,
        maxLines: Int = Int.MAX_VALUE,
    ) {
        val resolvedColor = color ?: palette(view.context).textPrimary
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp * uiScaleFactor(view.context))
        view.setTextColor(resolvedColor)
        view.maxLines = maxLines
        view.includeFontPadding = false
        if (bold) view.typeface = android.graphics.Typeface.DEFAULT_BOLD
    }

    private fun readMotionJson(context: Context): JSONObject? = runCatching {
        val saved = File(context.filesDir, "page_motion.txt").takeIf { it.exists() }
            ?.readText()?.trim().orEmpty()
        if (saved.startsWith("{")) {
            JSONObject(saved)
        } else {
            JSONObject().put("preference", saved)
        }
    }.getOrNull()

    /**
     * 与页面动效偏好与动画曲线同源：读取 Flutter 保存的 `page_motion.txt`（兼容旧枚举文本），
     * `reduced` 返回 0，其余按 `curveStyle` 节奏缩放基准 180ms。
     */
    fun motionDuration(context: Context): Long {
        val json = readMotionJson(context)
        val preference = json?.optString("preference").orEmpty().ifEmpty { "system" }
        if (preference == "reduced") return 0L
        val systemEnabled = Build.VERSION.SDK_INT < 26 || ValueAnimator.areAnimatorsEnabled()
        if (preference != "full" && !systemEnabled) return 0L
        val scale = when (json?.optString("curveStyle").orEmpty()) {
            "snappy" -> 0.72
            "expressive" -> 1.08
            "gentle" -> 1.30
            else -> 1.0
        }
        return (180.0 * scale).roundToLong()
    }

    /** 与 `AppMotionSpec.curve` 同源的原生缓动插值器。 */
    fun motionInterpolator(context: Context): TimeInterpolator {
        val curveStyle = readMotionJson(context)?.optString("curveStyle").orEmpty()
        return when (curveStyle) {
            "snappy" -> PathInterpolator(0.16f, 0.92f, 0.22f, 1.0f)
            "expressive" -> PathInterpolator(0.2f, 0.86f, 0.26f, 1.0f)
            "gentle" -> PathInterpolator(0.25f, 0.72f, 0.28f, 1.0f)
            else -> PathInterpolator(0.22f, 0.8f, 0.24f, 1.0f)
        }
    }
}
