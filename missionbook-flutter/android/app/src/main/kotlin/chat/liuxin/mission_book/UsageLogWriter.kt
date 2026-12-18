package chat.liuxin.mission_book

import android.app.KeyguardManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.PowerManager
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 本机使用明细：每天一个 JSONL 文件，只含包名、标签和起止毫秒。
 * 原始日志位于 filesDir/usage，不进入数据库、完整备份或云同步。
 */
internal class UsageLogWriter(private val context: Context) {
    private val lock = Any()
    private val directory = File(context.filesDir, "usage")
    private val dayFormat = SimpleDateFormat("yyyy-MM-dd", Locale.US)
    private val labels = HashMap<String, String>()
    private val prefs = context.getSharedPreferences("assistant_usage_local", Context.MODE_PRIVATE)
    private var appPackage: String? = null
    private var appLabel: String? = null
    private var appStart = 0L
    private var screenStart = 0L
    private var heartbeat = 0L
    private var lastWritten = 0L
    @Volatile private var generation = 0L

    fun start() = synchronized(lock) {
        directory.mkdirs()
        pruneLocked(System.currentTimeMillis())
        recoverLocked()
    }

    /** 每次采样后更新当前段；不可用时关闭 app 与屏幕段。 */
    fun mark(packageName: String?, label: String?, now: Long) = synchronized(lock) {
        // 屏幕口径是“交互亮屏”，包含锁屏亮屏；应用段只在解锁后累计。
        if (!interactive()) {
            val hadOpen = appPackage != null || screenStart != 0L
            closeAppLocked(now)
            closeScreenLocked(now)
            heartbeat = now
            // 灭屏/锁屏后不必每 3.5s 重写 state；只在收起当前段或到达 30s 心跳时写。
            if (hadOpen || now - lastWritten >= 30_000L) {
                lastWritten = now
                writeStateLocked()
            }
            return
        }
        val screenBegan = screenStart == 0L
        if (screenBegan) screenStart = now
        val normalized = if (locked()) null else packageName?.takeIf {
            it !in UsagePackages.systemPackages(context)
        }
        val changed = normalized != appPackage
        if (changed) {
            closeAppLocked(now)
            if (normalized != null) {
                appPackage = normalized
                appLabel = label?.trim()?.take(80)?.ifEmpty { null } ?: labelFor(normalized)
                appStart = now
            }
        }
        heartbeat = now
        if (changed || screenBegan || now - lastWritten >= 30_000L) {
            lastWritten = now
            writeStateLocked()
        }
    }

    fun heartbeat(now: Long) = synchronized(lock) {
        if (now - heartbeat < 30_000L) return
        heartbeat = now
        writeStateLocked()
    }

    fun close(now: Long) = synchronized(lock) {
        closeAppLocked(now)
        closeScreenLocked(now)
        heartbeat = now
        writeStateLocked()
    }

    fun clear() = synchronized(lock) {
        generation++
        val now = System.currentTimeMillis()
        closeAppLocked(now)
        closeScreenLocked(now)
        appPackage = null
        appLabel = null
        screenStart = 0
        heartbeat = now
        directory.deleteRecursively()
        directory.mkdirs()
        writeStateLocked()
        // 清除后从当前时刻重新回填，避免把已清除的历史补回来；同步提交防止进程被杀丢标记。
        prefs.edit().putLong(CLEARED_AT, now).commit()
    }

    fun directoryPath(): String {
        directory.mkdirs()
        return directory.absolutePath
    }

    fun state(): Map<String, Any?> = synchronized(lock) {
        mapOf(
            "appPackage" to appPackage,
            "appLabel" to appLabel,
            "appStart" to appStart,
            "screenStart" to screenStart,
            "heartbeat" to heartbeat,
        )
    }

    /**
     * 每次服务启动补齐最近 10 天（系统事件通常保留约 10 天）；
     * 已有记录只补上次段落末尾之后的缺口，清除后从清除时刻开始，避免重复。
     */
    fun backfillRecent(stillEnabled: () -> Boolean) {
        if (!stillEnabled()) return
        val epoch = synchronized(lock) { generation }
        val excluded = UsagePackages.systemPackages(context)
        val manager = context.getSystemService(UsageStatsManager::class.java) ?: return
        val end = System.currentTimeMillis()
        val cleared = prefs.getLong(CLEARED_AT, 0)
        val paused = prefs.getLong(PAUSED_AT, 0)
        val resumed = prefs.getLong(RESUMED_AT, 0)
        val begin = UsageEventRules.backfillBegin(
            end = end,
            windowStart = end - 10L * 24L * 60L * 60L * 1000L,
            clearedAt = cleared,
            pausedAt = paused,
            resumedAt = resumed,
            latestEnd = latestEndLocked(),
        )
        if (end - begin < 60_000L) return
        var cursor = begin
        // 从 state 延续当前段，避免服务重启后从 null 开始漏记/重记。
        var current = appPackage?.takeIf { it !in excluded }
        // 暂停/恢复边界之后才允许延续状态段，避免把暂停期间补回来。
        var start = if (current != null) maxOf(appStart, begin) else 0L
        var screen = screenStart.takeIf { it > 0 }?.let { maxOf(it, begin) }
        var lastForeground = current
        var lastEventAt = begin
        val event = UsageEvents.Event()
        fun closeAt(at: Long) {
            val pkg = current ?: return
            if (at > start) appendSegment(pkg, labelFor(pkg), start, at, epoch)
            current = null
            start = 0
        }
        fun closeScreenAt(at: Long) {
            val began = screen ?: return
            if (at > began) appendScreen(began, at, epoch)
            screen = null
        }
        while (cursor < end && epoch == generation && stillEnabled()) {
            val sliceEnd = minOf(end, cursor + 60L * 60L * 1000L)
            val events = manager.queryEvents(cursor, sliceEnd)
            var count = 0
            if (events != null) {
                while (events.hasNextEvent() && count++ < 2000 && events.getNextEvent(event)) {
                    val at = event.timeStamp
                    lastEventAt = maxOf(lastEventAt, at)
                    when (event.eventType) {
                        UsageEvents.Event.ACTIVITY_RESUMED -> {
                            if (event.packageName.isNullOrBlank() || event.packageName in excluded) {
                                closeAt(at)
                                lastForeground = null
                            } else if (event.packageName != current) {
                                closeAt(at)
                                current = event.packageName
                                start = at
                                lastForeground = event.packageName
                            }
                        }
                        UsageEvents.Event.ACTIVITY_PAUSED ->
                            if (event.packageName == current) closeAt(at)
                        // 系统公开事件是 SCREEN_INTERACTIVE/NON_INTERACTIVE；
                        // OEM 的 SCREEN_ON/OFF 会映射到这两类，不能引用不存在的常量。
                        UsageEvents.Event.SCREEN_INTERACTIVE ->
                            if (screen == null) screen = at
                        UsageEvents.Event.SCREEN_NON_INTERACTIVE -> {
                            closeAt(at)
                            closeScreenAt(at)
                        }
                        UsageEvents.Event.KEYGUARD_SHOWN -> closeAt(at)
                        UsageEvents.Event.KEYGUARD_HIDDEN -> {
                            // 锁屏亮屏解锁时可能没有新的 RESUMED；屏幕已交互则恢复上一次前台。
                            if (UsageEventRules.canRestoreOnKeyguardHidden(
                                    screenInteractive = screen != null,
                                    currentPackage = current,
                                    lastForeground = lastForeground,
                                )
                            ) {
                                current = lastForeground
                                start = at
                            }
                        }
                        UsageEvents.Event.DEVICE_SHUTDOWN -> {
                            closeAt(at)
                            closeScreenAt(at)
                        }
                    }
                }
            }
            cursor = UsageEventRules.nextCursor(
                cursor = cursor,
                sliceEnd = sliceEnd,
                lastEventAt = lastEventAt,
                hasNextEvent = events?.hasNextEvent() == true,
            )
        }
        // 只关闭到最后一条事件时间；之后的实时段由 mark() 从 safeEnd 继续。
        if (!stillEnabled() || epoch != generation) return
        val safeEnd = UsageEventRules.tailEnd(end, lastEventAt)
        val openApp = current
        val openStart = start
        val openScreen = screen
        if (openApp != null && safeEnd > openStart) {
            appendSegment(openApp, labelFor(openApp), openStart, safeEnd, epoch)
        }
        if (openScreen != null && safeEnd > openScreen) appendScreen(openScreen, safeEnd, epoch)
        synchronized(lock) {
            if (epoch != generation) return
            appPackage = openApp
            appLabel = openApp?.let { labelFor(it) }
            appStart = if (openApp != null) maxOf(openStart, safeEnd) else 0
            screenStart = if (openScreen != null) maxOf(openScreen, safeEnd) else 0
            heartbeat = safeEnd
            writeStateLocked()
        }
        prefs.edit().putLong("backfilled_at", safeEnd).apply()
    }

    private fun latestEndLocked(): Long? {
        val files = directory.listFiles()
            ?.filter { it.name.startsWith("segments-") }
            ?.sortedByDescending { it.name }
            ?: return null
        for (file in files) {
            val lines = runCatching { file.readLines() }.getOrNull() ?: continue
            for (line in lines.asReversed()) {
                val value = runCatching { JSONObject(line) }.getOrNull() ?: continue
                val end = value.optLong("end", 0)
                if (end > 0) return end
            }
        }
        return null
    }

    private fun recoverLocked() {
        val file = File(directory, "state.json")
        if (!file.exists()) return
        val value = runCatching { JSONObject(file.readText()) }.getOrNull() ?: return
        val end = value.optLong("heartbeat", 0).takeIf { it > 0 } ?: file.lastModified()
        val pkg = value.optString("appPackage").takeIf {
            it.isNotEmpty() && !UsagePackages.isExcluded(it)
        }
        val label = value.optString("appLabel")
        val start = value.optLong("appStart", 0)
        if (pkg != null && start in 1 until end) {
            appendSegment(pkg, label.ifEmpty { labelFor(pkg) }, start, end)
        }
        val screen = value.optLong("screenStart", 0)
        if (screen in 1 until end) appendScreen(screen, end)
        // 不把恢复段一刀切成 null：把当前段延续到 heartbeat，下一 tick 从 heartbeat 接续。
        appPackage = pkg
        appLabel = pkg?.let { label.ifEmpty { labelFor(it) } }
        appStart = if (pkg != null) end else 0
        screenStart = if (screen > 0) end else 0
        heartbeat = end
        writeStateLocked()
    }

    private fun closeAppLocked(end: Long) {
        val pkg = appPackage ?: return
        if (appStart > 0 && end > appStart) appendSegment(pkg, appLabel ?: labelFor(pkg), appStart, end)
        appPackage = null
        appLabel = null
        appStart = 0
    }

    private fun closeScreenLocked(end: Long) {
        if (screenStart > 0 && end > screenStart) appendScreen(screenStart, end)
        screenStart = 0
    }

    private fun appendSegment(
        pkg: String,
        label: String,
        start: Long,
        end: Long,
        epoch: Long? = null,
    ) {
        if (end <= start || pkg in UsagePackages.systemPackages(context)) return
        appendLocked(
            JSONObject()
                .put("v", 1)
                .put("kind", "app")
                .put("pkg", pkg)
                .put("label", label.take(80))
                .put("start", start)
                .put("end", end),
            start,
            epoch,
        )
    }

    private fun appendScreen(start: Long, end: Long, epoch: Long? = null) {
        if (end <= start) return
        appendLocked(
            JSONObject().put("v", 1).put("kind", "screen").put("start", start).put("end", end),
            start,
            epoch,
        )
    }

    private fun appendLocked(line: JSONObject, start: Long, epoch: Long? = null) {
        synchronized(lock) {
            // 清除日志会递增 generation；后台回填不得把已清除的段落写回。
            if (epoch != null && epoch != generation) return
            directory.mkdirs()
            val name = "segments-${dayFormat.format(Date(start))}.jsonl"
            runCatching {
                File(directory, name).appendText(line.toString() + "\n")
            }
        }
    }

    private fun writeStateLocked() {
        directory.mkdirs()
        val value = JSONObject()
            .put("v", 1)
            .put("appPackage", appPackage ?: "")
            .put("appLabel", appLabel ?: "")
            .put("appStart", appStart)
            .put("screenStart", screenStart)
            .put("heartbeat", heartbeat)
            .put("selfPackage", context.packageName)
        runCatching {
            val target = File(directory, "state.json")
            val temporary = File(directory, "state.json.tmp")
            temporary.writeText(value.toString())
            // POSIX rename 原子替换已有文件；先 delete 会出现“无 state”的窗口。
            temporary.renameTo(target)
        }
    }

    private fun pruneLocked(now: Long) {
        val limit = now - 90L * 24L * 60L * 60L * 1000L
        val pattern = Regex("""segments-(\d{4}-\d{2}-\d{2})\.jsonl""")
        directory.listFiles()?.forEach { file ->
            val match = pattern.matchEntire(file.name) ?: return@forEach
            val date = runCatching { dayFormat.parse(match.groupValues[1]) }.getOrNull() ?: return@forEach
            if (date.time < limit) runCatching { file.delete() }
        }
    }

    private fun labelFor(pkg: String): String {
        labels[pkg]?.let { return it }
        val value = runCatching {
            context.packageManager.getApplicationInfo(pkg, 0)
                .loadLabel(context.packageManager).toString().trim().take(80)
        }.getOrNull()?.ifEmpty { null } ?: pkg
        labels[pkg] = value
        return value
    }

    private fun interactive() =
        context.getSystemService(PowerManager::class.java).isInteractive

    // isDeviceLocked 在滑动锁屏/可信设备返回 false；锁屏显示判断必须用 isKeyguardLocked。
    private fun locked() =
        context.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    companion object {
        private const val CLEARED_AT = "cleared_at"
        internal const val PAUSED_AT = "paused_at"
        internal const val RESUMED_AT = "resumed_at"

        /** 暂停时记录边界；关闭当前段由服务停止完成。 */
        internal fun recordPause(context: Context, at: Long) {
            context.getSharedPreferences("assistant_usage_local", Context.MODE_PRIVATE)
                .edit().putLong(PAUSED_AT, at).apply()
        }

        /** 恢复时抬高回填起点，严格不回填暂停期间。 */
        internal fun recordResume(context: Context, at: Long) {
            context.getSharedPreferences("assistant_usage_local", Context.MODE_PRIVATE)
                .edit().putLong(RESUMED_AT, at).apply()
        }
    }
}
