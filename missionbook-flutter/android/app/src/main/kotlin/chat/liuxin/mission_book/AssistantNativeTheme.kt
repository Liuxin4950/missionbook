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
import android.view.animation.PathInterpolator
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
    // 颜色：与 lib/core/theme/colors.dart 的浅色语义角色一一对应（保留供已有只读调用点兼容）。
    const val pageBackground = 0xFFF7F8F5.toInt()
    const val cardSurface = 0xFFFFFFFF.toInt()
    const val surfaceMuted = 0xFFF0F2EE.toInt()
    const val primary = 0xFF244D3D.toInt()
    const val primarySoft = 0xFFEEF2EC.toInt()
    const val primaryPressed = 0xFF1B3B2F.toInt()
    const val accent = 0xFFD9F28B.toInt()
    const val accentSoft = 0xFFF1F6E6.toInt()
    const val onPrimary = 0xFFFFFFFF.toInt()
    const val textPrimary = 0xFF282E2A.toInt()
    const val textSecondary = 0xFF626A64.toInt()
    const val hairline = 0xFFE0E5DD.toInt()
    const val outline = 0xFF626A64.toInt()
    const val disabled = 0xFFE4E7DF.toInt()
    const val onDisabled = 0xFF5E675F.toInt()
    const val error = 0xFFA35448.toInt()
    const val errorSoft = 0xFFF8EAE6.toInt()
    const val warning = 0xFF805D28.toInt()
    const val warningSoft = 0xFFF4EBDD.toInt()
    const val shadow = 0x33000000
    // 截图预览的媒体画布保持黑色，不随主题改白；其上控制条用暖白与森林绿。
    const val mediaBackground = 0xFF000000.toInt()
    const val onMedia = 0xFFFFFFFF.toInt()
    /** 轻按压/焦点反馈的默认水波纹，与快捷动作原有效果一致。 */
    const val ripple = 0x33244D3D

    // 字号（sp）：对应 AppTypography 的 itemTitle/metadata/readingBody/dialogTitle/pageTitle。
    const val textCaption = 11f
    const val textMetadata = 12f
    const val textBody = 14f
    const val textTitle = 16f
    const val textSection = 20f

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

    // 小窗使用紧凑图形，点击区仍按 minTouchDp 度量。
    const val overlayIcon = 18
    const val overlayStatusIcon = 16
    private const val overlayIconDiameter = 30
    const val overlaySendDiameter = 32
    const val overlayMenuWidth = 160
    const val overlayCallPanelWidth = 296
    const val overlayText = 13f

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

    data class CallPalette(
        val cardSurface: Int,
        val surfaceMuted: Int,
        val primary: Int,
        val primarySoft: Int,
        val textPrimary: Int,
        val textSecondary: Int,
        val hairline: Int,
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

    /** Native call surfaces follow the same theme preference as Flutter. */
    fun callPalette(context: Context): CallPalette {
        val p = palette(context)
        return CallPalette(
            cardSurface = p.cardSurface,
            surfaceMuted = p.surfaceMuted,
            primary = p.primary,
            primarySoft = p.primarySoft,
            textPrimary = p.textPrimary,
            textSecondary = p.textSecondary,
            hairline = p.hairline,
        )
    }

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
        null,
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
        val x = dp(view.context, spaceSm)
        val y = dp(view.context, spaceXs)
        view.background = InsetDrawable(clickableSurface(view.context, fill, radiusMd), 0, y, 0, y)
        view.setPadding(x, y * 2, x, y * 2)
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
