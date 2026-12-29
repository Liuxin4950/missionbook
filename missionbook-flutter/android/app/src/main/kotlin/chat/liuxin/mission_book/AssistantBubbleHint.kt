package chat.liuxin.mission_book

import android.content.Context
import android.graphics.PixelFormat
import android.graphics.Rect
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.TextView

/**
 * 应用内语音在悬浮球旁的只读进度投影。
 *
 * 只解析 Dart 侧的 wire 阶段并给出展示文案，不持有控制器、录音或配置：
 * `starting` 表示准备麦克风，`listening` 显示录音秒数，`transcribing` 表示停止录音后的识别阶段。
 * 未知、空闲或取消中的阶段返回 null，由调用方隐藏提示。
 */
internal data class OverlayVoiceStatus(val phase: String, val seconds: Int) {
    val active: Boolean
        get() = phase == PHASE_STARTING || phase == PHASE_LISTENING || phase == PHASE_TRANSCRIBING

    val label: String
        get() = when (phase) {
            PHASE_STARTING -> "正在准备麦克风"
            PHASE_LISTENING -> "正在录音 ${formatElapsed(seconds)}"
            PHASE_TRANSCRIBING -> "正在识别语音"
            else -> ""
        }

    companion object {
        const val PHASE_STARTING = "starting"
        const val PHASE_LISTENING = "listening"
        const val PHASE_TRANSCRIBING = "transcribing"

        fun fromWire(raw: Map<*, *>?): OverlayVoiceStatus? {
            val phase = raw?.get("phase") as? String ?: return null
            val seconds = (raw["seconds"] as? Number)?.toInt()?.coerceAtLeast(0) ?: 0
            return OverlayVoiceStatus(phase, seconds).takeIf { it.active }
        }

        fun formatElapsed(seconds: Int): String {
            val safe = seconds.coerceAtLeast(0)
            return "${safe / 60}:${(safe % 60).toString().padStart(2, '0')}"
        }
    }
}

/**
 * 悬浮球旁共用一个提示窗口。语音进度、截图回执、返回通话按优先级互斥。
 *
 * 只管理视图与定位；截图提示的超时、语音状态的生命周期由服务决定。
 * 气泡不存在或没有可显示内容时自动移除视图，但保留状态，等气泡重建后由服务重新同步。
 */
internal class AssistantBubbleHint(
    private val context: Context,
    private val windowManager: WindowManager?,
    private val windowType: Int,
    private val bubbleParams: () -> WindowManager.LayoutParams?,
    private val safeFrame: () -> Rect,
    private val dp: (Int) -> Int,
    private val configureParams: (WindowManager.LayoutParams) -> Unit,
    private val onCaptureClick: () -> Unit,
    private val onReturnToCall: () -> Unit,
) {
    private enum class Mode { NONE, CAPTURE, VOICE, CALL }

    private var view: TextView? = null
    private var params: WindowManager.LayoutParams? = null
    private var renderedMode = Mode.NONE
    private var captureVisible = false
    private var voice: OverlayVoiceStatus? = null
    private var callMinimized = false

    fun showCapture() {
        captureVisible = true
        render()
    }

    fun hideCapture() {
        if (!captureVisible) return
        captureVisible = false
        render()
    }

    fun setStatus(status: OverlayVoiceStatus?, returnToCall: Boolean) {
        if (voice == status && callMinimized == returnToCall) return
        voice = status
        callMinimized = returnToCall
        render()
    }

    /** 重建气泡后由服务重新投影通话与录音状态。 */
    fun remove() {
        captureVisible = false
        voice = null
        callMinimized = false
        detach()
    }

    fun position() {
        val current = view ?: return
        val layout = params ?: return
        val ball = bubbleParams() ?: return
        if (!current.isAttachedToWindow) return
        place(layout, ball, layout.width, layout.height)
        runCatching { windowManager?.updateViewLayout(current, layout) }
    }

    private fun render() {
        val status = voice
        val mode = when {
            status != null -> Mode.VOICE
            captureVisible -> Mode.CAPTURE
            callMinimized -> Mode.CALL
            else -> Mode.NONE
        }
        val ball = bubbleParams()
        if (mode == Mode.NONE || ball == null) {
            detach()
            return
        }
        val label = when (mode) {
            Mode.CAPTURE -> CAPTURE_LABEL
            Mode.CALL -> "通话中 · 返回"
            Mode.VOICE -> requireNotNull(status).label
            Mode.NONE -> return
        }
        val action = when (mode) {
            Mode.CAPTURE -> onCaptureClick
            Mode.CALL -> onReturnToCall
            else -> null
        }
        val palette = AssistantNativeTheme.palette(context)
        val hint = view ?: TextView(context).apply {
            gravity = Gravity.CENTER
            elevation = dp(4).toFloat()
        }.also { view = it }
        AssistantNativeTheme.text(
            hint,
            AssistantNativeTheme.overlayText,
            if (action != null) palette.primary else palette.textPrimary,
            maxLines = 1,
        )
        hint.text = label
        hint.contentDescription = if (mode == Mode.CAPTURE) CAPTURE_DESCRIPTION else label
        if (renderedMode != mode) {
            renderedMode = mode
            hint.setOnClickListener(action?.let { callback -> View.OnClickListener { callback() } })
            hint.isClickable = action != null
            hint.isFocusable = action != null
            hint.background = if (action != null) {
                AssistantNativeTheme.actionSurface(context, palette.cardSurface, palette)
            } else {
                AssistantNativeTheme.surface(
                    context,
                    palette.cardSurface,
                    AssistantNativeTheme.radiusXxl,
                )
            }
            val inset = dp(AssistantNativeTheme.spaceMd)
            hint.setPadding(inset, 0, inset, 0)
        }
        val height = dp(if (action != null) AssistantNativeTheme.minTouchDp else AssistantNativeTheme.overlayActionHeight)
        hint.measure(
            View.MeasureSpec.makeMeasureSpec(dp(MAX_WIDTH_DP), View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY),
        )
        val width = hint.measuredWidth.coerceAtLeast(dp(MIN_WIDTH_DP))
        val layout = params ?: WindowManager.LayoutParams(
            width,
            height,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            configureParams(this)
            params = this
        }
        layout.flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            (if (action != null) 0 else WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        layout.width = width
        layout.height = height
        place(layout, ball, width, height)
        try {
            if (hint.isAttachedToWindow) {
                windowManager?.updateViewLayout(hint, layout)
            } else {
                windowManager?.addView(hint, layout)
            }
        } catch (error: Exception) {
            Log.w(TAG, "无法显示悬浮提示", error)
            detach()
        }
    }

    private fun place(
        layout: WindowManager.LayoutParams,
        ball: WindowManager.LayoutParams,
        width: Int,
        height: Int,
    ) {
        val frame = safeFrame()
        val (x, y) = OverlayHintGeometry.place(
            frameLeft = frame.left,
            frameTop = frame.top,
            frameRight = frame.right,
            frameBottom = frame.bottom,
            ballX = ball.x,
            ballY = ball.y,
            ballWidth = ball.width,
            ballHeight = ball.height,
            hintWidth = width,
            hintHeight = height,
            gap = dp(AssistantNativeTheme.overlayPanelGap),
        )
        layout.x = x
        layout.y = y
    }

    private fun detach() {
        view?.let { existing ->
            runCatching { windowManager?.removeView(existing) }
        }
        view = null
        params = null
        renderedMode = Mode.NONE
    }

    private companion object {
        const val TAG = "AssistantBubbleHint"
        const val MAX_WIDTH_DP = 220
        const val MIN_WIDTH_DP = 112
        const val CAPTURE_LABEL = "已截图 · 查看"
        const val CAPTURE_DESCRIPTION = "已截图，点按查看"
    }
}
