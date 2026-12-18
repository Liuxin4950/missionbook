package chat.liuxin.mission_book

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import java.io.File

/** 截图批次预览：查看、删除、调整顺序；修改立即回传当前截图会话。 */
internal class AssistantCapturePreviewActivity : Activity() {
    private var files: MutableList<File> = mutableListOf()
    private var callback: ((List<File>) -> Unit)? = null
    private val readOnly get() = intent.getBooleanExtra("previewOnly", false)
    private var index = 0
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
            setBackgroundColor(Color.BLACK)
            setPadding(dp(12), dp(12), dp(12), dp(12))
        }
        val top = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        top.addView(textButton("返回") { finish() })
        title = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textBody)
            gravity = Gravity.CENTER
        }
        top.addView(title, LinearLayout.LayoutParams(0, dp(44), 1f))
        if (!readOnly) top.addView(textButton("删除") { deleteCurrent() })
        root.addView(top)
        preview = ImageView(this).apply {
            scaleType = ImageView.ScaleType.FIT_CENTER
            adjustViewBounds = true
        }
        val viewport = ScrollView(this).apply { addView(preview, -1, -2) }
        root.addView(viewport, LinearLayout.LayoutParams(-1, 0, 1f))
        val actions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(4))
        }
        actions.addView(textButton("左移") { move(-1) })
        actions.addView(textButton("上一张") { select(index - 1) })
        actions.addView(textButton("下一张") { select(index + 1) })
        actions.addView(textButton("右移") { move(1) })
        if (!readOnly) root.addView(actions)
        val scroll = HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false }
        strip = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        scroll.addView(strip)
        if (!readOnly) root.addView(scroll, LinearLayout.LayoutParams(-1, dp(76)))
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
        preview?.setImageBitmap(bitmap)
        preview?.scaleType = if (bitmap != null) ImageView.ScaleType.FIT_CENTER else ImageView.ScaleType.CENTER
        val container = strip ?: return
        container.removeAllViews()
        files.forEachIndexed { position, file ->
            val label = TextView(this).apply {
                text = "${position + 1}"
                setTextColor(if (position == index) AssistantNativeTheme.primary else Color.WHITE)
                setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textBody)
                gravity = Gravity.CENTER
                minWidth = dp(48)
                minHeight = dp(56)
                setPadding(dp(8), 0, dp(8), 0)
                setBackgroundColor(if (position == index) AssistantNativeTheme.accent else Color.parseColor("#33FFFFFF"))
                setOnClickListener { select(position) }
            }
            container.addView(label, LinearLayout.LayoutParams(-2, dp(56)).apply {
                marginEnd = dp(6)
            })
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

    private fun textButton(label: String, action: () -> Unit): TextView =
        TextView(this).apply {
            text = label
            setTextColor(AssistantNativeTheme.accent)
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textBody)
            gravity = Gravity.CENTER
            minWidth = dp(48)
            minHeight = dp(44)
            setPadding(dp(8), 0, dp(8), 0)
            isClickable = true
            contentDescription = label
            setOnClickListener { action() }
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

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density + .5f).toInt()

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
