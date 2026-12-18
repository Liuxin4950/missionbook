package chat.liuxin.mission_book

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * 承载一次屏幕捕获会话的前台服务：只创建/释放 [CaptureSession]，
 * 截图批次、长截图与附件交付由悬浮层和 Dart 约定完成。
 */
class AssistantScreenCaptureService : Service() {
    private var session: CaptureSession? = null
    private var stopping = false

    override fun onCreate() {
        super.onCreate()
        active = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                releaseSession()
                return START_NOT_STICKY
            }
            ACTION_AUTHORIZE -> {
                if (session != null && !stopping) {
                    notifyReady()
                    return START_NOT_STICKY
                }
                startCaptureForeground()
                val code = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
                val data = getResultData(intent)
                if (code != -1 || data == null) {
                    failAuthorization("截屏授权无效")
                    return START_NOT_STICKY
                }
                val created = CaptureSession(
                    this,
                    code,
                    data,
                    onLost = ::handleProjectionLost,
                    onError = ::handleSessionError,
                )
                if (created.isReleased) {
                    return START_NOT_STICKY
                }
                session = created
                notifyReady()
            }
            else -> return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    private fun getResultData(intent: Intent?): Intent? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA)
        }

    private fun startCaptureForeground() {
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "AI 屏幕截取", NotificationManager.IMPORTANCE_LOW),
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        fun captureAction(action: String, label: String, requestCode: Int): PendingIntent =
            PendingIntent.getService(
                this,
                requestCode,
                Intent(this, AssistantOverlayService::class.java).setAction(action),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("截图会话进行中")
            .setContentText("若悬浮工具栏被系统隐藏，可在这里继续、完成或取消")
            .setOngoing(true)
            .addAction(0, "接下一屏", captureAction(AssistantOverlayService.ACTION_CAPTURE_JOIN, "接下一屏", 7411))
            .addAction(0, "完成", captureAction(AssistantOverlayService.ACTION_CAPTURE_DONE, "完成", 7412))
            .addAction(0, "取消", captureAction(AssistantOverlayService.ACTION_CAPTURE_CANCEL, "取消", 7413))
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun notifyReady() {
        val callback = readyCallback
        readyCallback = null
        failureCallback = null
        callback?.invoke()
    }

    private fun failAuthorization(message: String) {
        val failure = failureCallback
        readyCallback = null
        failureCallback = null
        failure?.invoke(message)
        releaseSession()
    }

    private fun handleSessionError(message: String) {
        val failure = failureCallback
        readyCallback = null
        failureCallback = null
        if (failure != null) {
            failure.invoke(message)
        } else {
            AssistantOverlayService.onProjectionFailed(message)
        }
        releaseSession()
    }

    private fun handleProjectionLost() {
        if (stopping) return
        session = null
        readyCallback = null
        failureCallback = null
        AssistantOverlayService.onProjectionLost()
        stopSelf()
    }

    private fun releaseSession() {
        if (stopping) return
        stopping = true
        session?.release()
        session = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        stopping = true
        session?.release()
        session = null
        if (active === this) active = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private var active: AssistantScreenCaptureService? = null
        private var readyCallback: (() -> Unit)? = null
        private var failureCallback: ((String) -> Unit)? = null
        private const val TAG = "AssistantCapture"
        private const val CHANNEL_ID = "assistant_screen_capture"
        private const val NOTIFICATION_ID = 7405
        private const val ACTION_AUTHORIZE = "chat.liuxin.mission_book.capture.AUTHORIZE"
        private const val ACTION_STOP = "chat.liuxin.mission_book.capture.STOP"
        private const val EXTRA_RESULT_CODE = "result_code"
        private const val EXTRA_RESULT_DATA = "result_data"

        val ready: Boolean
            get() = active?.session?.isReleased == false

        /** 等待首次授权完成；失败或拒绝时回调失败原因。 */
        fun awaitAuthorization(onReady: () -> Unit, onFailed: (String) -> Unit) {
            if (ready) {
                onReady()
                return
            }
            readyCallback = onReady
            failureCallback = onFailed
        }

        fun authorize(context: Context, resultCode: Int, resultData: Intent) {
            val app = context.applicationContext
            val intent = Intent(app, AssistantScreenCaptureService::class.java)
                .setAction(ACTION_AUTHORIZE)
                .putExtra(EXTRA_RESULT_CODE, resultCode)
                .putExtra(EXTRA_RESULT_DATA, resultData)
            try {
                if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent) else app.startService(intent)
            } catch (error: Exception) {
                Log.e(TAG, "无法启动截图服务", error)
                failAuthorization(error.message ?: "截屏服务启动失败")
            }
        }

        fun failAuthorization(message: String) {
            val failure = failureCallback
            readyCallback = null
            failureCallback = null
            failure?.invoke(message)
        }

        /** 只在会话就绪后调用；未就绪时直接返回 null，调用方保留批次可重试。 */
        fun captureFrame(onResult: (Bitmap?) -> Unit) {
            val session = active?.session
            if (session == null || session.isReleased) {
                onResult(null)
                return
            }
            session.capture(onResult)
        }

        fun stop(context: Context) {
            val service = active
            if (service != null) {
                service.releaseSession()
                return
            }
            runCatching {
                context.applicationContext.startService(
                    Intent(context.applicationContext, AssistantScreenCaptureService::class.java)
                        .setAction(ACTION_STOP),
                )
            }
        }
    }
}
