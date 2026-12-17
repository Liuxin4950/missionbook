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
    private var assistantChatVisible = false
    private val knownPendingKeys = mutableSetOf<String>()
    private var pendingBadge: TextView? = null
    private var captureHint: TextView? = null
    private var captureHintParams: WindowManager.LayoutParams? = null
    private var menu: View? = null
    private var menuParams: WindowManager.LayoutParams? = null
    private var closingMenu: View? = null
    private var docked = false
    private var dockLeft = false
    private var positionX = -1
    private var positionY = -1
    private var takingCapture = false
    private var capture: CaptureTicketBinding? = null
    private var voiceTicket: String? = null
    private var latestNotice: Map<*, *>? = null
    private var pendingPanelAction: (() -> Unit)? = null
    private val workspaceLease = Any()
    private val fileReader = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val captureHintTimeout = Runnable { removeCaptureHint() }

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
        AssistantWorkspaceHost.onReady = { (menu as? AssistantOverlayPanel)?.let(::loadPanel) }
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
        AssistantWorkspaceHost.onProactiveNotice = { notice ->
            mainHandler.post { handleProactiveNotice(notice) }
        }
        AssistantWorkspaceHost.onPendingSummary = { summary ->
            mainHandler.post {
                updatePendingSummary(summary)
            }
        }
        AssistantWorkspaceHost.onError = { (menu as? AssistantOverlayPanel)?.showError(it) }
        AssistantWorkspaceHost.onUnavailable = {
            takingCapture = false
            capture = null
            voiceTicket = null
            latestNotice = null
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

    private fun showBubble(presentPending: Boolean = true) {
        if (bubble != null || takingCapture || !Settings.canDrawOverlays(this)) return
        val size = dp(56)
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val name = prefs.getString("persona_name", "书祺") ?: "书祺"
        val label = FrameLayout(overlayContext).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(AssistantNativeTheme.cardSurface)
                setStroke(dp(1), AssistantNativeTheme.hairline)
            }
            elevation = dp(4).toFloat()
            clipChildren = false
            clipToOutline = false
            contentDescription = "$name，AI 助手"
            isClickable = true
        }
        val avatar = ImageView(overlayContext).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(AssistantNativeTheme.primarySoft) }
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
                        positionCaptureHint()
                        repositionOpenPanel(layout)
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
                            positionCaptureHint()
                        }
                        positionX = layout.x
                        positionY = layout.y
                    }
                    positionX = layout.x
                    positionY = layout.y
                    positionAttachmentIndicator()
                    positionCaptureHint()
                    repositionOpenPanel(layout)
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    // 取消手势只保留位置，不误开菜单或触发吸边。
                    positionX = layout.x
                    positionY = layout.y
                    positionAttachmentIndicator()
                    positionCaptureHint()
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
            windowManager?.addView(label, layout)
            bubble = label
            updateAttachmentIndicator(pendingAttachmentCount)
            updatePendingBadge(pendingCount)
        } catch (error: Exception) {
            bubble = null
            reportOverlayFailure("无法显示助手悬浮入口", error)
        }
        if (presentPending) maybePresentPending()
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
        val shape = GradientDrawable().apply {
            this.shape = GradientDrawable.OVAL
            setColor(AssistantNativeTheme.cardSurface)
            setStroke(dp(1), AssistantNativeTheme.hairline)
        }
        // 只缩窄可见把手，48dp × 64dp 的触控区域保持不变。
        val gripX = if (dockLeft) 8 else 36
        label.background = if (docked) android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT) else shape
        label.foreground = if (docked) GradientDrawable().apply {
            setColor(AssistantNativeTheme.primary)
            cornerRadius = dp(2).toFloat()
        }.let { InsetDrawable(it, dp(gripX), dp(11), dp(44 - gripX), dp(11)) } else null
        // 把手的 InsetDrawable 不能改变 View 的实际触控范围；切回头像时清除残留内边距。
        val padding = if (docked) 0 else dp(3)
        label.setPadding(padding, padding, padding, padding)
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
        val shown = bubble != null
        val reopen = menu != null
        val panel = menu as? AssistantOverlayPanel
        val chatting = panel?.inConversation == true
        val noticeOnly = panel?.showingNoticeOnly == true
        removeBubble()
        if (shown) showBubble(presentPending = !reopen)
        if (shown && reopen) {
            (bubble?.layoutParams as? WindowManager.LayoutParams)?.let {
                when {
                    chatting -> showPanel(it, true)
                    noticeOnly -> showPanel(it, noticeOnly = true)
                    else -> showMenu(it)
                }
            }
            maybePresentPending()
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
                if (withIme) (menu ?: bubble)?.takeIf { it.isAttachedToWindow }?.let { view ->
                    val visible = Rect().also(view::getWindowVisibleDisplayFrame)
                    if (!visible.isEmpty) frame.intersect(visible)
                }
            }
        }
        val real = android.util.DisplayMetrics().also { wm.defaultDisplay.getRealMetrics(it) }
        val bounds = Rect(0, 0, real.widthPixels, real.heightPixels)
        val view = if (withIme) menu ?: bubble else bubble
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

    /** 新版本请求在聊天外主动弹出动作卡；聊天中只更新当前面板，避免盖住正在编辑的内容。 */
    private fun updatePendingSummary(summary: Map<*, *>) {
        assistantChatVisible = summary["assistantChatVisible"] == true
        val count = summary["pendingCount"] as? Int ?: 0
        val requests = (summary["pendingRequests"] as? List<*>)
            ?.filterIsInstance<Map<*, *>>()
            ?.filter { it["status"] in setOf("pending", "submitting", "executing") }
            ?: emptyList()
        pendingRequests = requests
        updatePendingBadge(count)
        val panel = menu as? AssistantOverlayPanel
        panel?.pendingSummary(summary)

        val liveKeys = requests.mapNotNull { request ->
            val id = request["id"] as? String ?: return@mapNotNull null
            val version = request["version"] as? String ?: return@mapNotNull null
            "$id|$version"
        }.toSet()
        knownPendingKeys.retainAll(liveKeys)
        if (requests.isEmpty()) {
            if (panel?.showingPendingOnly == true) removeMenu(animate = true)
            return
        }
        if (assistantChatVisible) {
            // 主应用已经打开完整助手会话，待处理卡片由该页面展示，悬浮层只保留角标。
            knownPendingKeys.addAll(pendingRequestKeys(requests))
            if (panel?.showingPendingOnly == true) removeMenu(animate = true)
            return
        }
        if (panel?.inConversation == true) {
            // 当前会话已经呈现请求及其动作卡，不再弹第二层气泡。
            knownPendingKeys.addAll(pendingRequestKeys(requests))
            return
        }
        maybePresentPending()
    }

    private fun pendingRequestKeys(requests: List<Map<*, *>>): List<String> =
        requests.mapNotNull { request ->
            val id = request["id"] as? String ?: return@mapNotNull null
            val version = request["version"] as? String ?: return@mapNotNull null
            "$id|$version"
        }

    private fun maybePresentPending() {
        val waiting = pendingRequests.filter { it["status"] == "pending" }
        if (waiting.isEmpty()) return
        if (assistantChatVisible) return
        val panel = menu as? AssistantOverlayPanel
        if (panel?.inConversation == true) {
            knownPendingKeys.addAll(pendingRequestKeys(waiting))
            return
        }
        if (panel?.showingNoticeOnly == true || bubble == null) return
        if (panel?.showingPendingOnly == true) {
            panel.pendingSummary(
                mapOf("pendingCount" to pendingCount, "pendingRequests" to pendingRequests),
            )
            knownPendingKeys.addAll(pendingRequestKeys(waiting))
            return
        }
        val keys = pendingRequestKeys(waiting)
        if (keys.none { it !in knownPendingKeys }) return
        val layout = bubbleLayout() ?: return
        knownPendingKeys.addAll(keys)
        removeMenu()
        showPanel(layout, pendingOnly = true)
    }

    private fun showMenu(bubbleLayout: WindowManager.LayoutParams) {
        if (menu != null) return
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
        ) ?: return showPanel(bubbleLayout)
        val quick = AssistantOverlayQuickMenu(
            overlayContext,
            placement,
            menuMotionDuration(),
            onText = ::openChat,
            onVoice = ::openVoice,
            onCapture = { startCapture(CaptureOrigin.QuickActions) },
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
        conversation: Boolean = false,
        noticeOnly: Boolean = false,
        pendingOnly: Boolean = false,
        expectedDraftKey: String? = null,
        afterLoad: (() -> Unit)? = null,
    ) {
        if (menu is AssistantOverlayPanel) return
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
                startCapture(CaptureOrigin.Conversation(panelRef?.draftKey(), panelRef?.activeNoticeId))
            },
            onVoice = ::openVoice,
            onOpen = { openAssistant() },
            onMission = ::openAssistant,
            onClose = ::closeOverlay,
            onUsageSettings = ::openUsageSettings,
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
            onActPendingRequest = { id, version, action, actionId, optionId ->
                val args = mutableMapOf<String, Any?>(
                    "requestId" to id,
                    "requestVersion" to version,
                    "action" to action,
                )
                if (actionId != null) args["actionId"] = actionId
                if (optionId != null) args["input"] = mapOf("optionId" to optionId)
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
            onDismissPending = { removeMenu(animate = true) },
            noticeOnly = noticeOnly,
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
            if (conversation) panel.openConversation()
            if (!placePanel(panel, params, bubbleLayout)) return
            windowManager?.addView(panel, params)
            menu = panel
            menuParams = params
            latestNotice?.let { notice ->
                panel.notice(notice) {
                    latestNotice = null
                    // 提醒面结束后回到主球；但“回复”会先切到会话，不能在切会话的同一帧撤掉面板。
                    if (noticeOnly) panel.post {
                        if (menu === panel && !panel.inConversation) removeMenu()
                    }
                }
            }
            var queued = false
            fun reposition() {
                if (queued || menu !== panel) return
                queued = true
                panel.postOnAnimation {
                    queued = false
                    if (menu !== panel) return@postOnAnimation
                    val oldX = params.x; val oldY = params.y; val oldWidth = params.width
                    if (placePanel(panel, params, bubbleLayout) &&
                        (params.x != oldX || params.y != oldY || params.width != oldWidth)) {
                        windowManager?.updateViewLayout(panel, params)
                    }
                }
            }
            panel.viewTreeObserver.addOnGlobalLayoutListener { reposition() }
            panel.setOnApplyWindowInsetsListener { view, insets -> reposition(); view.onApplyWindowInsets(insets) }
            val duration = menuMotionDuration()
            if (duration > 0L) {
                panel.alpha = 0f
                panel.animate().alpha(1f).setDuration(duration)
                    .setInterpolator(PathInterpolator(.22f, .8f, .24f, 1f)).start()
            }
            pendingPanelAction = afterLoad
            loadPanel(panel)
        } catch (error: Exception) {
            if (menu === panel) removeMenu()
            reportOverlayFailure("无法显示助手对话", error)
        }
    }

    private fun openChat() {
        (bubble?.layoutParams as? WindowManager.LayoutParams)?.let { showPanel(it, true) }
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
        showBubble(presentPending = false)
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
        val indicator = LinearLayout(overlayContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            isClickable = true
            isFocusable = true
            background = AssistantNativeTheme.clickableSurface(
                overlayContext,
                AssistantNativeTheme.primarySoft,
                AssistantNativeTheme.radiusXxl,
            )
            elevation = dp(3).toFloat()
            setPadding(dp(5), 0, dp(5), 0)
            setOnClickListener { if (pendingAttachmentCount > 0) openChat() }
        }
        indicator.addView(ImageView(overlayContext).apply {
            setImageResource(R.drawable.assistant_attachment)
            imageTintList = ColorStateList.valueOf(AssistantNativeTheme.primary)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(dp(15), dp(15)))
        indicator.addView(TextView(overlayContext).apply {
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, 11f)
            setTextColor(AssistantNativeTheme.primary)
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
        (menu as? AssistantOverlayPanel)?.refreshUsageStatus()
    }

    private fun startCapture(origin: CaptureOrigin) {
        if (takingCapture) return
        takingCapture = true
        AssistantWorkspaceHost.call("beginCapture", failure = {
            takingCapture = false
            (menu as? AssistantOverlayPanel)?.showError(it)
                ?: Toast.makeText(this, it, Toast.LENGTH_SHORT).show()
        }) { value ->
            val ticket = value as? String
            if (ticket == null) { takingCapture = false; return@call }
            if (active !== this) {
                takingCapture = false
                AssistantWorkspaceHost.call("capture", mapOf("ticket" to ticket), failure = {})
                return@call
            }
            // 来源与 ticket 同时绑定：迟到或伪造 ticket 不能触发恢复。
            capture = CaptureTicketBinding(ticket, origin)
            removeBubble()
            try {
                startActivity(Intent(this, AssistantCaptureConsentActivity::class.java)
                    .putExtra(AssistantScreenCaptureService.EXTRA_TICKET, ticket)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (error: Exception) {
                finishCapture(ticket, null, CaptureOutcome.Failed)
                reportOverlayFailure("无法打开系统截屏授权", error)
            }
        }
    }

    /**
     * 截图结束的唯一回收入口：先校验 ticket 仍是当前绑定，再释放图片、把图片交给
     * 截图开始时的草稿，最后按绑定来源恢复悬浮层。成功/取消/失败走同一恢复分支。
     */
    private fun finishCapture(ticket: String, file: File?, outcome: CaptureOutcome = CaptureOutcome.Cancelled) {
        val binding = capture
        if (binding == null || !binding.matches(ticket)) { file?.delete(); return }
        capture = null
        fun deliver(bytes: ByteArray?) {
            // 图片投递期间仍保持 takingCapture，避免主动提醒抢在来源恢复前插入面板；
            // restoreOrigin 会先释放捕获互斥，再恢复来源。
            if (active !== this) return
            AssistantWorkspaceHost.call("capture", mapOf("ticket" to ticket, "bytes" to bytes), failure = {
                restoreOrigin(binding.origin, CaptureOutcome.Failed)
                Toast.makeText(this, it, Toast.LENGTH_SHORT).show()
            }) {
                restoreOrigin(binding.origin, if (bytes == null) outcome else CaptureOutcome.Delivered)
            }
        }
        if (file == null) { deliver(null); return }
        fileReader.execute {
            val bytes = try {
                file.takeIf { it.length() in 1L..MainActivity.MAX_ASSISTANT_CAPTURE_BYTES }?.readBytes()
            } catch (_: Exception) { null }
            finally { file.delete() }
            mainHandler.post {
                if (bytes == null && active === this) Toast.makeText(this, "截图读取失败", Toast.LENGTH_SHORT).show()
                deliver(bytes)
            }
        }
    }

    /**
     * 截图恢复与主动通知分流：这里只恢复截图发起时的悬浮表面，不打开矩形工具首页。
     * 成功、取消、授权拒绝、投影失效、编码/Activity 异常都走同一入口。
     */
    private fun restoreOrigin(origin: CaptureOrigin, outcome: CaptureOutcome) {
        takingCapture = false
        if (active !== this) return
        removeMenu()
        showBubble(presentPending = false)
        when (val plan = CaptureRestoreRules.plan(origin, outcome)) {
            OverlayRestorePlan.Bubble -> {
                if (origin === CaptureOrigin.QuickActions && outcome == CaptureOutcome.Delivered) {
                    showCaptureHint()
                }
            }
            OverlayRestorePlan.QuickActions -> bubbleLayout()?.let(::showMenu)
            is OverlayRestorePlan.Conversation -> bubbleLayout()?.let { layout ->
                showPanel(layout, conversation = true, expectedDraftKey = plan.draftKey)
            }
            is OverlayRestorePlan.Notice -> {
                val notice = latestNotice
                val layout = bubbleLayout()
                if (layout != null && notice != null &&
                    (plan.noticeId == null || notice["sessionId"] == plan.noticeId)) {
                    showPanel(layout, noticeOnly = true)
                } else layout?.let(::showMenu)
            }
        }
        maybePresentPending()
    }

    /**
     * 主动通知的独立展示路径：有聊天窗口就叠加在原面板上；没有时建立专用提醒面，
     * 不再借用截图恢复打开矩形工具首页。回复/稍后/本次不再/回到任务仍由面板提供。
     */
    private fun handleProactiveNotice(notice: Map<*, *>) {
        if (notice["clear"] == true) {
            if (latestNotice?.get("inboxId") != null) {
                latestNotice = null
                val open = menu as? AssistantOverlayPanel
                open?.clearNotice()
                if (open != null && open.showingNoticeOnly && !open.inConversation) {
                    removeMenu()
                }
                maybePresentPending()
            }
            return
        }
        if (latestNotice?.get("inboxId") != null) {
            latestNotice = null
        }
        showNotice(notice)
    }

    private fun presentNotice(notice: Map<*, *>): Boolean {
        val open = menu as? AssistantOverlayPanel
        if (open != null) {
            open.notice(notice) {
                latestNotice = null
                if (open.showingNoticeOnly) open.post {
                    if (menu === open && !open.inConversation) {
                        removeMenu()
                        maybePresentPending()
                    }
                }
            }
            return true
        }
        if (bubbleLayout() == null) showBubble()
        val layout = bubbleLayout() ?: return false
        showPanel(layout, noticeOnly = true)
        return menu != null
    }

    private fun bubbleLayout(): WindowManager.LayoutParams? =
        bubble?.layoutParams as? WindowManager.LayoutParams

    /** 截图已落到悬浮草稿后，在主球旁给出可点开的短时提示。 */
    private fun showCaptureHint() {
        val ball = bubbleLayout() ?: return
        val height = dp(40)
        val hint = TextView(overlayContext).apply {
            text = "已截图 · 查看"
            AssistantNativeTheme.text(this, AssistantNativeTheme.textMetadata, AssistantNativeTheme.textPrimary, bold = true, maxLines = 1)
            gravity = Gravity.CENTER
            minHeight = height
            setPadding(dp(AssistantNativeTheme.spaceMd), 0, dp(AssistantNativeTheme.spaceMd), 0)
            isClickable = true
            isFocusable = true
            contentDescription = "已截图，点按查看"
            background = AssistantNativeTheme.clickableSurface(
                overlayContext,
                AssistantNativeTheme.cardSurface,
                AssistantNativeTheme.radiusXxl,
            )
            elevation = dp(4).toFloat()
            setOnClickListener {
                removeCaptureHint()
                openChat()
            }
        }
        hint.measure(
            View.MeasureSpec.makeMeasureSpec(dp(200), View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY),
        )
        val width = hint.measuredWidth.coerceAtLeast(dp(112))
        val params = WindowManager.LayoutParams(
            width,
            height,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            useScreenCoordinates(this)
        }
        applyCaptureHintPosition(params, ball, width, height)
        removeCaptureHint()
        try {
            windowManager?.addView(hint, params)
            captureHint = hint
            captureHintParams = params
            mainHandler.postDelayed(captureHintTimeout, CAPTURE_HINT_DURATION_MS)
        } catch (error: Exception) {
            Log.w(TAG, "无法显示截图提示", error)
        }
    }

    private fun applyCaptureHintPosition(
        params: WindowManager.LayoutParams,
        ball: WindowManager.LayoutParams,
        width: Int,
        height: Int,
    ) {
        val frame = safeFrame()
        val gap = dp(8)
        val opensLeft = ball.x + ball.width / 2 >= frame.centerX()
        params.x = (if (opensLeft) ball.x - width - gap else ball.x + ball.width + gap)
            .coerceIn(frame.left, maxOf(frame.left, frame.right - width))
        params.y = (ball.y + (ball.height - height) / 2)
            .coerceIn(frame.top, maxOf(frame.top, frame.bottom - height))
    }

    private fun positionCaptureHint() {
        val hint = captureHint ?: return
        val params = captureHintParams ?: return
        val ball = bubbleLayout() ?: return
        if (!hint.isAttachedToWindow) return
        applyCaptureHintPosition(params, ball, params.width, params.height)
        try {
            windowManager?.updateViewLayout(hint, params)
        } catch (_: Exception) {
        }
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
        captureHint?.let { view ->
            try { windowManager?.removeView(view) } catch (_: Exception) { }
        }
        captureHint = null
        captureHintParams = null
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
        val preferredWidthDp = when {
            panel.inConversation -> 328
            panel.showingPendingOnly -> 360
            panel.showingNoticeOnly -> 304
            else -> 220
        }
        val minWidthDp = when {
            panel.inConversation -> 256
            panel.showingPendingOnly -> 240
            panel.showingNoticeOnly -> 220
            else -> 172
        }
        val slot = OverlayPanelPlacement.choose(
            OverlayPanelPlacement.Box(frame.left, frame.top, frame.right, frame.bottom),
            OverlayPanelPlacement.Box(x, y, x + ball.width, y + ball.height),
            dp(preferredWidthDp), dp(minWidthDp), dp(10),
        ) ?: return false
        val heightLimit = when {
            panel.inConversation -> 384
            panel.showingPendingOnly -> 360
            else -> 316
        }
        panel.limitHeight(minOf(slot.height, dp(heightLimit)))
        panel.measure(View.MeasureSpec.makeMeasureSpec(slot.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(slot.height, View.MeasureSpec.AT_MOST))
        params.x = slot.x
        params.y = slot.y(panel.measuredHeight)
        params.width = slot.width
        return true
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
            flushClosingMenu()
            closingMenu = view
            view.animate()
                .alpha(0f)
                .scaleX(.96f)
                .scaleY(.96f)
                .setDuration((duration * 0.8f).toLong().coerceAtLeast(100L))
                .setInterpolator(PathInterpolator(.4f, 0f, .78f, .25f))
                .withEndAction { detachView(view) }
                .start()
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
        removeCaptureHint()
        removeAttachmentIndicator()
        flushClosingMenu()
        removeMenu()
        bubble?.let { view ->
            try { windowManager?.removeView(view) } catch (_: Exception) { }
        }
        bubble = null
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
        capture?.let { binding ->
            AssistantWorkspaceHost.call("capture", mapOf("ticket" to binding.ticket), failure = {})
        }
        capture = null
        voiceTicket = null
        removeBubble()
        fileReader.shutdown()
        if (active === this) {
            active = null
            AssistantWorkspaceHost.onReady = null
            AssistantWorkspaceHost.onState = null
            AssistantWorkspaceHost.onAttachmentState = null
            AssistantWorkspaceHost.onProactiveNotice = null
            AssistantWorkspaceHost.onPendingSummary = null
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

        internal fun refreshPermissionState() {
            active?.refreshUsageViews()
        }

        internal fun showNotice(notice: Map<*, *>): Boolean {
            val service = active ?: return false
            if (!CaptureRestoreRules.noticeAllowed(
                    service.takingCapture,
                    service.latestNotice != null,
                    Settings.canDrawOverlays(service),
                )) return false
            // 提醒内容必须能落到面板上；失败时交回系统通知兜底，且不留下永远待处理的提醒。
            if (notice["sessionId"] !is String || notice["message"] !is String) return false
            service.latestNotice = notice
            val shown = service.presentNotice(notice)
            if (!shown) service.latestNotice = null
            return shown
        }

        internal fun maskForSample(masked: Boolean) {
            val value = if (masked) View.INVISIBLE else View.VISIBLE
            active?.bubble?.visibility = value
            active?.menu?.visibility = value
        }

        internal fun captureDone(
            ticket: String?,
            file: File?,
            outcome: CaptureOutcome = CaptureOutcome.Cancelled,
        ) {
            val service = active
            if (service == null || ticket == null) file?.delete()
            else service.finishCapture(ticket, file, outcome)
        }

        internal fun voiceDone(ticket: String, draftKey: String) {
            val service = active ?: return
            service.onVoiceDone(ticket, draftKey)
        }
        const val ACTION_REFRESH = "chat.liuxin.mission_book.overlay.REFRESH"
        const val ACTION_SHOW = "chat.liuxin.mission_book.overlay.SHOW"
        const val ACTION_STOP = "chat.liuxin.mission_book.overlay.STOP"
        const val PREFS = "assistant_overlay"
        const val ENABLED_KEY = "enabled"
        private const val TAG = "AssistantOverlay"
        private const val CHANNEL_ID = "assistant_overlay"
        private const val NOTIFICATION_ID = 7402
        private const val CAPTURE_HINT_DURATION_MS = 5000L
    }
}
