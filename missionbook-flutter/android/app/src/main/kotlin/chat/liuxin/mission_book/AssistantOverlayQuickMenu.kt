package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.view.Gravity
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** 圆形动作层的动作身份；主层与“更多”层的顺序由各自常量唯一给出，几何与渲染共用。 */
internal enum class QuickMenuAction(val label: String) {
    Text("文字"),
    Call("通话"),
    Capture("截图"),
    More("更多"),
    Conversation("会话"),
    Usage("感知"),
    Close("关闭"),
    Back("返回"),
    Pending("待处理"),
}

/** 纯几何包含判断：动作必须完整落在屏幕可用区域内。 */
private fun OverlayPanelPlacement.Box.containsBox(other: OverlayPanelPlacement.Box): Boolean =
    other.left >= left && other.top >= top && other.right <= right && other.bottom <= bottom

/** 纯几何相交判断：圆形动作之间不能互相遮挡触控。 */
private fun OverlayPanelPlacement.Box.intersectsBox(other: OverlayPanelPlacement.Box): Boolean =
    left < other.right && other.left < right && top < other.bottom && other.top < bottom

/** 主悬浮球展开后的轻量圆形动作层；聊天内容仍由 AssistantOverlayPanel 承担。 */
internal class AssistantOverlayQuickMenu(
    context: Context,
    private val placement: Placement,
    private val duration: Long,
    private val onText: () -> Unit,
    private val onCall: () -> Unit,
    private val onCapture: () -> Unit,
    private val onOpen: () -> Unit,
    private val onUsage: () -> Unit,
    private val onClose: () -> Unit,
    private val usageTitle: () -> String,
    private val pendingCount: () -> Int,
    private val onPending: () -> Unit,
) : FrameLayout(context) {
    private var showingMore = false
    private var dismissing = false

    init {
        layoutDirection = LAYOUT_DIRECTION_LTR
        showPrimary()
    }

    /** 反向收起圆形工具菜单，收回球心后再通知宿主移除窗口。 */
    fun dismiss(onComplete: () -> Unit) {
        if (dismissing) return
        dismissing = true
        val count = childCount
        if (duration <= 0L || count == 0) {
            onComplete()
            return
        }
        var completed = false
        val finish = {
            if (!completed) {
                completed = true
                onComplete()
            }
        }
        val interpolator = PathInterpolator(.4f, 0f, .78f, .25f)
        val itemDuration = (duration * 0.85f).roundToInt().toLong().coerceAtLeast(100L)
        for (index in 0 until count) {
            val item = getChildAt(index)
            val target = placement.buttons.getOrNull(index) ?: continue
            item.isClickable = false
            item.isFocusable = false
            item.animate().cancel()
            val delay = (count - 1 - index) * 18L
            val anim = item.animate()
                .alpha(0f)
                .scaleX(.55f)
                .scaleY(.55f)
                .translationX(placement.anchorX - (target.left + target.right) / 2f)
                .translationY(placement.anchorY - (target.top + target.bottom) / 2f)
                .setStartDelay(delay)
                .setDuration(itemDuration)
                .setInterpolator(interpolator)
            if (index == 0) anim.withEndAction { finish() }
            anim.start()
        }
        // 兜底：若窗口提前分离导致 withEndAction 未触发，确保宿主状态被清理。
        postDelayed({ finish() }, itemDuration + count * 18L + 60L)
    }

    private fun showPrimary(animate: Boolean = true) {
        showingMore = false
        removeAllViews()
        actionsForPrimary().forEach { action -> addItem(titleFor(action), iconFor(action), handlerFor(action), animate) }
    }

    /** 有未处理请求时，主层额外给出一个入口，点击直接展开摘要面板。 */
    private fun actionsForPrimary(): List<QuickMenuAction> =
        if (pendingCount() > 0) primaryActions + QuickMenuAction.Pending else primaryActions

    fun showMoreActions(animate: Boolean = true) {
        showingMore = true
        removeAllViews()
        moreActions.forEach { action ->
            addItem(titleFor(action), iconFor(action), handlerFor(action), animate,
                description = if (action == QuickMenuAction.Close) "关闭悬浮球" else descriptionFor(action))
        }
    }

    fun refresh() {
        if (showingMore) showMoreActions(animate = false) else showPrimary(animate = false)
    }

    private fun titleFor(action: QuickMenuAction): String = when (action) {
        QuickMenuAction.Usage -> when (usageTitle()) {
            "监督中" -> "感知·开"
            "已暂停" -> "感知·停"
            "待授权" -> "感知·权"
            "未开启" -> "感知·关"
            else -> "感知·启"
        }
        QuickMenuAction.Pending -> "待${pendingCount()}"
        else -> action.label
    }

    private fun descriptionFor(action: QuickMenuAction): String = when (action) {
        QuickMenuAction.Usage -> usageTitle()
        QuickMenuAction.Pending -> "待处理 ${pendingCount()} 项"
        else -> action.label
    }

    private fun iconFor(action: QuickMenuAction): Int = when (action) {
        QuickMenuAction.Text -> R.drawable.assistant_chat
        QuickMenuAction.Call -> R.drawable.assistant_call
        QuickMenuAction.Capture -> R.drawable.assistant_capture
        QuickMenuAction.More -> R.drawable.assistant_more
        QuickMenuAction.Conversation -> R.drawable.assistant_chat
        QuickMenuAction.Usage -> R.drawable.assistant_compass
        QuickMenuAction.Close -> R.drawable.assistant_close
        QuickMenuAction.Back -> R.drawable.assistant_back
        QuickMenuAction.Pending -> R.drawable.assistant_book
    }

    private fun handlerFor(action: QuickMenuAction): () -> Unit = when (action) {
        QuickMenuAction.Text -> onText
        QuickMenuAction.Call -> onCall
        QuickMenuAction.Capture -> onCapture
        QuickMenuAction.More -> ({ showMoreActions() })
        QuickMenuAction.Conversation -> onOpen
        QuickMenuAction.Usage -> onUsage
        QuickMenuAction.Close -> onClose
        QuickMenuAction.Back -> ({ showPrimary() })
        QuickMenuAction.Pending -> onPending
    }

    private fun addItem(title: String, icon: Int, action: () -> Unit, animate: Boolean = true,
                        description: String = title) {
        val index = childCount
        val target = placement.buttons.getOrNull(index) ?: return
        val contentColors = contentColors()
        val item = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            isClickable = true
            isFocusable = true
            contentDescription = description
            if (android.os.Build.VERSION.SDK_INT >= 26) tooltipText = description
            background = RippleDrawable(
                ColorStateList.valueOf(AssistantNativeTheme.ripple),
                oval(if (icon == R.drawable.assistant_compass && usageTitle() == "监督中")
                    AssistantNativeTheme.primarySoft else AssistantNativeTheme.cardSurface),
                oval(AssistantNativeTheme.cardSurface),
            )
            elevation = dp(5).toFloat()
            setOnClickListener { action() }
        }
        item.addView(ImageView(context).apply {
            setImageResource(icon)
            imageTintList = contentColors
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(dp(20), dp(20)))
        item.addView(TextView(context).apply {
            text = title
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textCaption)
            setTextColor(contentColors)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            maxLines = 1
            includeFontPadding = false
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(-1, LayoutParams.WRAP_CONTENT))
        val window = placement.window
        if (animate && duration > 0L) {
            // 首帧以真实球心为起点，沿各自半径向外移，不依赖子 View 已完成测量。
            item.alpha = 0f
            item.scaleX = .55f
            item.scaleY = .55f
            item.translationX = placement.anchorX - (target.left + target.right) / 2f
            item.translationY = placement.anchorY - (target.top + target.bottom) / 2f
        }
        addView(item, LayoutParams(target.width, target.height, Gravity.TOP or Gravity.LEFT).apply {
            leftMargin = target.left - window.left
            topMargin = target.top - window.top
        })
        if (animate && duration > 0L) {
            item.postOnAnimation {
                if (dismissing || !item.isAttachedToWindow || item.parent !== this) return@postOnAnimation
                item.animate().alpha(1f).scaleX(1f).scaleY(1f).translationX(0f).translationY(0f)
                    .setStartDelay(index * 22L).setDuration(duration + 40L)
                    .setInterpolator(PathInterpolator(.22f, .75f, .25f, 1f)).start()
            }
        }
    }

    /** 图标与文字共用的状态色：按压/焦点加深，禁用回到弱化色，其余用主色。 */
    private fun contentColors(): ColorStateList = ColorStateList(
        arrayOf(
            intArrayOf(android.R.attr.state_enabled, android.R.attr.state_pressed),
            intArrayOf(android.R.attr.state_enabled, android.R.attr.state_focused),
            intArrayOf(-android.R.attr.state_enabled),
            intArrayOf(),
        ),
        intArrayOf(
            AssistantNativeTheme.primaryPressed,
            AssistantNativeTheme.primaryPressed,
            AssistantNativeTheme.onDisabled,
            AssistantNativeTheme.primary,
        ),
    )

    private fun oval(color: Int, strokeColor: Int? = null) = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setColor(color)
        setStroke(dp(1), strokeColor ?: AssistantNativeTheme.hairline)
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density + .5f).toInt()

    /** 窗口与四个动作的纯几何（屏幕坐标），不依赖 Android Rect，便于 JVM 回归。 */
    internal data class Placement(
        val window: OverlayPanelPlacement.Box,
        val buttons: List<OverlayPanelPlacement.Box>,
        val anchorX: Float,
        val anchorY: Float,
    )

    companion object {
        /** 主层动作顺序：文字、通话、截图、更多。 */
        internal val primaryActions = listOf(
            QuickMenuAction.Text,
            QuickMenuAction.Call,
            QuickMenuAction.Capture,
            QuickMenuAction.More,
        )

        /** 更多层动作顺序：会话、应用感知、关闭悬浮球、返回。 */
        internal val moreActions = listOf(
            QuickMenuAction.Conversation,
            QuickMenuAction.Usage,
            QuickMenuAction.Close,
            QuickMenuAction.Back,
        )

        /** 在球的内侧布置 `count` 个弧形动作；窗口不覆盖主球的触控区域。 */
        fun place(frame: OverlayPanelPlacement.Box, ball: OverlayPanelPlacement.Box,
                  count: Int = 4, dp: (Int) -> Int): Placement? {
            val anchorX = (ball.left + ball.right) / 2f
            val anchorY = (ball.top + ball.bottom) / 2f
            val opensLeft = anchorX >= (frame.left + frame.right) / 2f
            val edge = if (opensLeft) ball.left else ball.right
            val available = if (opensLeft) edge - frame.left else frame.right - edge
            val size = dp(50)
            val pad = dp(5)
            val radius = minOf(dp(101).toFloat(), (available - size / 2f - pad) / .95f)
            if (radius <= size) return null
            if (count < 2) return null
            val direction = if (opensLeft) -1 else 1
            val limit = (kotlin.math.abs(anchorX - edge) + size / 2f + pad).roundToInt()
            val offsetsX = List(count) { index ->
                val angle = Math.toRadians(-60.0 + 120.0 * index / (count - 1))
                (cos(angle) * radius).roundToInt().coerceAtLeast(limit)
            }
            // 相邻圆心保持等距。外侧球已有横向位移，中间一对需要更多纵向空间。
            // 矮屏逐级收紧；即使退到最小间隔，也不能让方形点击区相交。
            val minPitch = size + dp(AssistantNativeTheme.spaceXs)
            val span = frame.height - 2 * pad - size
            if (span < (count - 1) * minPitch) return null
            val offsetsY = IntArray(count)
            for (gap in AssistantNativeTheme.spaceLg downTo AssistantNativeTheme.spaceXs) {
                val distance = (size + dp(gap)).toDouble()
                for (index in 1 until count) {
                    val dx = (offsetsX[index] - offsetsX[index - 1]).toDouble()
                    val dy = sqrt((distance * distance - dx * dx).coerceAtLeast(0.0))
                    offsetsY[index] = offsetsY[index - 1] + maxOf(minPitch, dy.roundToInt())
                }
                if (offsetsY.last() <= span) break
            }
            val upper = frame.top + pad
            val lower = frame.bottom - pad - size - offsetsY.last()
            if (upper > lower) return null
            val start = (anchorY - (offsetsY.last() + size) / 2f).roundToInt().coerceIn(upper, lower)
            val buttons = offsetsX.mapIndexed { index, dx ->
                val left = (anchorX + direction * dx).roundToInt() - size / 2
                val top = start + offsetsY[index]
                OverlayPanelPlacement.Box(left, top, left + size, top + size)
            }
            if (buttons.any { !frame.containsBox(it) } || buttons.indices.any { i ->
                buttons.drop(i + 1).any { buttons[i].intersectsBox(it) }
            }) return null
            val window = OverlayPanelPlacement.Box(
                if (opensLeft) maxOf(frame.left, buttons.minOf { it.left } - pad) else edge,
                minOf(buttons.first().top - pad, anchorY.roundToInt()),
                if (opensLeft) edge else minOf(frame.right, buttons.maxOf { it.right } + pad),
                maxOf(buttons.last().bottom + pad, anchorY.roundToInt() + 1),
            )
            return Placement(window, buttons, anchorX, anchorY)
        }
    }
}
