package chat.liuxin.mission_book

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Bundle
import android.view.Gravity
import android.view.WindowInsets
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import java.io.File
import chat.liuxin.mission_book.AssistantNativeTheme as Theme

/** 截图批次预览：查看、删除、调整顺序；修改立即回传当前截图会话。 */
internal class AssistantCapturePreviewActivity : Activity() {
    private var files: MutableList<File> = mutableListOf()
    private var callback: ((List<File>) -> Unit)? = null
    private val readOnly get() = intent.getBooleanExtra("previewOnly", false)
    private var index = 0
    private val colors by lazy { Theme.palette(this) }
    private var earlier = emptyList<AssistantOverlayAction>()
    private var later = emptyList<AssistantOverlayAction>()
    private var preview: ImageView? = null
    private var strip: LinearLayout? = null
    private var title: TextView? = null
    private var bitmap: Bitmap? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val handoff = synchronized(lock) {
            val value = pendingFiles
            pendingFiles = null
            val cb = pendingCallback
            pendingCallback = null
            value to cb
        }
        val initial = handoff.first
        callback = handoff.second
        if (initial == null || initial.isEmpty()) {
            finish()
            return
        }
        files = initial.toMutableList()
        index = (files.size - 1).coerceAtLeast(0)
        build()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val handoff = synchronized(lock) {
            val value = pendingFiles
            pendingFiles = null
            val cb = pendingCallback
            pendingCallback = null
            value to cb
        }
        val next = handoff.first ?: return
        files = next.toMutableList()
        callback = handoff.second
        index = (files.size - 1).coerceAtLeast(0)
        build()
    }

    private fun build() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(colors.cardSurface)
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                setOnApplyWindowInsetsListener { view, insets ->
                    val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                    view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                    insets
                }
            }
        }
        val top = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            val inset = dp(Theme.overlayPanelInset)
            setPadding(inset, 0, inset, 0)
        }
        top.addView(Theme.panelIcon(this, R.drawable.assistant_back, "返回截图工具栏", colors) { finish() })
        title = Theme.panelTitle(this, "", colors).apply {
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 0)
        }
        top.addView(title, LinearLayout.LayoutParams(0, -2, 1f))
        if (!readOnly) {
            top.addView(AssistantOverlayAction(this, colors, "删除", tint = colors.error) { deleteCurrent() })
        }
        root.addView(top)
        preview = ImageView(this).apply {
            scaleType = ImageView.ScaleType.FIT_CENTER
            adjustViewBounds = true
        }
        val viewport = ScrollView(this).apply {
            setBackgroundColor(Theme.mediaBackground)
            addView(preview, -1, -2)
        }
        root.addView(viewport, LinearLayout.LayoutParams(-1, 0, 1f))
        if (!readOnly) {
            val actions = LinearLayout(this).apply {
                gravity = Gravity.CENTER
                val inset = dp(Theme.overlayPanelInset)
                setPadding(inset, 0, inset, 0)
            }
            fun control(label: String, action: () -> Unit) =
                AssistantOverlayAction(this, colors, label, action = action).also {
                    actions.addView(it, LinearLayout.LayoutParams(0, -2, 1f))
                }
            val left = control("左移") { move(-1) }
            val previous = control("上一张") { select(index - 1) }
            val next = control("下一张") { select(index + 1) }
            val right = control("右移") { move(1) }
            earlier = listOf(left, previous)
            later = listOf(next, right)
            root.addView(actions)
            strip = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            root.addView(HorizontalScrollView(this).apply {
                isHorizontalScrollBarEnabled = false
                addView(strip)
            }, LinearLayout.LayoutParams(-1, -2))
        } else {
            strip = null
            earlier = emptyList()
            later = emptyList()
        }
        setContentView(root)
        render()
    }

    private fun render() {
        title?.text = if (files.isEmpty()) "0 张" else "${index + 1}/${files.size}"
        bitmap?.let { if (!it.isRecycled) it.recycle() }
        bitmap = null
        val current = files.getOrNull(index.coerceIn(0, (files.size - 1).coerceAtLeast(0)))
        if (current != null && current.exists()) {
            bitmap = try {
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(current.absolutePath, options)
                options.inJustDecodeBounds = false
                while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 4096) {
                    options.inSampleSize *= 2
                }
                BitmapFactory.decodeFile(current.absolutePath, options)
            } catch (_: Exception) {
                null
            }
        }
        if (current != null && bitmap == null) {
            Toast.makeText(this, "无法加载这张截图", Toast.LENGTH_SHORT).show()
        }
        preview?.setImageBitmap(bitmap)
        preview?.scaleType = if (bitmap != null) ImageView.ScaleType.FIT_CENTER else ImageView.ScaleType.CENTER
        val container = strip ?: return
        earlier.forEach { it.isEnabled = index > 0 }
        later.forEach { it.isEnabled = index < files.lastIndex }
        container.removeAllViews()
        container.visibility = if (files.size > 1) android.view.View.VISIBLE else android.view.View.GONE
        for (position in files.indices) {
            val selected = position == index
            val label = AssistantOverlayAction(this, colors, (position + 1).toString(),
                tint = if (selected) colors.primary else colors.textSecondary,
                fill = if (selected) colors.primarySoft else colors.cardSurface,
            ) { select(position) }
            label.contentDescription = "第 ${position + 1} 张"
            label.isSelected = selected
            container.addView(label)
            if (selected) label.post {
                label.requestRectangleOnScreen(android.graphics.Rect(0, 0, label.width, label.height), true)
            }
        }
    }

    private fun select(next: Int) {
        if (files.isEmpty()) return
        val clamped = next.coerceIn(0, files.size - 1)
        if (clamped == index) return
        index = clamped
        render()
    }

    private fun deleteCurrent() {
        if (files.isEmpty()) return
        val removed = files.removeAt(index.coerceIn(0, files.size - 1))
        index = index.coerceAtMost((files.size - 1).coerceAtLeast(0))
        removed.delete()
        if (files.isEmpty()) {
            finish()
            return
        }
        render()
    }

    private fun move(delta: Int) {
        val from = index
        val to = from + delta
        if (from !in files.indices || to !in files.indices) return
        val moved = files.removeAt(from)
        files.add(to, moved)
        index = to
        render()
    }

    private fun notifyChanged() {
        callback?.invoke(files.toList())
    }

    override fun onStop() {
        super.onStop()
        // 返回被截应用时即释放胶囊，避免预览退到后台后无法继续。
        notifyChanged()
        callback = null
        if (!isFinishing) finish()
    }

    override fun onDestroy() {
        notifyChanged()
        callback = null
        bitmap?.let { if (!it.isRecycled) it.recycle() }
        bitmap = null
        super.onDestroy()
    }

    private fun dp(value: Int): Int = Theme.dp(this, value)

    companion object {
        private val lock = Any()
        private var pendingFiles: List<File>? = null
        private var pendingCallback: ((List<File>) -> Unit)? = null

        fun present(context: Context, files: List<File>, readOnly: Boolean, onChanged: (List<File>) -> Unit) {
            synchronized(lock) {
                pendingFiles = files.toList()
                pendingCallback = onChanged
            }
            val intent = Intent(context, AssistantCapturePreviewActivity::class.java)
                .putExtra("previewOnly", readOnly)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            try {
                context.startActivity(intent)
            } catch (error: Exception) {
                pendingFiles = null
                pendingCallback = null
                onChanged(files.toList())
                Toast.makeText(context, "无法打开截图预览", Toast.LENGTH_SHORT).show()
            }
        }
    }
}
