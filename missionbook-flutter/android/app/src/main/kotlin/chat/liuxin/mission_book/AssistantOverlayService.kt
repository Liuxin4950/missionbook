package chat.liuxin.mission_book

import android.app.Notification
import android.view.animation.PathInterpolator
import java.io.File
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.Context
import android.content.pm.ServiceInfo
import android.content.res.ColorStateList
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.graphics.PixelFormat
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.os.Build
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.Display
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.view.ViewConfiguration
import android.widget.TextView
import android.widget.Toast
import java.util.UUID
import java.util.concurrent.Executors

/**
 * 截图发起时所在的悬浮表面。恢复时按 capture ticket 绑定的这份快照决定动作，
 * 不读取“当前菜单是什么”来猜测来源。
 */
internal sealed class CaptureOrigin {
    /** 主球展开的圆形快捷动作层。 */
    object QuickActions : CaptureOrigin()

    /** 已有聊天面板；draftKey 为发起时的草稿，noticeId 为当时仍在显示的主动提醒。 */
    data class Conversation(val draftKey: String?, val noticeId: String? = null) : CaptureOrigin()

    /** 主动提醒悬浮面。 */
    data class Notice(val noticeId: String?) : CaptureOrigin()
}

/** 截图结束原因；取消与各种失败都恢复来源，只有 [Delivered] 才算图片已交付。 */
internal enum class CaptureOutcome { Delivered, Cancelled, ConsentDenied, ProjectionLost, Failed }

/** capture ticket 与发起来源的唯一绑定；ticket 不匹配的迟到回调直接丢弃，不恢复、不投递。 */
internal data class CaptureTicketBinding(val ticket: String, val origin: CaptureOrigin) {
    fun matches(candidate: String?): Boolean = candidate != null && candidate == ticket
}

/** 纯映射结果，服务只负责把它换成窗口动作。 */
internal sealed class OverlayRestorePlan {
    /** 来源未知：只显示主球，不打开任何矩形面板。 */
    object Bubble : OverlayRestorePlan()

    /** 重新展开同一组圆形动作。 */
    object QuickActions : OverlayRestorePlan()

    /** 恢复原会话；deliveredImage 表示图片已投递到发起时的草稿。 */
    data class Conversation(val draftKey: String?, val deliveredImage: Boolean) : OverlayRestorePlan()

    /** 恢复主动提醒面（提醒仍待处理时）。 */
    data class Notice(val noticeId: String?) : OverlayRestorePlan()
}

/** 截图来源恢复与主动通知互斥的可测纯规则，服务与 JVM 检查共用。 */
internal object CaptureRestoreRules {
    fun plan(origin: CaptureOrigin?, outcome: CaptureOutcome): OverlayRestorePlan = when (origin) {
        CaptureOrigin.QuickActions -> if (outcome == CaptureOutcome.Delivered) {
            OverlayRestorePlan.Bubble
        } else {
            OverlayRestorePlan.QuickActions
        }
        is CaptureOrigin.Conversation -> OverlayRestorePlan.Conversation(
            origin.draftKey,
            outcome == CaptureOutcome.Delivered,
        )
        is CaptureOrigin.Notice -> OverlayRestorePlan.Notice(origin.noticeId)
        null -> OverlayRestorePlan.Bubble
    }

    /** 捕获进行中、已有待提醒或没有悬浮权限时都不能插入主动提醒。 */
    fun noticeAllowed(takingCapture: Boolean, noticePending: Boolean, overlaysAllowed: Boolean): Boolean =
        !takingCapture && !noticePending && overlaysAllowed
}

class AssistantOverlayService : Service() {
    private lateinit var overlayContext: Context
    private val windowType get() = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else WindowManager.LayoutParams.TYPE_PHONE
    private var windowManager: WindowManager? = null
    private var bubble: FrameLayout? = null
    private var attachmentIndicator: LinearLayout? = null
    private var attachmentIndicatorParams: WindowManager.LayoutParams? = null
    private var pendingAttachmentCount = 0
    private var pendingCount = 0
    private var pendingRequests: List<Map<*, *>> = emptyList()
    private var pendingBadge: TextView? = null
    private var voiceStatus: OverlayVoiceStatus? = null
    private var callState: Map<*, *>? = null
    private var menu: View? = null
    private var menuParams: WindowManager.LayoutParams? = null
    private var closingMenu: View? = null
    private var docked = false
    private var dockLeft = false
    private var positionX = -1
    private var positionY = -1
    private var captureTicket: String? = null
    private var captureOrigin: CaptureOrigin? = null
    private var captureRemaining = AssistantCaptureCapsuleView.MAX_IMAGES
    private var captureRemainingBytes = MAX_TOTAL_CAPTURE_BYTES
    private val captureFiles = mutableListOf<File>()
    private var captureCapsule: AssistantCaptureCapsuleView? = null
    private var captureCapsuleParams: WindowManager.LayoutParams? = null
    private var captureBusy = false
    private var captureGeneration = 0
    private var pendingProjectionAction: (() -> Unit)? = null
    private var pendingAuthorization = false
    private val longFrames = mutableListOf<Bitmap>()
    private val longJoins = mutableListOf<LongCaptureMatcher.Join>()
    private var longActive = false
    private var voiceTicket: String? = null
    private var requestBubble: AssistantOverlayRequestBubble? = null
    private var requestBubbleParams: WindowManager.LayoutParams? = null
    private var presentedRequest: Map<*, *>? = null
    private var pendingPanelAction: (() -> Unit)? = null
    private val workspaceLease = Any()
    private val fileReader = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val captureHintTimeout = Runnable { removeCaptureHint() }
    private val bubbleHint: AssistantBubbleHint by lazy {
        AssistantBubbleHint(
            context = overlayContext,
            windowManager = windowManager,
            windowType = windowType,
            bubbleParams = { bubbleLayout() },
            safeFrame = { safeFrame() },
            dp = { dp(it) },
            configureParams = { useScreenCoordinates(it) },
            onCaptureClick = {
                removeCaptureHint()
                openChat()
            },
        )
    }

    override fun onCreate() {
        super.onCreate()
        overlayContext = if (Build.VERSION.SDK_INT >= 30) {
            val display = getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
            createDisplayContext(display).createWindowContext(windowType, null)
        } else this
        windowManager = overlayContext.getSystemService(WindowManager::class.java)
        createNotificationChannel()
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("助手悬浮球")
            .setOngoing(true)
            .addAction(
                0,
                "关闭",
                PendingIntent.getService(
                    this,
                    7403,
                    Intent(this, AssistantOverlayService::class.java).setAction(ACTION_STOP),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        active = this
        AssistantWorkspaceHost.acquire(this, workspaceLease)
        AssistantWorkspaceHost.onReady = {
            reportVoiceFeedback()
            (menu as? AssistantOverlayPanel)?.let(::loadPanel)
            requestVoiceState()
            AssistantWorkspaceHost.call("getCallState", success = { applyCallState(it as? Map<*, *>) }, failure = {})
        }
        AssistantWorkspaceHost.onState = { state ->
            (menu as? AssistantOverlayPanel)?.render(state)
            updateAttachmentIndicator(
                (state["attachmentCount"] as? Int)
                    ?: (state["images"] as? List<*>)?.size
                    ?: 0,
            )
        }
        AssistantWorkspaceHost.onAttachmentState = { state ->
            updateAttachmentIndicator(state["count"] as? Int ?: 0)
        }
        AssistantWorkspaceHost.onPresentRequest = { request -> presentRequest(request) }
        AssistantWorkspaceHost.onClearPresentedRequest = { mainHandler.post { clearPresentedRequest() } }
        AssistantWorkspaceHost.onPendingSummary = { summary ->
            mainHandler.post {
                updatePendingSummary(summary)
            }
        }
        AssistantWorkspaceHost.onVoiceState = { state ->
            mainHandler.post { applyVoiceState(state) }
        }
        AssistantWorkspaceHost.onCallState = { state -> mainHandler.post { applyCallState(state) } }
        AssistantWorkspaceHost.onError = { (menu as? AssistantOverlayPanel)?.showError(it) }
        AssistantWorkspaceHost.onUnavailable = {
            abandonCaptureSession()
            voiceTicket = null
            callState = null
            applyVoiceState(null)
            updateAttachmentIndicator(0)
            removeMenu()
            showBubble()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action != ACTION_STOP && !getSharedPreferences(PREFS, MODE_PRIVATE).getBoolean(ENABLED_KEY, false)) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (!Settings.canDrawOverlays(this)) {
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(ENABLED_KEY, false).apply()
            stopSelf()
            return START_NOT_STICKY
        }
        when (intent?.action) {
            ACTION_CAPTURE_JOIN -> {
                if (active === this) mainHandler.post {
                    if (longActive && !captureBusy) requestScreenshot(CaptureMode.LongNext)
                }
                return START_NOT_STICKY
            }
            ACTION_CAPTURE_DONE -> {
                if (active === this) mainHandler.post {
                    if (longActive) finishLongCapture() else finishCaptureBatch()
                }
                return START_NOT_STICKY
            }
            ACTION_CAPTURE_CANCEL -> {
                if (active === this) mainHandler.post { cancelCaptureBatch(restore = true) }
                return START_NOT_STICKY
            }
            ACTION_REFRESH -> {
                if (bubble != null) {
                    removeBubble()
                    showBubble()
                }
            }
            ACTION_STOP -> {
                closeOverlay()
                return START_NOT_STICKY
            }
            ACTION_SHOW -> {
                if (bubble == null) showBubble()
                else if (menu is AssistantOverlayQuickMenu) {
                    (menu as AssistantOverlayQuickMenu).refresh()
                }
            }
            else -> showBubble()
        }
        return START_STICKY
    }

    /** 菜单和通知共用关闭入口，保存开关后释放悬浮窗口与服务资源。 */
    private fun closeOverlay() {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(ENABLED_KEY, false).apply()
        stopSelf()
    }

    private fun showBubble() {
        if (bubble != null || captureActive || !Settings.canDrawOverlays(this)) return
        val size = dp(56)
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val name = prefs.getString("persona_name", "书祺") ?: "书祺"
        val p = AssistantNativeTheme.palette(overlayContext)
        val label = FrameLayout(overlayContext).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(p.cardSurface)
                setStroke(dp(1), p.hairline)
            }
            elevation = dp(4).toFloat()
            clipChildren = false
            clipToOutline = false
            contentDescription = "$name，AI 助手"
            isClickable = true
        }
        val avatar = ImageView(overlayContext).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(p.primarySoft) }
            clipToOutline = true
        }
        val custom = prefs.getString("persona_custom_avatar", null)
        val bitmap = try {
            if (custom != null) {
                val bytes = Base64.decode(custom, Base64.DEFAULT)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            } else if (prefs.getString("persona_avatar", "spark") == "spark") {
                assets.open("flutter_assets/assets/branding/shuqi-avatar.png").use { BitmapFactory.decodeStream(it) }
            } else null
        } catch (error: Exception) { Log.w(TAG, "读取悬浮头像失败", error); null }
        if (bitmap != null) avatar.setImageBitmap(bitmap)
        else {
            avatar.setImageResource(if (prefs.getString("persona_avatar", "spark") == "compass") R.drawable.assistant_compass else R.drawable.assistant_book)
            avatar.setPadding(dp(8), dp(8), dp(8), dp(8))
        }
        label.addView(avatar, FrameLayout.LayoutParams(-1, -1))
        val badge = TextView(overlayContext).apply {
            gravity = Gravity.CENTER
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, 10f)
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            setTextColor(android.graphics.Color.WHITE)
            includeFontPadding = false
            minWidth = dp(16)
            minHeight = dp(16)
            setPadding(dp(3), 0, dp(3), 0)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(AssistantNativeTheme.error)
            }
            visibility = View.GONE
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        label.addView(
            badge,
            FrameLayout.LayoutParams(-2, dp(16), Gravity.TOP or Gravity.END).apply {
                topMargin = dp(-2)
                marginEnd = dp(-2)
            },
        )
        pendingBadge = badge
        val layout = WindowManager.LayoutParams(
            size,
            size,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            useScreenCoordinates(this)
            val bounds = safeFrame()
            if (docked) { width = dp(48); height = dp(64) }
            x = if (docked) { if (dockLeft) bounds.left else bounds.right - width }
                else if (positionX < 0) bounds.right - width - dp(12) else positionX
            y = if (positionY < 0) bounds.top + bounds.height() / 3 else positionY
            clampBall(this, bounds)
        }
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false
        label.setOnTouchListener { view, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    startX = layout.x
                    startY = layout.y
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - downX).toInt()
                    val dy = (event.rawY - downY).toInt()
                    if (kotlin.math.abs(dx) + kotlin.math.abs(dy) > ViewConfiguration.get(this).scaledTouchSlop) moved = true
                    if (moved) {
                        if (menu is AssistantOverlayQuickMenu) removeMenu()
                        val bounds = safeFrame()
                        if (docked) {
                            val inward = OverlayEdgeGeometry.inwardDistance(dockLeft, dx)
                            if (inward > dp(24)) {
                                revealBall(label, layout, bounds)
                                downX = event.rawX
                                downY = event.rawY
                                startX = layout.x
                                startY = layout.y
                            } else layout.y = startY + dy
                        } else {
                            layout.x = startX + dx
                            layout.y = startY + dy
                        }
                        clampBall(layout, bounds)
                        windowManager?.updateViewLayout(view, layout)
                        positionAttachmentIndicator()
                        bubbleHint.position()
                        repositionOpenPanel(layout)
                        repositionRequestBubble(layout)
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!moved) {
                        view.performClick()
                    } else if (!docked) {
                        val bounds = safeFrame()
                        if (OverlayEdgeGeometry.nearEdge(layout.x - bounds.left, bounds.width(), size, dp(12))) {
                            dockLeft = layout.x + size / 2 < bounds.centerX()
                            docked = true
                            layout.width = dp(48)
                            layout.height = dp(64)
                            layout.x = if (dockLeft) bounds.left else bounds.right - layout.width
                            clampBall(layout, bounds)
                            renderDock(label)
                            windowManager?.updateViewLayout(view, layout)
                            positionAttachmentIndicator()
                            bubbleHint.position()
                        }
                        positionX = layout.x
                        positionY = layout.y
                    }
                    positionX = layout.x
                    positionY = layout.y
                    positionAttachmentIndicator()
                    bubbleHint.position()
                    repositionOpenPanel(layout)
                    repositionRequestBubble(layout)
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    // 取消手势只保留位置，不误开菜单或触发吸边。
                    positionX = layout.x
                    positionY = layout.y
                    positionAttachmentIndicator()
                    bubbleHint.position()
                    repositionOpenPanel(layout)
                    true
                }
                else -> true
            }
        }
        label.setOnClickListener {
            if (menu == null) showMenu(layout) else removeMenu(animate = true)
        }
        renderDock(label)
        updateAttachmentIndicator(pendingAttachmentCount)
        try {
            label.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(view: View) = scheduleFeedbackUpdate()
                override fun onViewDetachedFromWindow(view: View) = scheduleFeedbackUpdate()
            })
            windowManager?.addView(label, layout)
            bubble = label
            updateAttachmentIndicator(pendingAttachmentCount)
            updatePendingBadge(pendingCount)
            syncVoiceHint()
            requestVoiceState()
        } catch (error: Exception) {
            bubble = null
            reportOverlayFailure("无法显示助手悬浮入口", error)
        }
    }

    private fun revealBall(label: FrameLayout, layout: WindowManager.LayoutParams, bounds: Rect) {
        val size = dp(56)
        docked = false
        layout.x = bounds.left + OverlayEdgeGeometry.revealedX(dockLeft, bounds.width(), size, dp(16))
        layout.y += (layout.height - size) / 2
        layout.width = size
        layout.height = size
        clampBall(layout, bounds)
        positionX = layout.x
        positionY = layout.y
        renderDock(label)
    }

    private fun renderDock(label: FrameLayout) {
        label.getChildAt(0).visibility = if (docked) View.GONE else View.VISIBLE
        val p = AssistantNativeTheme.palette(overlayContext)
        val shape = GradientDrawable().apply {
            this.shape = GradientDrawable.OVAL
            setColor(p.cardSurface)
            setStroke(dp(1), p.hairline)
        }
        // 只缩窄可见把手，48dp × 64dp 的触控区域保持不变。
        val gripX = if (dockLeft) 8 else 36
        label.background = if (docked) android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT) else shape
        label.foreground = if (docked) GradientDrawable().apply {
            setColor(p.primary)
            cornerRadius = dp(2).toFloat()
        }.let { InsetDrawable(it, dp(gripX), dp(11), dp(44 - gripX), dp(11)) } else null
        // 头像铺满整个圆形热区，不再留出白色描边内圈；阴影与描边仍由外层圆形背景提供。
        label.setPadding(0, 0, 0, 0)
        label.clipToOutline = !docked
        label.elevation = if (docked) 0f else dp(4).toFloat()
        label.contentDescription = if (docked) "助手已收起，向屏幕内滑动或轻点展开" else "AI 助手，轻点打开，拖到边缘收起"
        if (Build.VERSION.SDK_INT >= 29) {
            label.post {
                // 仅让可见把手区域接收侧滑，保留其余系统返回手势。
                label.systemGestureExclusionRects = if (docked) {
                    listOf(Rect(dp(gripX), dp(11), dp(gripX + 4), label.height - dp(11)))
                } else emptyList()
            }
        }
    }

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        if (captureActive) {
            repositionCaptureCapsule()
            return
        }
        val shown = bubble != null
        val reopen = menu != null
        val panel = menu as? AssistantOverlayPanel
        val chatting = panel?.inConversation == true
        removeBubble()
        if (shown) showBubble()
        if (shown && reopen) {
            (bubble?.layoutParams as? WindowManager.LayoutParams)?.let {
                when {
                    chatting -> showPanel(it)
                    else -> showMenu(it)
                }
            }
        }
    }

    private fun dp(value: Int): Int = (value * overlayContext.resources.displayMetrics.density + .5f).toInt()

    private fun useScreenCoordinates(params: WindowManager.LayoutParams) {
        params.gravity = Gravity.TOP or Gravity.LEFT
        params.flags = params.flags or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
        params.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING
        if (Build.VERSION.SDK_INT >= 30) {
            params.fitInsetsTypes = 0
            params.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        } else if (Build.VERSION.SDK_INT >= 28) {
            params.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    @Suppress("DEPRECATION")
    private fun safeFrame(withIme: Boolean = false): Rect {
        val wm = requireNotNull(windowManager)
        if (Build.VERSION.SDK_INT >= 30) {
            val metrics = wm.currentWindowMetrics
            val insets = metrics.windowInsets
            val bars = insets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
            val keyboard = if (withIme) insets.getInsets(WindowInsets.Type.ime()).bottom else 0
            return Rect(bars.left, bars.top, metrics.bounds.width() - bars.right,
                metrics.bounds.height() - maxOf(bars.bottom, keyboard)).also { frame ->
                // 某些输入法只向获得焦点的窗口报告可视区域，而不是向 WindowContext 报告。
                if (withIme) (menu ?: requestBubble ?: bubble)?.takeIf { it.isAttachedToWindow }?.let { view ->
                    val visible = Rect().also(view::getWindowVisibleDisplayFrame)
                    if (!visible.isEmpty) frame.intersect(visible)
                }
            }
        }
        val real = android.util.DisplayMetrics().also { wm.defaultDisplay.getRealMetrics(it) }
        val bounds = Rect(0, 0, real.widthPixels, real.heightPixels)
        val view = if (withIme) menu ?: requestBubble ?: bubble else bubble
        view?.takeIf { it.isAttachedToWindow }?.let {
            val visible = Rect().also(it::getWindowVisibleDisplayFrame)
            if (!visible.isEmpty) bounds.intersect(visible)
        }
        return bounds
    }

    private fun clampBall(params: WindowManager.LayoutParams, frame: Rect) {
        params.x = params.x.coerceIn(frame.left, maxOf(frame.left, frame.right - params.width))
        params.y = params.y.coerceIn(frame.top, maxOf(frame.top, frame.bottom - params.height))
    }

    private fun openAssistant(missionId: String? = null) {
        try {
            startActivity(MainActivity.assistantIntent(this, missionId))
            removeMenu()
        } catch (error: Exception) {
            reportOverlayFailure("无法打开任务或会话", error)
        }
    }

    /** 圆形菜单的“待处理 N”入口：直接展开面板查看摘要，不进入系统会话。 */
    private fun openPendingPanel() {
        if (menu is AssistantOverlayPanel) return
        val layout = bubble?.layoutParams as? WindowManager.LayoutParams ?: return
        removeMenu()
        showPanel(layout, pendingOnly = true)
    }

    /** 摘要只负责角标及已经打开的面板。主动展示统一由 presentRequest 接收。 */
    private fun updatePendingSummary(summary: Map<*, *>) {
        val assistantChatVisible = summary["assistantChatVisible"] == true
        val count = summary["pendingCount"] as? Int ?: 0
        val requests = (summary["pendingRequests"] as? List<*>)
            ?.filterIsInstance<Map<*, *>>()
            ?.filter { it["status"] in setOf("pending", "submitting", "executing") }
            ?: emptyList()
        pendingRequests = requests
        updatePendingBadge(count)
        val panel = menu as? AssistantOverlayPanel
        panel?.pendingSummary(summary)

        if ((requests.isEmpty() || assistantChatVisible) && panel?.showingPendingOnly == true) {
            removeMenu(animate = true)
        }
    }

    private fun showMenu(bubbleLayout: WindowManager.LayoutParams) {
        if (menu != null) return
        dismissPresentedRequest()
        flushClosingMenu()
        if (docked) {
            val label = bubble ?: return
            revealBall(label, bubbleLayout, safeFrame())
            windowManager?.updateViewLayout(label, bubbleLayout)
        }
        val ball = OverlayPanelPlacement.Box(
            bubbleLayout.x,
            bubbleLayout.y,
            bubbleLayout.x + bubbleLayout.width,
            bubbleLayout.y + bubbleLayout.height,
        )
        val frame = safeFrame()
        val primaryCount = AssistantOverlayQuickMenu.primaryActions.size + if (pendingCount > 0) 1 else 0
        val placement = AssistantOverlayQuickMenu.place(
            OverlayPanelPlacement.Box(frame.left, frame.top, frame.right, frame.bottom),
            ball,
            primaryCount,
            ::dp,
        ) ?: return showPanel(bubbleLayout, toolsAvailable = false)
        val quick = AssistantOverlayQuickMenu(
            overlayContext,
            placement,
            menuMotionDuration(),
            onText = ::openChat,
            onCall = ::openCall,
            onCapture = { beginCaptureSession(CaptureOrigin.QuickActions) },
            onOpen = { openAssistant() },
            onUsage = ::toggleUsage,
            onClose = ::closeOverlay,
            usageTitle = ::usageTitle,
            pendingCount = { pendingCount },
            onPending = ::openPendingPanel,
        )
        val params = WindowManager.LayoutParams(
            placement.window.width,
            placement.window.height,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            useScreenCoordinates(this)
            x = placement.window.left
            y = placement.window.top
        }
        try {
            windowManager?.addView(quick, params)
            menu = quick
            menuParams = params
        } catch (error: Exception) {
            reportOverlayFailure("无法显示助手操作菜单", error)
        }
    }

    private fun showPanel(
        bubbleLayout: WindowManager.LayoutParams,
        toolsAvailable: Boolean = true,
        pendingOnly: Boolean = false,
        expectedDraftKey: String? = null,
        afterLoad: (() -> Unit)? = null,
    ) {
        if (menu is AssistantOverlayPanel) return
        dismissPresentedRequest()
        if (menu != null) removeMenu()
        flushClosingMenu()
        if (docked) {
            val label = bubble ?: return
            revealBall(label, bubbleLayout, safeFrame())
            windowManager?.updateViewLayout(label, bubbleLayout)
        }
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            useScreenCoordinates(this)
        }
        var panelRef: AssistantOverlayPanel? = null
        val panel = AssistantOverlayPanel(
            overlayContext,
            onCapture = {
                // 来源由发起动作时绑定，不依赖恢复时“当前打开的是什么”。
                beginCaptureSession(CaptureOrigin.Conversation(panelRef?.draftKey()))
            },
            onVoice = ::openVoice,
            onOpen = { openAssistant() },
            onMission = ::openAssistant,
            onTools = if (toolsAvailable) ::returnToQuickMenu else null,
            onRecord = { id ->
                try { startActivity(MainActivity.assistantIntent(this, recordId = id)); removeMenu() }
                catch (_: Exception) { (menu as? AssistantOverlayPanel)?.showError("无法打开记录") }
            },
            enableIme = {
                params.flags = params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
                menu?.let { windowManager?.updateViewLayout(it, params) }
            },
            onOpenPendingRequest = { id ->
                removeMenu()
                AssistantWorkspaceHost.requestPendingOpen(id)
            },
            onActPendingRequest = { id, version, action, actionId, optionId, text ->
                val args = mutableMapOf<String, Any?>(
                    "requestId" to id,
                    "requestVersion" to version,
                    "action" to action,
                )
                if (actionId != null) args["actionId"] = actionId
                if (optionId != null) args["input"] = mapOf("optionId" to optionId)
                if (text != null) args["input"] = mapOf("text" to text)
                AssistantWorkspaceHost.call(
                    "actPendingRequest",
                    args,
                    failure = { panelRef?.showError(it) },
                ) { response ->
                    val result = response as? Map<*, *> ?: return@call
                    when (result["status"] as? String) {
                        "opened" -> {
                            removeMenu()
                            AssistantWorkspaceHost.requestPendingOpen(id)
                        }
                        "stale" -> panelRef?.showError("请求已更新，请重新查看")
                        "retryable", "unsupported" -> panelRef?.showError(
                            result["message"] as? String ?: "待处理操作未完成，请重试",
                        )
                    }
                }
            },
            onDismissPanel = { removeMenu(animate = true) },
            pendingOnly = pendingOnly,
        )
        panelRef = panel
        panel.expectDraft(expectedDraftKey) {
            // 原会话已切换时不恢复无关会话，也不显示矩形工具首页，只回到主球并提示。
            if (menu === panel) removeMenu()
            showBubble()
            Toast.makeText(this, "原会话已切换，截图已保存在发起时的草稿", Toast.LENGTH_SHORT).show()
        }
        try {
            if (!placePanel(panel, params, bubbleLayout)) return
            windowManager?.addView(panel, params)
            menu = panel
            menuParams = params
            trackOverlayBounds(panel, params) { placePanel(panel, params, bubbleLayout) }
            animatePanelIn(panel)
            pendingPanelAction = afterLoad
            loadPanel(panel)
        } catch (error: Exception) {
            if (menu === panel) removeMenu()
            reportOverlayFailure("无法显示助手对话", error)
        }
    }

    /** 聊天与提问窗口都随内容、键盘和安全区变化重新定位，避免在测量回调中直接改窗口。 */
    private fun trackOverlayBounds(view: View, params: WindowManager.LayoutParams, place: () -> Boolean) {
        var queued = false
        fun reposition() {
            if (queued) return
            queued = true
            view.postOnAnimation {
                queued = false
                if (menu !== view && requestBubble !== view) return@postOnAnimation
                val oldX = params.x
                val oldY = params.y
                val oldWidth = params.width
                if (place() && (params.x != oldX || params.y != oldY || params.width != oldWidth)) {
                    windowManager?.updateViewLayout(view, params)
                }
            }
        }
        view.viewTreeObserver.addOnGlobalLayoutListener { reposition() }
        view.setOnApplyWindowInsetsListener { target, insets ->
            reposition()
            target.onApplyWindowInsets(insets)
        }
    }

    private fun returnToQuickMenu() {
        val layout = bubbleLayout() ?: return
        removeMenu()
        showMenu(layout)
    }

    private fun openChat() {
        (bubble?.layoutParams as? WindowManager.LayoutParams)?.let { showPanel(it) }
    }

    private fun loadPanel(panel: AssistantOverlayPanel) {
        panel.load {
            if (menu === panel) {
                pendingPanelAction?.also {
                    pendingPanelAction = null
                    it()
                }
            }
        }
    }

    /**
     * 语音入口直接生成票据并启动录音 Activity，不再先建立矩形工具首页。
     * 录制权限、准备/转写状态由 AssistantOverlayVoiceActivity 自己处理，服务不申请权限。
     */
    private fun openVoice() {
        if (voiceStatus != null) {
            Toast.makeText(this, "应用内语音正在进行，请先结束当前语音", Toast.LENGTH_SHORT).show()
            return
        }
        val ticket = UUID.randomUUID().toString()
        voiceTicket = ticket
        val panel = menu as? AssistantOverlayPanel
        panel?.hideKeyboard()
        // 从圆形动作发起时收起动作层直接进入录音；已有会话面板保留原会话供 voiceDone 回填。
        if (panel == null) removeMenu()
        try {
            startActivity(Intent(this, AssistantOverlayVoiceActivity::class.java)
                .putExtra(AssistantOverlayVoiceActivity.EXTRA_TICKET, ticket)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (error: Exception) {
            voiceTicket = null
            Log.e(TAG, "无法打开录音界面", error)
            if (panel != null) panel.showError("无法打开录音，请使用文字输入")
            else Toast.makeText(this, "无法打开录音，请使用文字输入", Toast.LENGTH_SHORT).show()
        }
    }

    private fun applyCallState(state: Map<*, *>?) {
        val previous = callState
        callState = state
        if (state == null) return
        val phase = (state["phase"] as? String)?.lowercase()
        val previousPhase = (previous?.get("phase") as? String)?.lowercase()
        val ended = phase == "idle" || phase == "ended"
        if (ended && menu is AssistantOverlayCallPanel &&
            previousPhase != null && previousPhase != "idle" && previousPhase != "ended") {
            removeMenu()
            return
        }
        (menu as? AssistantOverlayCallPanel)?.render(state)
    }

    private fun openCall() {
        val ball = bubble?.layoutParams as? WindowManager.LayoutParams ?: return
        removeMenu()
        val panel = AssistantOverlayCallPanel(
            overlayContext,
            onMute = { muted ->
                AssistantWorkspaceHost.call("callSetMuted", mapOf("muted" to muted),
                    failure = { showCallError(it) })
            },
            onSpeaker = { speaker ->
                AssistantWorkspaceHost.call("callSetSpeaker", mapOf("speaker" to speaker),
                    failure = { showCallError(it) })
            },
            onStopReply = {
                AssistantWorkspaceHost.call("callStopReply", failure = { showCallError(it) })
            },
            onHangUp = {
                AssistantWorkspaceHost.call("callHangup", failure = { showCallError(it) }) {
                    removeMenu()
                }
            },
            onResize = { menu?.post { repositionCallPanel() } },
            onDismiss = { removeMenu() },
        )
        val frame = safeFrame().apply { inset(dp(8), dp(8)) }
        val slot = OverlayPanelPlacement.choose(
            OverlayPanelPlacement.Box(frame.left, frame.top, frame.right, frame.bottom),
            OverlayPanelPlacement.Box(ball.x, ball.y, ball.x + ball.width, ball.y + ball.height),
            dp(AssistantNativeTheme.overlayCallPanelWidth), dp(240), dp(10),
        ) ?: return
        panel.availableHeight = slot.height
        val params = WindowManager.LayoutParams(
            slot.width, WindowManager.LayoutParams.WRAP_CONTENT, windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            useScreenCoordinates(this)
            x = slot.x
            y = slot.y(dp(180))
        }
        try {
            windowManager?.addView(panel, params)
            menu = panel
            menuParams = params
            callState?.let { panel.render(it) }
            panel.post { repositionCallPanel() }
            val phase = (callState?.get("phase") as? String)?.lowercase()
            if (phase == null || phase in setOf("idle", "ended", "error", "failed")) {
                startActivity(Intent(this, AssistantVoiceCallStartActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
        } catch (error: Exception) {
            reportOverlayFailure("无法启动语音通话", error)
        }
    }

    private fun showCallError(message: String) {
        applyCallState(mapOf("phase" to "error", "error" to message))
    }

    private fun repositionCallPanel() {
        val panel = menu as? AssistantOverlayCallPanel ?: return
        val params = menuParams ?: return
        val ball = bubble?.layoutParams as? WindowManager.LayoutParams ?: return
        val frame = safeFrame().apply { inset(dp(8), dp(8)) }
        val slot = OverlayPanelPlacement.choose(
            OverlayPanelPlacement.Box(frame.left, frame.top, frame.right, frame.bottom),
            OverlayPanelPlacement.Box(ball.x, ball.y, ball.x + ball.width, ball.y + ball.height),
            dp(AssistantNativeTheme.overlayCallPanelWidth), dp(240), dp(10),
        ) ?: return
        panel.availableHeight = slot.height
        panel.measure(View.MeasureSpec.makeMeasureSpec(slot.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(slot.height, View.MeasureSpec.AT_MOST))
        params.width = slot.width
        params.x = slot.x
        params.y = slot.y(panel.measuredHeight)
        runCatching { windowManager?.updateViewLayout(panel, params) }
    }

    /**
     * 语音票据成功后回到原草稿的对话输入区。
     * 只接受本服务发出的票据；面板内由面板校验草稿仍是当前会话，避免迟到结果写到其它草稿。
     */
    private fun onVoiceDone(ticket: String, draftKey: String) {
        val expected = voiceTicket ?: return
        if (expected != ticket) return
        voiceTicket = null
        if (active !== this) return
        val panel = menu as? AssistantOverlayPanel
        if (panel != null) {
            panel.showVoiceDraft(draftKey)
            return
        }
        showBubble()
        bubbleLayout()?.let { layout ->
            showPanel(layout, afterLoad = {
                (menu as? AssistantOverlayPanel)?.showVoiceDraft(draftKey)
            })
        }
    }

    private fun openUsageSettings() {
        try {
            startActivity(
                Intent(this, AssistantUsageAccessActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (error: Exception) {
            Log.e(TAG, "无法打开应用使用情况设置", error)
            Toast.makeText(this, "无法打开应用使用情况设置", Toast.LENGTH_SHORT).show()
        }
    }

    private fun usageTitle(): String {
        val status = AssistantUsageMonitorService.status(this)
        return when {
            status["enabled"] != true -> "未开启"
            status["paused"] == true -> "已暂停"
            status["granted"] != true -> "待授权"
            status["running"] == true -> "监督中"
            else -> "已开启"
        }
    }

    private fun toggleUsage() {
        val status = AssistantUsageMonitorService.status(this)
        if (status["enabled"] != true) {
            AssistantUsageMonitorService.configure(this, mapOf("enabled" to true))
            if (status["granted"] != true) openUsageSettings()
            (menu as? AssistantOverlayQuickMenu)?.refresh()
            return
        }
        if (status["granted"] != true) {
            openUsageSettings()
            return
        }
        AssistantUsageMonitorService.configure(this, mapOf("paused" to (status["paused"] != true)))
        (menu as? AssistantOverlayQuickMenu)?.refresh()
    }

    /** 悬浮球旁的资源点代表当前草稿中仍未发送的附件数量。 */
    private fun updateAttachmentIndicator(count: Int) {
        pendingAttachmentCount = count.coerceAtLeast(0)
        if (pendingAttachmentCount <= 0 || bubble == null) {
            removeAttachmentIndicator()
            return
        }
        val indicator = attachmentIndicator ?: createAttachmentIndicator().also {
            attachmentIndicator = it
            try {
                windowManager?.addView(it, attachmentIndicatorParams)
            } catch (error: Exception) {
                Log.w(TAG, "无法显示附件资源点", error)
                attachmentIndicator = null
                attachmentIndicatorParams = null
                return
            }
        }
        val countLabel = indicator.getChildAt(1) as? TextView
        countLabel?.text = if (pendingAttachmentCount > 9) "9+" else pendingAttachmentCount.toString()
        indicator.contentDescription = "待发送附件 $pendingAttachmentCount 个，点按打开悬浮聊天"
        positionAttachmentIndicator()
        val name = getSharedPreferences(PREFS, MODE_PRIVATE).getString("persona_name", "书祺") ?: "书祺"
        bubble?.contentDescription = if (pendingAttachmentCount > 0) {
            "$name，AI 助手，待发送附件 $pendingAttachmentCount 个"
        } else "$name，AI 助手"
    }

    private fun createAttachmentIndicator(): LinearLayout {
        val p = AssistantNativeTheme.palette(overlayContext)
        val indicator = LinearLayout(overlayContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            isClickable = true
            isFocusable = true
            background = AssistantNativeTheme.clickableSurface(
                overlayContext,
                p.primarySoft,
                AssistantNativeTheme.radiusXxl,
            )
            elevation = dp(3).toFloat()
            setPadding(dp(5), 0, dp(5), 0)
            setOnClickListener { if (pendingAttachmentCount > 0) openChat() }
        }
        indicator.addView(ImageView(overlayContext).apply {
            setImageResource(R.drawable.assistant_attachment)
            imageTintList = ColorStateList.valueOf(p.primary)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(dp(15), dp(15)))
        indicator.addView(TextView(overlayContext).apply {
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, 11f)
            setTextColor(p.primary)
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            includeFontPadding = false
            gravity = Gravity.CENTER
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(2) })
        val width = dp(36)
        val height = dp(24)
        attachmentIndicatorParams = WindowManager.LayoutParams(
            width,
            height,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply { useScreenCoordinates(this) }
        return indicator
    }

    private fun positionAttachmentIndicator() {
        val indicator = attachmentIndicator ?: return
        val params = attachmentIndicatorParams ?: return
        val ball = bubble?.layoutParams as? WindowManager.LayoutParams ?: return
        if (pendingAttachmentCount <= 0) {
            removeAttachmentIndicator()
            return
        }
        val frame = safeFrame()
        val gap = dp(5)
        val centeredX = ball.x + (ball.width - params.width) / 2
        var x = centeredX
        var y = ball.y - params.height - gap
        if (y < frame.top) y = ball.y + ball.height + gap
        x = x.coerceIn(frame.left, maxOf(frame.left, frame.right - params.width))
        y = y.coerceIn(frame.top, maxOf(frame.top, frame.bottom - params.height))
        params.x = x
        params.y = y
        try {
            windowManager?.updateViewLayout(indicator, params)
        } catch (_: Exception) {
            removeAttachmentIndicator()
        }
    }

    private fun removeAttachmentIndicator() {
        attachmentIndicator?.let { view ->
            try { windowManager?.removeView(view) } catch (_: Exception) { }
        }
        attachmentIndicator = null
        attachmentIndicatorParams = null
    }

    private fun refreshUsageViews() {
        (menu as? AssistantOverlayQuickMenu)?.refresh()
    }

    private val captureActive: Boolean get() = captureTicket != null

    private enum class CaptureMode { Single, Selection, LongFirst, LongNext }

    private fun beginCaptureSession(origin: CaptureOrigin) {
        if (captureTicket != null || captureBusy) return
        captureBusy = true
        AssistantWorkspaceHost.call(
            "beginCapture",
            failure = { message ->
                captureBusy = false
                (menu as? AssistantOverlayPanel)?.showError(message)
                    ?: Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
            },
        ) { value ->
            captureBusy = false
            val map = value as? Map<*, *>
            val ticket = (map?.get("ticket") as? String) ?: (value as? String)
            if (ticket == null) return@call
            if (active !== this) {
                AssistantWorkspaceHost.call("cancelCapture", mapOf("ticket" to ticket), failure = {})
                return@call
            }
            val remaining = (map?.get("remaining") as? Number)?.toInt()
                ?: AssistantCaptureCapsuleView.MAX_IMAGES
            val remainingBytes = (map?.get("remainingBytes") as? Number)?.toLong()
                ?: MAX_TOTAL_CAPTURE_BYTES
            if (remaining <= 0) {
                AssistantWorkspaceHost.call("cancelCapture", mapOf("ticket" to ticket), failure = {})
                Toast.makeText(this, "每条消息最多添加 12 个附件", Toast.LENGTH_SHORT).show()
                return@call
            }
            captureTicket = ticket
            captureOrigin = origin
            captureRemaining = remaining.coerceAtMost(AssistantCaptureCapsuleView.MAX_IMAGES)
            captureRemainingBytes = remainingBytes.coerceAtLeast(0L)
            captureFiles.clear()
            longReset()
            captureGeneration++
            captureBusy = false
            removeBubble()
            showCaptureCapsule()
        }
    }

    private fun showCaptureCapsule() {
        if (captureTicket == null) return
        val existing = captureCapsule
        if (existing != null && existing.isAttachedToWindow) {
            updateCaptureCapsule()
            return
        }
        val view = AssistantCaptureCapsuleView(
            overlayContext,
            onCapture = { requestScreenshot(CaptureMode.Single) },
            onSelect = { requestScreenshot(CaptureMode.Selection) },
            onLong = { if (!longActive && !captureBusy) requestScreenshot(CaptureMode.LongFirst) },
            onPreview = { openCapturePreview() },
            onUndo = { undoLastCapture() },
            onDone = { finishCaptureBatch() },
            onCancel = { cancelCaptureBatch(restore = true) },
            onJoinNext = { if (longActive && !captureBusy) requestScreenshot(CaptureMode.LongNext) },
            onLongUndo = { undoLongFrame() },
            onLongDone = { finishLongCapture() },
            onLongCancel = { cancelLongCapture() },
        )
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply { useScreenCoordinates(this) }
        view.measure(
            View.MeasureSpec.makeMeasureSpec(dp(360), View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val frame = safeFrame().apply { inset(dp(8), dp(8)) }
        val width = view.measuredWidth.coerceAtLeast(dp(200))
        val height = view.measuredHeight.coerceAtLeast(dp(76))
        val startX = if (positionX >= 0) positionX else frame.right - width - dp(12)
        val startY = if (positionY >= 0) positionY else frame.top + frame.height() / 3
        params.x = startX.coerceIn(frame.left, maxOf(frame.left, frame.right - width))
        params.y = startY.coerceIn(frame.top, maxOf(frame.top, frame.bottom - height))
        var downX = 0f
        var downY = 0f
        var originX = 0
        var originY = 0
        view.setDragTouchListener { _, event ->
            val layout = captureCapsuleParams ?: params
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    originX = layout.x
                    originY = layout.y
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val bounds = safeFrame().apply { inset(dp(8), dp(8)) }
                    val capsule = captureCapsule ?: return@setDragTouchListener true
                    val w = if (layout.width > 0) layout.width else capsule.width
                    val h = if (layout.height > 0) layout.height else capsule.height
                    layout.x = (originX + (event.rawX - downX).toInt())
                        .coerceIn(bounds.left, maxOf(bounds.left, bounds.right - w))
                    layout.y = (originY + (event.rawY - downY).toInt())
                        .coerceIn(bounds.top, maxOf(bounds.top, bounds.bottom - h))
                    runCatching { windowManager?.updateViewLayout(capsule, layout) }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    // 可拖动、可贴边：靠近左右边界时吸附到安全边。
                    val capsule = captureCapsule
                    if (capsule != null) {
                        val bounds = safeFrame().apply { inset(dp(8), dp(8)) }
                        val w = if (layout.width > 0) layout.width else capsule.width
                        val margin = dp(18)
                        if (layout.x - bounds.left <= margin) {
                            layout.x = bounds.left
                        } else if (bounds.right - (layout.x + w) <= margin) {
                            layout.x = bounds.right - w
                        }
                        runCatching { windowManager?.updateViewLayout(capsule, layout) }
                    }
                    true
                }
                else -> false
            }
        }
        try {
            windowManager?.addView(view, params)
            captureCapsule = view
            captureCapsuleParams = params
            updateCaptureCapsule()
        } catch (error: Exception) {
            Log.e(TAG, "无法显示截图工具栏", error)
            Toast.makeText(this, "无法显示截图工具栏", Toast.LENGTH_SHORT).show()
            cancelCaptureBatch(restore = true)
        }
    }

    private fun updateCaptureCapsule() {
        val view = captureCapsule ?: return
        if (longActive) {
            view.renderLongState(
                count = longFrames.size.coerceAtLeast(1),
                canUndo = longFrames.size > 1,
                busy = captureBusy,
            )
        } else {
            view.renderBatch(
                count = captureFiles.size,
                canUndo = captureFiles.isNotEmpty(),
                remaining = captureRemaining,
                busy = captureBusy,
            )
        }
    }

    private fun setCapsuleVisible(visible: Boolean) {
        captureCapsule?.visibility = if (visible) View.VISIBLE else View.INVISIBLE
    }

    private fun repositionCaptureCapsule() {
        val view = captureCapsule ?: return
        val params = captureCapsuleParams ?: return
        if (!view.isAttachedToWindow) return
        val frame = safeFrame().apply { inset(dp(8), dp(8)) }
        val w = if (params.width > 0) params.width else view.width
        val h = if (params.height > 0) params.height else view.height
        params.x = params.x.coerceIn(frame.left, maxOf(frame.left, frame.right - w))
        params.y = params.y.coerceIn(frame.top, maxOf(frame.top, frame.bottom - h))
        runCatching { windowManager?.updateViewLayout(view, params) }
    }

    private fun removeCaptureCapsule() {
        captureCapsule?.let { view ->
            runCatching { windowManager?.removeView(view) }
        }
        captureCapsule = null
        captureCapsuleParams = null
    }

    private fun requestScreenshot(mode: CaptureMode) {
        if (captureTicket == null || captureBusy) return
        if (!longActive && captureFiles.size >= captureRemaining) {
            Toast.makeText(this, "本批最多还能加入 $captureRemaining 张截图", Toast.LENGTH_SHORT).show()
            return
        }
        if (mode == CaptureMode.LongFirst && captureFiles.size >= captureRemaining) return
        if (mode == CaptureMode.LongNext) {
            if (!longActive || longFrames.isEmpty()) return
            if (longFrames.size >= AssistantCaptureCapsuleView.MAX_LONG_SCREENS) {
                Toast.makeText(this, "长截图已采集满 12 屏，请完成后再继续", Toast.LENGTH_SHORT).show()
                return
            }
        }
        val generation = captureGeneration
        withProjection {
            if (generation != captureGeneration || captureTicket == null) return@withProjection
            captureBusy = true
            updateCaptureCapsule()
            // 截图瞬间隐藏自身胶囊与悬浮界面，等待新画面生成后再取图。
            setCapsuleVisible(false)
            mainHandler.postDelayed({
                if (generation != captureGeneration || captureTicket == null) return@postDelayed
                AssistantScreenCaptureService.captureFrame { bitmap ->
                    if (generation != captureGeneration || captureTicket == null) {
                        bitmap?.recycle()
                        return@captureFrame
                    }
                    if (mode == CaptureMode.Selection) {
                        // 选区编辑进入全屏 Activity，胶囊在返回后恢复。
                    } else {
                        setCapsuleVisible(true)
                    }
                    if (bitmap == null) {
                        setCapsuleVisible(true)
                        captureBusy = false
                        updateCaptureCapsule()
                        Toast.makeText(this, "暂未获取到可截取的画面，请重试", Toast.LENGTH_SHORT).show()
                        return@captureFrame
                    }
                    handleCapturedBitmap(mode, bitmap, generation)
                }
            }, HIDE_BEFORE_CAPTURE_MS)
        }
    }

    private fun withProjection(action: () -> Unit) {
        if (AssistantScreenCaptureService.ready) {
            action()
            return
        }
        if (pendingProjectionAction != null || pendingAuthorization) return
        captureBusy = true
        updateCaptureCapsule()
        pendingAuthorization = true
        pendingProjectionAction = action
        AssistantScreenCaptureService.awaitAuthorization(
            onReady = {
                pendingAuthorization = false
                captureBusy = false
                val next = pendingProjectionAction
                pendingProjectionAction = null
                if (active === this && next != null) next() else updateCaptureCapsule()
            },
            onFailed = { message ->
                pendingAuthorization = false
                captureBusy = false
                pendingProjectionAction = null
                if (active === this) {
                    updateCaptureCapsule()
                    setCapsuleVisible(true)
                    Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
                }
            },
        )
        try {
            startActivity(
                Intent(this, AssistantCaptureConsentActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (error: Exception) {
            AssistantScreenCaptureService.failAuthorization("无法打开系统截屏授权")
        }
    }

    private fun handleCapturedBitmap(mode: CaptureMode, bitmap: Bitmap, generation: Int) {
        when (mode) {
            CaptureMode.Single -> saveCapturedBitmap(bitmap, generation)
            CaptureMode.Selection -> {
                AssistantCaptureConsentActivity.presentEditor(this, bitmap) { cropped ->
                    if (generation != captureGeneration || captureTicket == null) {
                        cropped?.recycle()
                        return@presentEditor
                    }
                    if (cropped == null) {
                        captureBusy = false
                        setCapsuleVisible(true)
                        updateCaptureCapsule()
                    } else {
                        saveCapturedBitmap(cropped, generation)
                    }
                }
            }
            CaptureMode.LongFirst -> {
                val scaled = LongCaptureVerifier.scaleToWidth(bitmap, longTargetWidth(bitmap.width))
                if (scaled !== bitmap) bitmap.recycle()
                longReset()
                longFrames.add(scaled)
                longActive = true
                captureBusy = false
                setCapsuleVisible(true)
                updateCaptureCapsule()
                Toast.makeText(this, "已截取首屏，滑动页面后点“接下一屏”", Toast.LENGTH_SHORT).show()
            }
            CaptureMode.LongNext -> {
                val scaled = LongCaptureVerifier.scaleToWidth(bitmap, longTargetWidth(bitmap.width))
                if (scaled !== bitmap) bitmap.recycle()
                val previous = longFrames.lastOrNull()
                val baseJoins = longJoins.toList()
                val baseFrames = longFrames.toList()
                if (previous == null) {
                    scaled.recycle()
                    longReset()
                    captureBusy = false
                    updateCaptureCapsule()
                    return
                }
                fileReader.execute {
                    var error: String? = null
                    var join: LongCaptureMatcher.Join? = null
                    try {
                        if (scaled.width != previous.width || scaled.height != previous.height) {
                            throw IllegalStateException("屏幕方向或尺寸已改变，请结束本段后重新截图")
                        }
                        val candidate = LongCaptureVerifier.match(previous, scaled)
                        val framesPreview = baseFrames + scaled
                        val joinsPreview = baseJoins + candidate
                        val height = LongCaptureVerifier.outputHeight(framesPreview, joinsPreview)
                        if (height > MAX_LONG_CAPTURE_HEIGHT) {
                            throw IllegalStateException("长截图已达高度上限，请完成后分段提问")
                        }
                        if (scaled.width.toLong() * height * 4 > longMemoryBudget()) {
                            throw IllegalStateException("长截图占用内存较多，请先完成")
                        }
                        join = candidate
                    } catch (failure: Exception) {
                        error = failure.message ?: "无法可靠拼接，请少滚动一些并保留上一屏的部分内容"
                    }
                    mainHandler.post {
                        if (generation != captureGeneration || captureTicket == null) {
                            scaled.recycle()
                            return@post
                        }
                        setCapsuleVisible(true)
                        captureBusy = false
                        if (error != null || join == null) {
                            scaled.recycle()
                            updateCaptureCapsule()
                            Toast.makeText(
                                this,
                                error ?: "无法可靠拼接，请重新采集",
                                Toast.LENGTH_SHORT,
                            ).show()
                        } else {
                            longJoins.add(join!!)
                            longFrames.add(scaled)
                            updateCaptureCapsule()
                        }
                    }
                }
            }
        }
    }

    private fun saveCapturedBitmap(bitmap: Bitmap, generation: Int) {
        val ticket = captureTicket
        if (ticket == null) {
            bitmap.recycle()
            return
        }
        if (captureFiles.size >= captureRemaining) {
            bitmap.recycle()
            captureBusy = false
            setCapsuleVisible(true)
            updateCaptureCapsule()
            Toast.makeText(this, "每条消息最多添加 12 个附件", Toast.LENGTH_SHORT).show()
            return
        }
        val usedBytes = captureFiles.sumOf { it.length() }
        fileReader.execute {
            var file: File? = null
            var error: String? = null
            try {
                val root = File(cacheDir, MainActivity.ASSISTANT_CAPTURE_DIR)
                val tenant = File(root, ticket).apply { mkdirs() }
                val output = File(tenant, "shot-${UUID.randomUUID()}.jpg")
                writeCompressed(bitmap, output)
                if (output.length() > MainActivity.MAX_ASSISTANT_CAPTURE_BYTES) {
                    output.delete()
                    throw IllegalStateException("单张截图不能超过 4 MiB，请缩小选区后重试")
                }
                if (usedBytes + output.length() > captureRemainingBytes) {
                    output.delete()
                    throw IllegalStateException("本条消息附件合计不能超过 24 MiB")
                }
                file = output
            } catch (failure: Exception) {
                error = failure.message ?: "截图保存失败，请重试"
            } finally {
                bitmap.recycle()
            }
            mainHandler.post {
                if (generation != captureGeneration || captureTicket == null) {
                    file?.delete()
                    return@post
                }
                captureBusy = false
                setCapsuleVisible(true)
                if (file == null) {
                    updateCaptureCapsule()
                    Toast.makeText(this, error ?: "截图保存失败，请重试", Toast.LENGTH_SHORT).show()
                } else {
                    captureFiles.add(file)
                    updateCaptureCapsule()
                }
            }
        }
    }

    private fun writeCompressed(source: Bitmap, file: File) {
        var bitmap = source
        try {
            while (true) {
                val stream = java.io.ByteArrayOutputStream()
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, 85, stream))
                if (stream.size() <= MainActivity.MAX_ASSISTANT_CAPTURE_BYTES) {
                    file.writeBytes(stream.toByteArray())
                    return
                }
                require(bitmap.width > 320) { "截图过大，请分段提问" }
                val next = Bitmap.createScaledBitmap(
                    bitmap,
                    bitmap.width * 3 / 4,
                    maxOf(1, bitmap.height * 3 / 4),
                    true,
                )
                if (bitmap !== source) bitmap.recycle()
                bitmap = next
            }
        } finally {
            if (bitmap !== source) bitmap.recycle()
        }
    }

    private fun undoLastCapture() {
        if (captureBusy || longActive) return
        val removed = captureFiles.removeLastOrNull() ?: return
        removed.delete()
        updateCaptureCapsule()
    }

    private fun openCapturePreview() {
        if (captureBusy) return
        if (longActive) finishLongCapture(previewOnly = true)
        else if (captureFiles.isNotEmpty()) showPreview(captureFiles)
    }

    private fun showPreview(files: List<File>, temporary: Boolean = false) {
        val generation = captureGeneration
        captureBusy = true
        setCapsuleVisible(false)
        AssistantCapturePreviewActivity.present(this, files, temporary) { updated ->
            if (temporary) files.forEach { it.delete() }
            if (generation != captureGeneration || captureTicket == null) return@present
            if (!temporary) {
                captureFiles.clear()
                captureFiles.addAll(updated)
            }
            captureBusy = false
            setCapsuleVisible(true)
            updateCaptureCapsule()
        }
    }

    private fun finishCaptureBatch() {
        if (captureBusy || longActive) return
        val ticket = captureTicket ?: return
        if (captureFiles.isEmpty()) {
            Toast.makeText(this, "请先截图", Toast.LENGTH_SHORT).show()
            return
        }
        captureBusy = true
        updateCaptureCapsule()
        val generation = captureGeneration
        val files = captureFiles.toList()
        fileReader.execute {
            var images: List<ByteArray>? = null
            var error: String? = null
            try {
                images = files.map { file ->
                    file.takeIf {
                        it.exists() && it.length() in 1L..MainActivity.MAX_ASSISTANT_CAPTURE_BYTES
                    }?.readBytes() ?: throw IllegalStateException("截图文件已失效，请重新采集")
                }
            } catch (failure: Exception) {
                error = failure.message ?: "截图读取失败，请重试"
            }
            mainHandler.post {
                if (generation != captureGeneration || captureTicket != ticket) return@post
                val loaded = images
                if (loaded == null) {
                    captureBusy = false
                    updateCaptureCapsule()
                    Toast.makeText(this, error ?: "截图读取失败", Toast.LENGTH_SHORT).show()
                    return@post
                }
                AssistantWorkspaceHost.call(
                    "deliverCapture",
                    mapOf("ticket" to ticket, "images" to loaded),
                    failure = { message ->
                        if (generation != captureGeneration || captureTicket != ticket) return@call
                        captureBusy = false
                        updateCaptureCapsule()
                        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
                    },
                ) { value ->
                    if (generation != captureGeneration || captureTicket != ticket) return@call
                    val result = value as? Map<*, *>
                    if (result?.get("ok") == true) {
                        completeCaptureSession(delivered = true)
                    } else {
                        captureBusy = false
                        updateCaptureCapsule()
                        Toast.makeText(
                            this,
                            (result?.get("message") as? String) ?: "图片未能加入草稿，请调整后重试",
                            Toast.LENGTH_SHORT,
                        ).show()
                    }
                }
            }
        }
    }

    private fun cancelCaptureBatch(restore: Boolean) {
        if (captureBusy) return
        val ticket = captureTicket ?: return
        val origin = captureOrigin
        captureGeneration++
        captureBusy = false
        pendingProjectionAction = null
        pendingAuthorization = false
        longReset()
        removeCaptureCapsule()
        captureFiles.clear()
        File(File(cacheDir, MainActivity.ASSISTANT_CAPTURE_DIR), ticket).deleteRecursively()
        captureTicket = null
        captureOrigin = null
        AssistantWorkspaceHost.call("cancelCapture", mapOf("ticket" to ticket), failure = {})
        AssistantScreenCaptureService.stop(this)
        if (restore) restoreAfterCapture(origin, CaptureOutcome.Cancelled)
    }

    private fun completeCaptureSession(delivered: Boolean) {
        val origin = captureOrigin
        val ticket = captureTicket
        captureGeneration++
        captureBusy = false
        pendingProjectionAction = null
        pendingAuthorization = false
        longReset()
        removeCaptureCapsule()
        captureFiles.clear()
        if (ticket != null) {
            File(File(cacheDir, MainActivity.ASSISTANT_CAPTURE_DIR), ticket).deleteRecursively()
        }
        captureTicket = null
        captureOrigin = null
        AssistantScreenCaptureService.stop(this)
        restoreAfterCapture(origin, if (delivered) CaptureOutcome.Delivered else CaptureOutcome.Cancelled)
    }

    private fun abandonCaptureSession() {
        val ticket = captureTicket
        captureGeneration++
        captureBusy = false
        pendingProjectionAction = null
        pendingAuthorization = false
        longReset()
        removeCaptureCapsule()
        captureFiles.clear()
        if (ticket != null) {
            File(File(cacheDir, MainActivity.ASSISTANT_CAPTURE_DIR), ticket).deleteRecursively()
        }
        captureTicket = null
        captureOrigin = null
        if (ticket != null) {
            AssistantWorkspaceHost.call("cancelCapture", mapOf("ticket" to ticket), failure = {})
        }
        AssistantScreenCaptureService.stop(this)
    }

    private fun restoreAfterCapture(origin: CaptureOrigin?, outcome: CaptureOutcome) {
        if (active !== this) return
        removeMenu()
        showBubble()
        when (val plan = CaptureRestoreRules.plan(origin, outcome)) {
            OverlayRestorePlan.Bubble -> {
                if (origin === CaptureOrigin.QuickActions && outcome == CaptureOutcome.Delivered) {
                    showCaptureHint()
                }
            }
            OverlayRestorePlan.QuickActions -> bubbleLayout()?.let(::showMenu)
            is OverlayRestorePlan.Conversation -> bubbleLayout()?.let { layout ->
                showPanel(layout, expectedDraftKey = plan.draftKey)
            }
            is OverlayRestorePlan.Notice -> bubbleLayout()?.let(::showMenu)
        }
        AssistantWorkspaceHost.call("deliveryChanged", failure = {})
    }

    private fun longReset() {
        for (frame in longFrames) {
            if (!frame.isRecycled) frame.recycle()
        }
        longFrames.clear()
        longJoins.clear()
        longActive = false
    }

    private fun undoLongFrame() {
        if (captureBusy || !longActive || longFrames.size <= 1) return
        longFrames.removeLastOrNull()?.let { if (!it.isRecycled) it.recycle() }
        if (longJoins.isNotEmpty()) longJoins.removeLast()
        updateCaptureCapsule()
    }

    private fun cancelLongCapture() {
        if (captureBusy) return
        longReset()
        updateCaptureCapsule()
    }

    private fun finishLongCapture(previewOnly: Boolean = false) {
        if (captureBusy || !longActive) return
        val ticket = captureTicket ?: return
        if (longFrames.isEmpty()) {
            cancelLongCapture()
            return
        }
        val frames = longFrames.toList()
        val joins = longJoins.toList()
        val generation = captureGeneration
        captureBusy = true
        updateCaptureCapsule()
        setCapsuleVisible(false)
        fileReader.execute {
            var file: File? = null
            var error: String? = null
            var composite: Bitmap? = null
            try {
                val output = if (frames.size == 1) {
                    frames.first().copy(Bitmap.Config.ARGB_8888, false)
                } else {
                    LongCaptureVerifier.compose(frames, joins, longMemoryBudget())
                }
                composite = output
                val root = File(cacheDir, MainActivity.ASSISTANT_CAPTURE_DIR)
                val tenant = File(root, ticket).apply { mkdirs() }
                val target = File(tenant, "long-${UUID.randomUUID()}.jpg")
                writeCompressed(output, target)
                if (target.length() > MainActivity.MAX_ASSISTANT_CAPTURE_BYTES) {
                    target.delete()
                    throw IllegalStateException("长截图不能超过 4 MiB，请减少内容后重试")
                }
                file = target
            } catch (failure: Exception) {
                error = failure.message ?: "长截图合成失败，请重试"
            } finally {
                composite?.let { if (!it.isRecycled) it.recycle() }
            }
            mainHandler.post {
                if (generation != captureGeneration || captureTicket != ticket) {
                    file?.delete()
                    return@post
                }
                captureBusy = false
                setCapsuleVisible(true)
                val created = file
                if (created == null) {
                    updateCaptureCapsule()
                    Toast.makeText(this, error ?: "长截图合成失败", Toast.LENGTH_SHORT).show()
                    return@post
                }
                if (previewOnly) {
                    showPreview(listOf(created), temporary = true)
                    return@post
                }
                if (captureFiles.size >= captureRemaining) {
                    created.delete()
                    updateCaptureCapsule()
                    Toast.makeText(this, "每条消息最多添加 12 个附件", Toast.LENGTH_SHORT).show()
                    return@post
                }
                val used = captureFiles.sumOf { it.length() }
                if (used + created.length() > captureRemainingBytes) {
                    created.delete()
                    updateCaptureCapsule()
                    Toast.makeText(this, "本条消息附件合计不能超过 24 MiB", Toast.LENGTH_SHORT).show()
                    return@post
                }
                captureFiles.add(created)
                longReset()
                updateCaptureCapsule()
            }
        }
    }

    private fun longMemoryBudget(): Long {
        val max = Runtime.getRuntime().maxMemory()
        return (max / 4).coerceIn(32L * 1024L * 1024L, 128L * 1024L * 1024L)
    }

    private fun longTargetWidth(originalWidth: Int): Int {
        val target = if (Runtime.getRuntime().maxMemory() >= 512L * 1024L * 1024L) 1080 else 720
        return minOf(originalWidth, target)
    }

    /**
     * Dart 投递协调器请求在悬浮球旁展示一条结构化问题。返回 shown/deferred/unavailable
     * 作为展示回执：只有真正建立气泡窗口才返回 shown，展示失败由协调器回退系统通知。
     */
    private fun presentRequest(request: Map<*, *>): String {
        if (active !== this || !Settings.canDrawOverlays(this)) return "unavailable"
        if (captureActive || captureBusy || voiceStatus?.active == true || voiceTicket != null) return "deferred"
        val id = request["id"] as? String ?: return "unavailable"
        val version = request["version"] as? String ?: return "unavailable"
        val current = presentedRequest
        if (current != null && current["id"] == id && current["version"] == version &&
            requestBubble != null) return "shown"
        if (menu != null) return "deferred"
        if (bubble == null) showBubble()
        val ball = bubbleLayout() ?: return "unavailable"
        removeRequestBubble()
        val name = getSharedPreferences(PREFS, MODE_PRIVATE).getString("persona_name", "书祺") ?: "书祺"
        lateinit var view: AssistantOverlayRequestBubble
        view = AssistantOverlayRequestBubble(
            overlayContext,
            request,
            name,
            onOpen = {
                notifyPresentedClosed(request)
                clearPresentedRequest()
                AssistantWorkspaceHost.requestPendingOpen(id)
            },
            onDismiss = {
                notifyPresentedClosed(request)
                presentedRequest = null
                removeRequestBubble(animate = true)
            },
            onAct = { action, actionId, optionId, text ->
                val args = mutableMapOf<String, Any?>(
                    "requestId" to id,
                    "requestVersion" to version,
                    "action" to action,
                )
                if (actionId != null) args["actionId"] = actionId
                val input = mutableMapOf<String, Any?>()
                if (optionId != null) input["optionId"] = optionId
                if (text != null) input["text"] = text
                if (input.isNotEmpty()) args["input"] = input
                AssistantWorkspaceHost.call(
                    "actPendingRequest",
                    args,
                    failure = { message -> if (requestBubble === view) view.showError(message) },
                ) { response ->
                    if (requestBubble !== view) return@call
                    val result = response as? Map<*, *>
                    when (result?.get("status") as? String) {
                        "handled", "submitted", "stale", "opened" -> {
                            notifyPresentedClosed(request)
                            clearPresentedRequest()
                        }
                        else -> view.showError(
                            result?.get("message") as? String ?: "提交未完成，请重试",
                        )
                    }
                }
            },
            enableIme = ::enableRequestBubbleIme,
        )
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply { useScreenCoordinates(this) }
        if (!placeRequestBubble(view, params, ball)) return "unavailable"
        try {
            windowManager?.addView(view, params)
            animatePanelIn(view)
            requestBubble = view
            requestBubbleParams = params
            trackOverlayBounds(view, params) { placeRequestBubble(view, params, ball) }
            presentedRequest = request
            return "shown"
        } catch (error: Exception) {
            Log.e(TAG, "无法显示助手提问气泡", error)
            removeRequestBubble()
            return "unavailable"
        }
    }

    private fun enableRequestBubbleIme() {
        val params = requestBubbleParams ?: return
        if (params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE == 0) return
        params.flags = params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
        requestBubble?.let {
            runCatching { windowManager?.updateViewLayout(it, params) }
        }
    }

    private fun clearPresentedRequest() {
        presentedRequest = null
        removeRequestBubble()
    }

    private fun dismissPresentedRequest() {
        presentedRequest?.let(::notifyPresentedClosed)
        clearPresentedRequest()
    }

    private fun notifyPresentedClosed(request: Map<*, *>) {
        val id = request["id"] as? String ?: return
        val version = request["version"] as? String ?: return
        AssistantWorkspaceHost.call(
            "presentedRequestClosed",
            mapOf("id" to id, "version" to version),
            failure = {},
        )
    }

    private fun removeRequestBubble(animate: Boolean = false) {
        requestBubble?.let { view ->
            if (animate && menuMotionDuration() > 0L) animatePanelOut(view, menuMotionDuration())
            else detachView(view)
        }
        requestBubble = null
        requestBubbleParams = null
    }

    private fun placeRequestBubble(
        view: AssistantOverlayRequestBubble,
        params: WindowManager.LayoutParams,
        ball: WindowManager.LayoutParams,
    ): Boolean {
        val frame = safeFrame(withIme = true).apply { inset(dp(8), dp(8)) }
        val safe = OverlayPanelPlacement.Box(frame.left, frame.top, frame.right, frame.bottom)
        val box = OverlayPanelPlacement.Box(ball.x, ball.y, ball.x + ball.width, ball.y + ball.height)
        val slot = OverlayPanelPlacement.choose(
            safe, box, dp(304), dp(240), dp(10),
        ) ?: return false
        val maxHeight = minOf(slot.height, dp(360))
        view.setHeightLimit(maxHeight)
        view.measure(
            View.MeasureSpec.makeMeasureSpec(slot.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(maxHeight, View.MeasureSpec.AT_MOST),
        )
        params.width = slot.width
        params.x = slot.x
        params.y = slot.y(view.measuredHeight)
        return true
    }

    private fun repositionRequestBubble(ball: WindowManager.LayoutParams) {
        val view = requestBubble ?: return
        val params = requestBubbleParams ?: return
        if (!view.isAttachedToWindow) return
        if (placeRequestBubble(view, params, ball)) {
            runCatching { windowManager?.updateViewLayout(view, params) }
        }
    }

    private fun bubbleLayout(): WindowManager.LayoutParams? =
        bubble?.layoutParams as? WindowManager.LayoutParams

    /** 截图已落到悬浮草稿后，在主球旁给出可点开的短时提示；语音进度优先占用同一提示位。 */
    private fun showCaptureHint() {
        if (bubble == null) return
        bubbleHint.showCapture()
        mainHandler.removeCallbacks(captureHintTimeout)
        mainHandler.postDelayed(captureHintTimeout, CAPTURE_HINT_DURATION_MS)
    }

    private fun repositionOpenPanel(ball: WindowManager.LayoutParams) {
        val panel = menu as? AssistantOverlayPanel ?: return
        val params = menuParams ?: return
        if (!panel.isAttachedToWindow) return
        if (placePanel(panel, params, ball)) {
            try {
                windowManager?.updateViewLayout(panel, params)
            } catch (_: Exception) {
            }
        }
    }

    private fun removeCaptureHint() {
        mainHandler.removeCallbacks(captureHintTimeout)
        bubbleHint.hideCapture()
    }

    /** 把缓存的语音阶段投影到提示条；气泡不存在时不建立窗口，等重建后重新同步。 */
    private fun syncVoiceHint() {
        bubbleHint.setVoice(if (bubble != null) voiceStatus else null)
    }

    // 同一轮消息中刷新主题或旋转屏幕会重建气泡，合并拆卸与挂载通知。
    private val feedbackUpdate = Runnable { reportVoiceFeedback() }

    private fun scheduleFeedbackUpdate() {
        mainHandler.removeCallbacks(feedbackUpdate)
        mainHandler.post(feedbackUpdate)
    }

    private fun reportVoiceFeedback() {
        if (active !== this) return
        AssistantWorkspaceHost.call(
            "voiceFeedback",
            mapOf("visible" to (bubble?.isAttachedToWindow == true)),
            failure = {},
        )
    }

    private fun applyVoiceState(raw: Map<*, *>?) {
        voiceStatus = OverlayVoiceStatus.fromWire(raw)
        syncVoiceHint()
    }

    /** 气泡创建或宿主就绪时主动拉取一次最新语音状态，覆盖推送早于就绪的窗口期。 */
    private fun requestVoiceState() {
        if (bubble == null) return
        AssistantWorkspaceHost.call(
            "getVoiceState",
            success = { applyVoiceState(it as? Map<*, *>) },
            failure = {},
        )
    }

    private fun reportOverlayFailure(message: String, error: Exception) {
        Log.e(TAG, message, error)
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        if (error is SecurityException || !Settings.canDrawOverlays(this)) {
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(ENABLED_KEY, false).apply()
            stopSelf()
        }
    }

    private fun placePanel(panel: AssistantOverlayPanel, params: WindowManager.LayoutParams,
                           ball: WindowManager.LayoutParams): Boolean {
        val frame = safeFrame(withIme = true).apply { inset(dp(8), dp(8)) }
        val location = intArrayOf(ball.x, ball.y)
        // 刚从把手展开时，旧 View 仍在边缘；这帧先用新头像窗口的布局参数。
        bubble?.takeIf { it.isLaidOut && it.width == ball.width && it.height == ball.height }
            ?.getLocationOnScreen(location)
        val (x, y) = location
        val preferredWidthDp = if (panel.inConversation) 328 else 304
        val minWidthDp = if (panel.inConversation) 256 else 240
        val slot = OverlayPanelPlacement.choose(
            OverlayPanelPlacement.Box(frame.left, frame.top, frame.right, frame.bottom),
            OverlayPanelPlacement.Box(x, y, x + ball.width, y + ball.height),
            dp(preferredWidthDp), dp(minWidthDp), dp(10),
        ) ?: return false
        val heightLimit = if (panel.inConversation) 384 else 360
        panel.limitHeight(minOf(slot.height, dp(heightLimit)))
        panel.measure(View.MeasureSpec.makeMeasureSpec(slot.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(slot.height, View.MeasureSpec.AT_MOST))
        params.x = slot.x
        params.y = slot.y(panel.measuredHeight)
        params.width = slot.width
        return true
    }

    private fun animatePanelIn(view: View) {
        val duration = menuMotionDuration()
        if (duration == 0L) return
        view.alpha = 0f
        view.scaleX = .96f
        view.scaleY = .96f
        view.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(duration)
            .setInterpolator(PathInterpolator(.22f, .8f, .24f, 1f)).start()
    }

    private fun animatePanelOut(view: View, duration: Long) {
        flushClosingMenu()
        closingMenu = view
        view.animate().cancel()
        view.animate().alpha(0f).scaleX(.96f).scaleY(.96f)
            .setDuration((duration * 0.8f).toLong().coerceAtLeast(100L))
            .setInterpolator(PathInterpolator(.4f, 0f, .78f, .25f))
            .withEndAction { detachView(view) }.start()
    }

    private fun flushClosingMenu() {
        closingMenu?.let { view ->
            view.animate().cancel()
            try { windowManager?.removeView(view) } catch (_: Exception) { }
        }
        closingMenu = null
    }

    private fun detachView(view: View) {
        if (closingMenu === view) closingMenu = null
        view.animate().cancel()
        try { windowManager?.removeView(view) } catch (_: Exception) { }
    }

    private fun removeMenu(animate: Boolean = false) {
        pendingPanelAction = null
        val view = menu
        menu = null
        menuParams = null
        if (view == null) return
        (view as? AssistantOverlayPanel)?.hideKeyboard()
        AssistantWorkspaceHost.call("unwatch", failure = {})
        val duration = if (animate) menuMotionDuration() else 0L
        if (duration > 0L && view is AssistantOverlayQuickMenu) {
            flushClosingMenu()
            closingMenu = view
            view.dismiss { detachView(view) }
            return
        }
        if (duration > 0L && view is AssistantOverlayPanel) {
            animatePanelOut(view, duration)
            return
        }
        detachView(view)
    }

    // 动效时长只有 AssistantNativeTheme 一个来源：与 Flutter 页面动效偏好、系统动画开关同源。
    private fun menuMotionDuration(): Long = AssistantNativeTheme.motionDuration(this)

    /** 悬浮球角标随待处理数量变化；0 时隐藏，避免遮挡头像。 */
    private fun updatePendingBadge(count: Int) {
        pendingCount = count.coerceAtLeast(0)
        val badge = pendingBadge ?: return
        val label = AssistantOverlayPendingRules.badgeLabel(pendingCount)
        if (label == null) {
            badge.visibility = View.GONE
        } else {
            badge.text = label
            badge.visibility = View.VISIBLE
        }
    }

    private fun removeBubble() {
        dismissPresentedRequest()
        removeCaptureHint()
        bubbleHint.remove()
        removeAttachmentIndicator()
        flushClosingMenu()
        removeMenu()
        bubble?.let { view ->
            try { windowManager?.removeView(view) } catch (_: Exception) { }
        }
        bubble = null
        scheduleFeedbackUpdate()
        pendingBadge = null
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "AI 悬浮助手", NotificationManager.IMPORTANCE_LOW),
        )
    }

    @Suppress("DEPRECATION")
    override fun onDestroy() {
        abandonCaptureSession()
        voiceTicket = null
        dismissPresentedRequest()
        removeBubble()
        fileReader.shutdown()
        mainHandler.removeCallbacks(feedbackUpdate)
        if (active === this) {
            reportVoiceFeedback()
            active = null
            AssistantWorkspaceHost.onReady = null
            AssistantWorkspaceHost.onState = null
            AssistantWorkspaceHost.onAttachmentState = null
            AssistantWorkspaceHost.onPresentRequest = null
            AssistantWorkspaceHost.onClearPresentedRequest = null
            AssistantWorkspaceHost.onPendingSummary = null
            AssistantWorkspaceHost.onVoiceState = null
            AssistantWorkspaceHost.onCallState = null
            AssistantWorkspaceHost.onUnavailable = null
            AssistantWorkspaceHost.onError = null
        }
        AssistantWorkspaceHost.release(workspaceLease)
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE)
        else stopForeground(true)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private var active: AssistantOverlayService? = null

        internal fun callStartFailed(message: String) {
            active?.mainHandler?.post { active?.showCallError(message) }
        }

        internal fun refreshPermissionState() {
            active?.refreshUsageViews()
        }

        internal fun onProjectionFailed(message: String) {
            val service = active ?: return
            service.mainHandler.post {
                if (active !== service) return@post
                service.captureBusy = false
                service.pendingAuthorization = false
                service.pendingProjectionAction = null
                service.updateCaptureCapsule()
                service.setCapsuleVisible(true)
                Toast.makeText(service, message, Toast.LENGTH_SHORT).show()
            }
        }

        internal fun onProjectionLost() {
            val service = active ?: return
            service.mainHandler.post {
                if (active !== service) return@post
                service.captureBusy = false
                service.pendingAuthorization = false
                service.pendingProjectionAction = null
                if (service.captureActive) {
                    // 授权撤销或屏幕变化时安全中止本次取图，保留已经成功采集的批次。
                    service.updateCaptureCapsule()
                    service.setCapsuleVisible(true)
                    Toast.makeText(service, "屏幕捕获已中断，已保留当前截图", Toast.LENGTH_SHORT).show()
                }
            }
        }

        internal fun voiceDone(ticket: String, draftKey: String) {
            val service = active ?: return
            service.onVoiceDone(ticket, draftKey)
        }
        const val ACTION_REFRESH = "chat.liuxin.mission_book.overlay.REFRESH"
        const val ACTION_SHOW = "chat.liuxin.mission_book.overlay.SHOW"
        const val ACTION_STOP = "chat.liuxin.mission_book.overlay.STOP"
        const val ACTION_CAPTURE_JOIN = "chat.liuxin.mission_book.overlay.CAPTURE_JOIN"
        const val ACTION_CAPTURE_DONE = "chat.liuxin.mission_book.overlay.CAPTURE_DONE"
        const val ACTION_CAPTURE_CANCEL = "chat.liuxin.mission_book.overlay.CAPTURE_CANCEL"
        const val PREFS = "assistant_overlay"
        const val ENABLED_KEY = "enabled"
        private const val TAG = "AssistantOverlay"
        private const val CHANNEL_ID = "assistant_overlay"
        private const val NOTIFICATION_ID = 7402
        private const val CAPTURE_HINT_DURATION_MS = 5000L
        private const val HIDE_BEFORE_CAPTURE_MS = 120L
        private const val MAX_TOTAL_CAPTURE_BYTES = 24L * 1024L * 1024L
        private const val MAX_LONG_CAPTURE_HEIGHT = 20000
    }
}
