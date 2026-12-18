package chat.liuxin.mission_book

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Rect
import android.media.projection.MediaProjectionManager
import android.os.Bundle
import android.util.Log
import android.view.WindowManager
import android.widget.Toast

/**
 * 两个全屏入口：
 * - 无 action：首次实际取图前申请系统 MediaProjection 授权，成功后启动截图会话；
 * - ACTION_SHOW_EDITOR：承接选区编辑，结果回传给悬浮层当前批次。
 */
@Suppress("DEPRECATION")
class AssistantCaptureConsentActivity : Activity() {
    private var editing = false
    private var completed = false
    private var bitmap: Bitmap? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.action == ACTION_SHOW_EDITOR) {
            showEditor()
            return
        }
        // 授权页只负责系统确认框，底下保持透明且不拦截触摸。
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        window.attributes = window.attributes.apply { alpha = 0f }
        if (savedInstanceState != null) return
        val manager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val request = try {
            manager.createScreenCaptureIntent()
        } catch (error: Exception) {
            Log.e(TAG, "无法创建系统截屏授权", error)
            fail("无法打开系统截屏授权")
            return
        }
        try {
            startActivityForResult(request, REQUEST_CAPTURE)
        } catch (error: Exception) {
            Log.e(TAG, "无法打开系统截屏授权", error)
            fail("无法打开系统截屏授权")
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == ACTION_SHOW_EDITOR) showEditor()
    }

    private fun showEditor() {
        if (editing) return
        val source = synchronized(handoffLock) {
            val value = selectionBitmap
            selectionBitmap = null
            value
        }
        if (source == null || source.isRecycled) {
            completeSelection(null)
            finish()
            return
        }
        editing = true
        bitmap = source
        window.clearFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        window.attributes = window.attributes.apply { alpha = 1f }
        window.decorView.setBackgroundColor(android.graphics.Color.BLACK)
        setContentView(
            CaptureEditorView(
                this,
                source,
                onConfirm = { region -> confirmSelection(region) },
                onCancel = { cancelSelection() },
            ),
        )
    }

    private fun confirmSelection(region: Rect) {
        val source = bitmap
        if (source == null || source.isRecycled) {
            cancelSelection()
            return
        }
        val left = region.left.coerceIn(0, source.width - 1)
        val top = region.top.coerceIn(0, source.height - 1)
        val right = region.right.coerceIn(left + 1, source.width)
        val bottom = region.bottom.coerceIn(top + 1, source.height)
        val cropped = try {
            Bitmap.createBitmap(source, left, top, right - left, bottom - top)
        } catch (error: Exception) {
            Log.e(TAG, "裁剪选区失败", error)
            null
        }
        if (cropped == null) {
            Toast.makeText(this, "选区裁剪失败，请重试", Toast.LENGTH_SHORT).show()
            cancelSelection()
            return
        }
        completeSelection(cropped)
        finish()
    }

    private fun cancelSelection() {
        completeSelection(null)
        finish()
    }

    private fun completeSelection(result: Bitmap?) {
        if (completed) {
            result?.recycle()
            return
        }
        completed = true
        bitmap?.let { if (it !== result && !it.isRecycled) it.recycle() }
        bitmap = null
        val callback = synchronized(handoffLock) {
            val value = selectionCallback
            selectionCallback = null
            value
        }
        callback?.invoke(result)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CAPTURE) {
            fail("已取消截屏授权")
            return
        }
        if (resultCode != RESULT_OK || data == null) {
            fail("已取消截屏授权")
            return
        }
        AssistantScreenCaptureService.authorize(applicationContext, resultCode, data)
        finish()
    }

    private fun fail(message: String) {
        AssistantScreenCaptureService.failAuthorization(message)
        if (!isFinishing) finish()
    }

    override fun onBackPressed() {
        if (editing) {
            cancelSelection()
        } else {
            fail("已取消截屏授权")
        }
    }

    override fun onDestroy() {
        if (editing && !completed) {
            completeSelection(null)
        } else if (bitmap != null && !completed) {
            bitmap?.let { if (!it.isRecycled) it.recycle() }
            bitmap = null
        }
        super.onDestroy()
    }

    companion object {
        private const val REQUEST_CAPTURE = 7404
        private const val TAG = "AssistantCapture"
        private const val ACTION_SHOW_EDITOR = "chat.liuxin.mission_book.SHOW_CAPTURE_EDITOR"
        private val handoffLock = Any()
        private var selectionBitmap: Bitmap? = null
        private var selectionCallback: ((Bitmap?) -> Unit)? = null

        /** 打开全屏选区编辑；回调在主线程返回裁剪后的图片，取消或失败返回 null。 */
        fun presentEditor(context: Context, bitmap: Bitmap, onResult: (Bitmap?) -> Unit) {
            synchronized(handoffLock) {
                selectionCallback?.invoke(null)
                selectionBitmap?.takeIf { it !== bitmap && !it.isRecycled }?.recycle()
                selectionBitmap = bitmap
                selectionCallback = onResult
            }
            val intent = Intent(context, AssistantCaptureConsentActivity::class.java)
                .setAction(ACTION_SHOW_EDITOR)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            try {
                context.startActivity(intent)
            } catch (error: Exception) {
                Log.e(TAG, "无法显示截图选区", error)
                val callback = synchronized(handoffLock) {
                    if (selectionBitmap !== bitmap) selectionBitmap?.recycle()
                    selectionBitmap = null
                    val value = selectionCallback
                    selectionCallback = null
                    value
                }
                callback?.invoke(null)
            }
        }
    }
}
