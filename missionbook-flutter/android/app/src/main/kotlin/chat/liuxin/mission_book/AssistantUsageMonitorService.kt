package chat.liuxin.mission_book

import android.app.AppOpsManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import java.util.concurrent.Executors

/** 有使用情况授权才读取前台信号；采样不会上传，日程提醒由应用层判断。 */
class AssistantUsageMonitorService : Service() {
    private data class Sample(val pkg: String, val app: String, val since: Long, val seconds: Int) {
        val id get() = "$pkg:$since"
    }

    private val handler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val lease = Any()
    private var current: Sample? = null
    private var checking = false
    @Volatile private var stopped = false
    private var revisionRead = -1
    private var nextCheck = 0L
    private var lastQuery = 0L
    private var lastEvent = 0L
    private var activePackage: String? = null
    private var lastForegroundPackage: String? = null
    private var since = 0L
    private var inactive = 0L
    private var sampling = false
    private var lastSampleAt = 0L
    internal lateinit var usage: UsageLogWriter

    override fun onCreate() {
        super.onCreate()
        active = this
        val personaName = getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
            .getString("persona_name", "书祺")
            ?.takeIf { it.isNotBlank() } ?: "书祺"
        val notification = builder(this).setContentTitle("$personaName · 应用使用情况")
            .setOngoing(true)
            .addAction(0, "暂停", PendingIntent.getService(this, ID,
                Intent(this, javaClass).setAction(PAUSE), PendingIntent.FLAG_IMMUTABLE))
            .build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(ID, notification)
        prefs(this).edit().remove("last_error").apply()
        usage = UsageLogWriter(this)
        usage.start()
        worker.execute { runCatching { usage.backfillRecent { !stopped && enabled(this) && usageAllowed(this) } } }
        AssistantWorkspaceHost.acquire(this, lease)
        notifyChanged(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == PAUSE) configure(this, mapOf("paused" to true))
        if (!enabled(this)) { stopSelf(); return START_NOT_STICKY }
        if (revisionRead != revision) {
            revisionRead = revision
            current = null
            nextCheck = 0L
        }
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_NOT_STICKY
    }

    private val tick = object : Runnable {
        override fun run() {
            if (active !== this@AssistantUsageMonitorService) return
            if (!enabled(this@AssistantUsageMonitorService)) { stopSelf(); return }
            if (!sampling) {
                sampling = true
                val epoch = revision
                worker.execute {
                    val attempt = runCatching { sample() }
                    if (attempt.isFailure) {
                        prefs(this@AssistantUsageMonitorService)
                            .edit().putString("last_error", "sample_failed").apply()
                    }
                    val value = attempt.getOrNull()
                    try {
                        val now = System.currentTimeMillis()
                        if (!stopped && epoch == revision && enabled(this@AssistantUsageMonitorService) &&
                            usageAllowed(this@AssistantUsageMonitorService)
                        ) {
                            usage.mark(value?.pkg, value?.app, now)
                            usage.heartbeat(now)
                        }
                    } catch (error: Exception) {
                        prefs(this@AssistantUsageMonitorService)
                            .edit().putString("last_error", "writer_failed").apply()
                    } finally {
                        handler.post {
                            sampling = false
                            if (active === this@AssistantUsageMonitorService && epoch == revision) {
                                if (!usageAllowed(this@AssistantUsageMonitorService)) {
                                    stopSelf()
                                } else update(value)
                            }
                        }
                    }
                }
            }
            handler.postDelayed(this, 3500)
        }
    }

    private fun sample(): Sample? {
        val now = System.currentTimeMillis()
        val excluded = UsagePackages.systemPackages(this)
        if (!usageAllowed(this) || !unlocked(this)) {
            lastQuery = now; lastEvent = now; activePackage = null; inactive = 0
            return null
        }
        if (now < lastQuery) {
            lastQuery = 0; lastEvent = 0; activePackage = null; inactive = 0
        }
        if (lastQuery == 0L) {
            // 服务重启后从 writer 继承当前段，避免第一次 sample 把已回填的前台段从 null 重记。
            val state = usage.state()
            val pkg = state["appPackage"] as? String
            val start = (state["appStart"] as? Number)?.toLong() ?: 0L
            val screenStart = (state["screenStart"] as? Number)?.toLong() ?: 0L
            // 只有亮屏段仍在时才继承前台；否则等下一次 RESUMED，避免屏幕关闭期间残留。
            activePackage = pkg?.takeIf {
                screenStart > 0 && it !in excluded
            }
            lastForegroundPackage = pkg?.takeIf { it !in excluded }
            since = if (activePackage != null) maxOf(start, screenStart) else 0L
            lastQuery = now
            lastEvent = now
        }
        val from = if (lastQuery == 0L) now - 60 * 60_000 else maxOf(lastQuery - 1500, now - 5 * 60_000)
        val events = getSystemService(UsageStatsManager::class.java).queryEvents(from, now) ?: return null
        lastQuery = now
        val event = UsageEvents.Event()
        var seen = 0
        val previousEvent = lastEvent
        while (events.hasNextEvent() && seen++ < 600 && events.getNextEvent(event)) {
            if (event.timeStamp <= previousEvent) continue
            lastEvent = maxOf(lastEvent, event.timeStamp)
            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> {
                    if (event.packageName.isNullOrBlank() || event.packageName in excluded) {
                        activePackage = null
                        inactive = 0
                        lastForegroundPackage = null
                    } else {
                        if (event.packageName != activePackage ||
                            (inactive > 0 && event.timeStamp - inactive > 1200)
                        ) {
                            since = event.timeStamp
                        }
                        activePackage = event.packageName
                        lastForegroundPackage = event.packageName
                        inactive = 0
                    }
                }
                UsageEvents.Event.ACTIVITY_PAUSED ->
                    if (event.packageName == activePackage) inactive = event.timeStamp
                UsageEvents.Event.SCREEN_NON_INTERACTIVE,
                UsageEvents.Event.KEYGUARD_SHOWN,
                UsageEvents.Event.DEVICE_SHUTDOWN -> {
                    activePackage = null; inactive = 0
                }
                UsageEvents.Event.KEYGUARD_HIDDEN -> {
                    // 锁屏亮屏解锁时可能没有新的 RESUMED 事件，恢复上一次前台应用；
                    // 若已切换应用，下一条 RESUMED 会按 1.2s 规则重新计时。
                    if (UsageEventRules.canRestoreOnKeyguardHidden(
                            screenInteractive = true,
                            currentPackage = activePackage,
                            lastForeground = lastForegroundPackage,
                        )
                    ) {
                        activePackage = lastForegroundPackage
                        since = event.timeStamp
                    }
                }
                UsageEvents.Event.SCREEN_INTERACTIVE -> Unit
            }
        }
        // 事件上限命中时，不把不完整的结果视为可靠前台。
        if (events.hasNextEvent()) {
            // 事件超过本次上限：回退游标，下一 tick 从最后一条事件继续，不永久丢事件。
            lastQuery = lastEvent
            activePackage = null
            inactive = 0
            return null
        }
        val pkg = activePackage ?: return null
        if (inactive > 0 || pkg in excluded) return null
        val label = runCatching { packageManager.getApplicationInfo(pkg, 0).loadLabel(packageManager).toString() }.getOrNull()
        return Sample(pkg, label?.take(80) ?: pkg, since, ((now - since).coerceAtLeast(0) / 1000).toInt())
    }

    private fun update(sample: Sample?) {
        lastSampleAt = System.currentTimeMillis()
        if (sample != null) {
            val prefs = prefs(this)
            if (prefs.contains("last_error")) prefs.edit().remove("last_error").apply()
        }
        if (current?.id != sample?.id) {
            current = sample
            AssistantWorkspaceHost.call("invalidateObservation", failure = {})
            notifyChanged(this)
        } else current = sample
        if (sample == null || sample.pkg == packageName || sample.seconds < 60 || checking || SystemClock.elapsedRealtime() < nextCheck) return
        val marks = mapOf("revision" to revision, "observationId" to sample.id,
            "appKey" to sample.pkg, "app" to sample.app, "seconds" to sample.seconds)
        checking = true
        nextCheck = SystemClock.elapsedRealtime() + 15000
        AssistantWorkspaceHost.call("observation", marks, failure = { checking = false }) { checking = false }
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        stopped = true
        val now = System.currentTimeMillis()
        if (!usageAllowed(this)) UsageLogWriter.recordPause(this, now)
        worker.execute { runCatching { usage.close(now) } }
        worker.shutdown()
        if (active === this) active = null
        AssistantWorkspaceHost.call("invalidateObservation", mapOf("clear" to true), failure = {})
        notifyChanged(this)
        AssistantWorkspaceHost.release(lease)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val PREFS = "assistant_observation_local"
        private const val CHANNEL = "assistant_observation"
        private const val ID = 7416
        private const val PAUSE = "observation_pause"
        private var active: AssistantUsageMonitorService? = null
        @Volatile private var revision = 0
        private fun prefs(context: Context) = context.getSharedPreferences(PREFS, MODE_PRIVATE)

        internal fun usageAllowed(context: Context): Boolean {
            val ops = context.getSystemService(AppOpsManager::class.java)
            @Suppress("DEPRECATION")
            val mode = ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
            // 部分 OEM 以 MODE_DEFAULT + manifest 权限授予；只判断 MODE_ALLOWED 会误报未授权。
            return mode == AppOpsManager.MODE_ALLOWED || (
                mode == AppOpsManager.MODE_DEFAULT &&
                    context.checkSelfPermission(android.Manifest.permission.PACKAGE_USAGE_STATS) == PackageManager.PERMISSION_GRANTED
                )
        }

        private fun unlocked(context: Context) = context.getSystemService(PowerManager::class.java).isInteractive &&
            !context.getSystemService(KeyguardManager::class.java).isKeyguardLocked

        private const val ENABLED = "foreground_app_context"

        internal fun enabled(context: Context) = prefs(context).getBoolean(ENABLED, false) && !prefs(context).getBoolean("paused", false)

        internal fun resumeIfAuthorized(context: Context) {
            if (active == null && enabled(context) && usageAllowed(context)) {
                val intent = Intent(context, AssistantUsageMonitorService::class.java)
                try {
                    if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
                } catch (error: Exception) {
                    prefs(context).edit().putString("last_error", "fgs_denied:${error.javaClass.simpleName}").apply()
                    AssistantWorkspaceHost.call("invalidateObservation", failure = {})
                }
            }
        }

        internal fun valid(context: Context, request: Map<*, *>): Boolean = enabled(context) && usageAllowed(context) &&
            unlocked(context) && request["revision"] == revision && active?.current?.id == request["observationId"] && active?.current != null

        /** 提醒前重新核对应用，不把定时缓存当作当前事实。 */
        internal fun verify(context: Context, request: Map<*, *>, result: (Boolean) -> Unit) {
            val service = active
            if (service == null || !valid(context, request)) { result(false); return }
            service.worker.execute {
                val fresh = runCatching { service.sample() }.getOrNull()
                service.handler.post {
                    val current = active === service && valid(context, request) && fresh?.id == request["observationId"]
                    result(current)
                }
            }
        }

        internal fun status(context: Context): Map<String, Any?> {
            val source = prefs(context)
            val on = enabled(context) && usageAllowed(context)
            val sample = active?.current?.takeIf { on && unlocked(context) }
            return mapOf(
                "enabled" to source.getBoolean(ENABLED, false),
                "paused" to source.getBoolean("paused", false),
                "granted" to usageAllowed(context),
                "running" to (active != null && on),
                "starting" to (on && active == null),
                "error" to source.getString("last_error", null),
                "lastSampleAt" to (active?.lastSampleAt ?: 0L),
                "app" to sample?.app,
                "pkg" to sample?.pkg,
                "seconds" to sample?.seconds,
                "self" to (sample?.pkg == context.packageName),
                "selfPackage" to context.packageName,
                "systemPackages" to UsagePackages.systemPackages(context).toList(),
            )
        }

        internal fun usageDirectory(context: Context): String =
            active?.usage?.directoryPath() ?: UsageLogWriter(context).directoryPath()

        internal fun clearUsageLogs(context: Context, done: () -> Unit) {
            val service = active
            revision++
            service?.current = null
            AssistantWorkspaceHost.call("invalidateObservation", mapOf("clear" to true), failure = {})
            if (service != null) {
                service.worker.execute {
                    runCatching { service.usage.clear() }
                    service.lastQuery = 0L
                    service.lastEvent = 0L
                    service.handler.post {
                        notifyChanged(context)
                        done()
                    }
                }
            } else {
                UsageLogWriter(context).apply { start(); clear() }
                notifyChanged(context)
                done()
            }
        }

        internal fun configure(context: Context, args: Map<*, *>) {
            val settings = prefs(context)
            val before = enabled(context)
            val editor = settings.edit()
            (args["enabled"] as? Boolean)?.let { editor.putBoolean(ENABLED, it) }
            (args["paused"] as? Boolean)?.let { editor.putBoolean("paused", it) }
            editor.apply()
            val after = enabled(context)
            val now = System.currentTimeMillis()
            if (before != after) {
                if (after) UsageLogWriter.recordResume(context, now)
                else UsageLogWriter.recordPause(context, now)
            }
            revision++
            active?.current = null
            active?.checking = false
            AssistantWorkspaceHost.call("invalidateObservation", mapOf("clear" to true), failure = {})
            notifyChanged(context)
            val intent = Intent(context, AssistantUsageMonitorService::class.java)
            if (enabled(context) && usageAllowed(context)) {
                try {
                    if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
                } catch (error: Exception) {
                    // Android 12+ 后台限制可能拒绝启动；保留可见错误，不静默失败。
                    prefs(context).edit().putString("last_error", "fgs_denied:${error.javaClass.simpleName}").apply()
                    AssistantWorkspaceHost.call("invalidateObservation", failure = {})
                    notifyChanged(context)
                }
            } else {
                context.stopService(intent)
                notifyChanged(context)
            }
        }

        /** 原生状态变化立即推给 Dart；节流由状态去重在 Dart 侧完成。 */
        internal fun notifyChanged(context: Context) {
            val data = status(context)
                .entries
                .filter { it.value != null }
                .associate { it.key to it.value }
            AssistantWorkspaceHost.call("observationChanged", data, failure = {})
        }

        private fun builder(context: Context): Notification.Builder {
            val manager = context.getSystemService(NotificationManager::class.java)
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                val personaName = context.getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
                    .getString("persona_name", "书祺")
                    ?.takeIf { it.isNotBlank() } ?: "书祺"
                manager.createNotificationChannel(NotificationChannel(CHANNEL, "${personaName}监督", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(context, CHANNEL)
            } else Notification.Builder(context)
            return builder.setSmallIcon(R.mipmap.ic_launcher)
        }
    }
}
