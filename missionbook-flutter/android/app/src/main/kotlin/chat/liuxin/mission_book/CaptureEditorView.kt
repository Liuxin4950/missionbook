package chat.liuxin.mission_book

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** 屏幕像素坐标的可移动矩形；与 Bitmap / View 分离，以验证边界与裁剪坐标。 */
internal class CaptureSelection {
    data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float) {
        val width get() = right - left
        val height get() = bottom - top
    }
    var box: Box? = null
        private set
    private var original: Box? = null
    private var startX = 0f
    private var startY = 0f
    private var mode = 0
    private var width = 0f
    private var height = 0f

    fun bounds(width: Float, height: Float) {
        this.width = width
        this.height = height
        box = box?.let { Box(it.left.coerceIn(0f, width), it.top.coerceIn(0f, height), it.right.coerceIn(0f, width), it.bottom.coerceIn(0f, height)) }
    }
    fun clear() { box = null }
    fun full() { box = Box(0f, 0f, width, height) }
    val isFull: Boolean
        get() = box?.let {
            width > 0f && height > 0f &&
                it.left <= 1f && it.top <= 1f &&
                it.right >= width - 1f && it.bottom >= height - 1f
        } == true

    fun begin(x: Float, y: Float, handle: Float) {
        startX = x.coerceIn(0f, width)
        startY = y.coerceIn(0f, height)
        original = box
        val b = box
        mode = when {
            b == null -> 0
            abs(x - b.left) < handle && abs(y - b.top) < handle -> 1
            abs(x - b.right) < handle && abs(y - b.top) < handle -> 2
            abs(x - b.right) < handle && abs(y - b.bottom) < handle -> 3
            abs(x - b.left) < handle && abs(y - b.bottom) < handle -> 4
            // 全屏状态下在画布内滑动直接拉选新区域（全屏框无法平移），方便默认全选后随手划选。
            !isFull && x in b.left..b.right && y in b.top..b.bottom -> 5
            else -> 0
        }
        if (mode == 0) box = Box(startX, startY, startX, startY)
    }
    fun drag(x: Float, y: Float) {
        val px = x.coerceIn(0f, width)
        val py = y.coerceIn(0f, height)
        val b = original
        box = if (mode == 5 && b != null) {
            val dx = (px - startX).coerceIn(-b.left, width - b.right)
            val dy = (py - startY).coerceIn(-b.top, height - b.bottom)
            Box(b.left + dx, b.top + dy, b.right + dx, b.bottom + dy)
        } else {
            val anchorX = when (mode) { 1, 4 -> b!!.right; 2, 3 -> b!!.left; else -> startX }
            val anchorY = when (mode) { 1, 2 -> b!!.bottom; 3, 4 -> b!!.top; else -> startY }
            Box(min(anchorX, px), min(anchorY, py), max(anchorX, px), max(anchorY, py))
        }
    }
    fun finish(minimum: Float) {
        // 轻点未形成有效区域时恢复原选区（例如默认全屏下的误触）。
        if (!valid(minimum) && original != null) box = original
    }
    fun cancel() { box = original }
    fun valid(minimum: Float) = box?.let { it.width >= minimum && it.height >= minimum } == true
}

/** 直接遮罩已定格的当前画面；拖选、移动、拖角调整共用一套坐标。 */
internal class CaptureSelectionView(context: Context, private val image: Bitmap) : View(context) {
    val selection = CaptureSelection()
    var onSelectionChanged: (() -> Unit)? = null
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val density = resources.displayMetrics.density
    private var defaultFullPending = true

    fun selectFull() {
        defaultFullPending = false
        selection.full()
        changed()
    }

    init {
        isFocusable = true
        contentDescription = "截图选区，默认全屏，拖动可直接框选区域。"
    }
    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        selection.bounds(w.toFloat(), h.toFloat())
        if (defaultFullPending && w > 0 && h > 0) {
            defaultFullPending = false
            selection.full()
        }
        changed()
    }
    fun crop(): Rect? {
        if (width <= 0 || height <= 0 || !selection.valid(24 * density)) return null
        val b = selection.box ?: return null
        return Rect(
            (b.left * image.width / width).toInt().coerceIn(0, image.width - 1),
            (b.top * image.height / height).toInt().coerceIn(0, image.height - 1),
            (b.right * image.width / width).toInt().coerceIn(1, image.width),
            (b.bottom * image.height / height).toInt().coerceIn(1, image.height),
        )
    }
    private fun changed() { invalidate(); onSelectionChanged?.invoke() }
    override fun onDraw(canvas: Canvas) {
        canvas.drawBitmap(image, null, Rect(0, 0, width, height), paint.apply { color = AssistantNativeTheme.onMedia; style = Paint.Style.FILL })
        val b = selection.box
        paint.color = AssistantNativeTheme.selectionScrim
        if (b == null) canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), paint)
        else {
            canvas.drawRect(0f, 0f, width.toFloat(), b.top, paint)
            canvas.drawRect(0f, b.top, b.left, b.bottom, paint)
            canvas.drawRect(b.right, b.top, width.toFloat(), b.bottom, paint)
            canvas.drawRect(0f, b.bottom, width.toFloat(), height.toFloat(), paint)
            paint.color = AssistantNativeTheme.selectionOutline
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 2 * density
            canvas.drawRect(RectF(b.left, b.top, b.right, b.bottom), paint)
            paint.style = Paint.Style.FILL
            for (point in arrayOf(b.left to b.top, b.right to b.top, b.right to b.bottom, b.left to b.bottom)) {
                canvas.drawCircle(point.first, point.second, 5 * density, paint)
            }
        }
    }
    override fun onTouchEvent(event: MotionEvent): Boolean {
        val handle = 24 * density
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> selection.begin(event.x, event.y, handle)
            MotionEvent.ACTION_MOVE -> selection.drag(event.x, event.y)
            MotionEvent.ACTION_UP -> {
                selection.drag(event.x, event.y)
                selection.finish(handle)
                performClick()
            }
            MotionEvent.ACTION_CANCEL -> selection.cancel()
            else -> return true
        }
        changed()
        return true
    }
    override fun performClick(): Boolean { super.performClick(); return true }
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_ESCAPE) { selection.clear(); changed(); return true }
        return super.onKeyDown(keyCode, event)
    }
}

/**
 * 顶部单行工具栏；窄屏 / 大字号可横向滚动，不挤压截图画布。
 * 选区绘制在原图上，控制条沿用悬浮面板的主题和操作尺寸。
 */
internal class CaptureEditorView(
    context: Context,
    image: Bitmap,
    onConfirm: (android.graphics.Rect) -> Unit,
    private val onCancel: () -> Unit,
) : FrameLayout(context) {
    private fun dp(value: Int) = AssistantNativeTheme.dp(context, value)
    private val canvas = CaptureSelectionView(context, image)
    init {
        addView(canvas, LayoutParams(-1, -1))
        val p = AssistantNativeTheme.palette(context)
        val toolbar = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            AssistantNativeTheme.styleOverlayPanel(this, p, toolbar = true)
        }
        val scroll = HorizontalScrollView(context).apply {
            isHorizontalScrollBarEnabled = false
            isFillViewport = false
            addView(toolbar)
        }
        val barParams = LayoutParams(-2, -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            leftMargin = dp(AssistantNativeTheme.spaceMd)
            rightMargin = dp(AssistantNativeTheme.spaceMd)
            topMargin = dp(AssistantNativeTheme.spaceMd)
        }
        addView(scroll, barParams)
        setOnApplyWindowInsetsListener { _, insets ->
            val top = if (android.os.Build.VERSION.SDK_INT >= 30) {
                insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()).top
            } else @Suppress("DEPRECATION") insets.systemWindowInsetTop
            barParams.topMargin = top + dp(AssistantNativeTheme.spaceMd)
            scroll.layoutParams = barParams
            insets
        }
        val full = AssistantOverlayAction(context, p, "全屏") { canvas.selectFull() }
        val done = AssistantOverlayAction(context, p, "完成", tint = p.onPrimary, fill = p.primary) {
            canvas.crop()?.let(onConfirm)
        }
        toolbar.addView(full)
        toolbar.addView(done)
        toolbar.addView(AssistantNativeTheme.panelIcon(context, R.drawable.assistant_back,
            "取消选区，返回截图工具栏", p, action = onCancel))
        val hint = TextView(context).apply {
            AssistantNativeTheme.text(this, AssistantNativeTheme.overlayText, AssistantNativeTheme.onMedia)
            gravity = Gravity.CENTER
            setShadowLayer(dp(2).toFloat(), 0f, 0f, p.shadow)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        addView(hint, LayoutParams(-1, -2, Gravity.BOTTOM).apply { bottomMargin = dp(56) })
        done.isEnabled = false
        canvas.onSelectionChanged = {
            done.isEnabled = canvas.crop() != null
            val isFull = canvas.selection.isFull
            if (isFull != full.isSelected) {
                full.isSelected = isFull
                full.setAppearance(0, if (isFull) p.primary else p.textPrimary,
                    if (isFull) p.primarySoft else p.cardSurface)
            }
            val help = when {
                isFull -> "拖动框选，或直接完成全屏截图"
                done.isEnabled -> "拖动选区移动，拖动四角调整大小"
                else -> "拖动框选截图区域"
            }
            if (hint.text != help) hint.text = help
        }
        isFocusableInTouchMode = true
        requestFocus()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_UP && (event.keyCode == KeyEvent.KEYCODE_BACK || event.keyCode == KeyEvent.KEYCODE_ESCAPE)) {
            onCancel(); return true
        }
        return super.dispatchKeyEvent(event)
    }
}
