package chat.liuxin.mission_book

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.content.ContextCompat

/** Keeps the user-initiated microphone session visible while the app is backgrounded. */
internal class AssistantVoiceCallService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    companion object {
        private const val CHANNEL = "assistant_voice_call"
        private const val ID = 7411
        private const val MUTE_REQUEST_CODE = 7412
        private const val ACTION_STOP = "chat.liuxin.mission_book.VOICE_CALL_STOP"
        private const val ACTION_TOGGLE_MUTE = "chat.liuxin.mission_book.VOICE_CALL_TOGGLE_MUTE"
        private var started: (() -> Unit)? = null
        private var failed: ((String) -> Unit)? = null
        private var stopped: (() -> Unit)? = null
        private var toggledMute: (() -> Unit)? = null
        private var running = false
        private var muted = false

        /** Must be called from a visible, permission-granted user interaction. */
        fun start(
            context: Context,
            onStarted: () -> Unit,
            onFailure: (String) -> Unit,
            onStopRequested: () -> Unit,
            onToggleMute: () -> Unit,
        ) {
            if (started != null) {
                onFailure("语音通话正在启动")
                return
            }
            started = onStarted
            failed = onFailure
            stopped = onStopRequested
            toggledMute = onToggleMute
            muted = false
            try {
                ContextCompat.startForegroundService(context, Intent(context, AssistantVoiceCallService::class.java))
            } catch (e: Exception) {
                clearCallbacks()
                onFailure(e.message ?: "无法启动麦克风前台服务")
            }
        }

        fun stop(context: Context) {
            val pendingFailure = failed
            clearCallbacks()
            running = false
            muted = false
            context.stopService(Intent(context, AssistantVoiceCallService::class.java))
            pendingFailure?.invoke("语音通话启动已取消")
        }

        /** Reflects the mute state in the ongoing notification while the call is up. */
        fun updateMuted(context: Context, value: Boolean) {
            if (muted == value) return
            muted = value
            if (!running) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            runCatching { manager.notify(ID, buildNotification(context, value)) }
        }

        private fun clearCallbacks() {
            started = null
            failed = null
            stopped = null
            toggledMute = null
        }

        private fun buildNotification(context: Context, value: Boolean): Notification {
            val open = MainActivity.assistantHostIntent(context)
            val mute = PendingIntent.getService(
                context,
                MUTE_REQUEST_CODE,
                Intent(context, AssistantVoiceCallService::class.java).setAction(ACTION_TOGGLE_MUTE),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val hangUp = PendingIntent.getService(
                context,
                ID,
                Intent(context, AssistantVoiceCallService::class.java).setAction(ACTION_STOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL)
            } else {
                Notification.Builder(context)
            }
            return builder.setSmallIcon(R.drawable.ic_stat_mission)
                .setContentTitle("助手语音通话中")
                .setContentText(if (value) "麦克风已静音" else "麦克风正在使用")
                .setCategory(Notification.CATEGORY_CALL)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(
                    PendingIntent.getActivity(
                        context,
                        ID,
                        open,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
                .addAction(0, if (value) "取消静音" else "静音", mute)
                .addAction(0, "挂断", hangUp)
                .build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_TOGGLE_MUTE -> {
                if (!running) {
                    stopSelf(startId)
                    return START_NOT_STICKY
                }
                toggledMute?.invoke()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                releaseWakeLock()
                val callback = stopped
                val pendingFailure = failed
                clearCallbacks()
                running = false
                pendingFailure?.invoke("语音通话启动已取消")
                callback?.invoke()
                stopSelf()
                return START_NOT_STICKY
            }
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "助手语音通话", NotificationManager.IMPORTANCE_LOW),
                )
            }
            val notification = buildNotification(this, muted)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(ID, notification)
            }
            val callback = started
            if (callback == null) {
                stopSelf()
                return START_NOT_STICKY
            }
            if (wakeLock?.isHeld != true) {
                wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "mission_book:assistant_voice_call")
                    .apply { setReferenceCounted(false); acquire() }
            }
            running = true
            started = null
            failed = null
            callback.invoke()
        } catch (e: Exception) {
            releaseWakeLock()
            val callback = failed
            clearCallbacks()
            running = false
            callback?.invoke(e.message ?: "无法启动麦克风前台服务")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 划掉应用即挂断，避免麦克风在后台被隐形占用。
        releaseWakeLock()
        val callback = stopped
        val pendingFailure = failed
        clearCallbacks()
        running = false
        pendingFailure?.invoke("语音通话已结束")
        callback?.invoke()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseWakeLock()
        val callback = stopped
        val pendingFailure = failed
        val wasRunning = running
        val wasStarting = started != null || failed != null
        running = false
        clearCallbacks()
        if (wasRunning) {
            callback?.invoke()
        } else if (wasStarting) {
            pendingFailure?.invoke("语音通话服务已关闭")
        }
        super.onDestroy()
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) runCatching { it.release() } }
        wakeLock = null
    }
}
