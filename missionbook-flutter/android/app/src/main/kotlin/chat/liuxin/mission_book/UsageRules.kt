package chat.liuxin.mission_book

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.os.Build
import kotlin.math.max
import kotlin.math.min

/**
 * 系统界面/桌面/权限控制器/文件选择器不进入应用前台统计。
 *
 * Dart `excludedUsagePackages` 保持同一集合；分别在采集、系统聚合与历史 JSONL
 * 读取三处过滤，避免旧日志绕过新口径。
 */
internal object UsagePackages {
    val EXCLUDED: Set<String> = setOf(
        "com.android.systemui",
        "android",
        "com.android.intentresolver",
        "com.android.launcher3",
        "com.miui.home",
        "com.android.permissioncontroller",
        "com.google.android.permissioncontroller",
    )

    fun isExcluded(packageName: String?): Boolean =
        packageName.isNullOrBlank() || packageName in EXCLUDED

    private var cachedHomes = emptySet<String>()
    private var homesReadAt = -60_000L

    @Synchronized
    fun systemPackages(context: Context): Set<String> {
        val now = SystemClock.elapsedRealtime()
        if (now - homesReadAt >= 30_000L) {
            val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            cachedHomes = context.packageManager.queryIntentActivities(home, 0)
                .map { it.activityInfo.packageName }.toSet()
            homesReadAt = now
        }
        return EXCLUDED + cachedHomes
    }

    fun launchable(context: Context): List<Map<String, String>> {
        val pm = context.packageManager
        val excluded = systemPackages(context) + context.packageName
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(launcher, 0).asSequence()
            .filter { it.activityInfo.packageName !in excluded }
            .distinctBy { it.activityInfo.packageName }
            .map { mapOf("key" to it.activityInfo.packageName, "label" to it.loadLabel(pm).toString()) }
            .sortedBy { it["label"] }.toList()
    }
}

/**
 * 使用事件回填的纯规则，便于 JVM 回归而不依赖 UsageStatsManager。
 */
internal object UsageEventRules {
    fun backfillBegin(
        end: Long,
        windowStart: Long,
        clearedAt: Long,
        pausedAt: Long,
        resumedAt: Long,
        latestEnd: Long?,
    ): Long = maxOf(windowStart, clearedAt, pausedAt, resumedAt, latestEnd ?: 0L)
        .coerceAtMost(end)

    fun tailEnd(end: Long, lastEventAt: Long): Long = min(end, max(lastEventAt, 0L))

    fun nextCursor(
        cursor: Long,
        sliceEnd: Long,
        lastEventAt: Long,
        hasNextEvent: Boolean,
    ): Long = if (hasNextEvent) max(cursor + 1, lastEventAt).coerceAtMost(sliceEnd) else sliceEnd

    fun canRestoreOnKeyguardHidden(
        screenInteractive: Boolean,
        currentPackage: String?,
        lastForeground: String?,
    ): Boolean = screenInteractive && currentPackage == null &&
        !UsagePackages.isExcluded(lastForeground)
}

/**
 * 系统日聚合的只读核对入口：只返回按天包级总量与亮屏合计，不含事件流。
 * 目标 HyperOS 的 INTERVAL_DAILY 跨本地午夜，当前页面/组件不启用它。
 */
internal object UsageSystemAggregate {
    fun query(context: Context, start: Long, end: Long): Map<String, Any?> {
        if (!AssistantUsageMonitorService.usageAllowed(context)) {
            return mapOf("ok" to false, "reason" to "permission_missing")
        }
        if (end <= start || end - start > 32L * 24L * 60L * 60L * 1000L) {
            return mapOf("ok" to false, "reason" to "invalid_range")
        }
        val manager = context.getSystemService(UsageStatsManager::class.java)
            ?: return mapOf("ok" to false, "reason" to "internal")
        val labels = HashMap<String, String>()
        val apps = manager.queryUsageStats(UsageStatsManager.INTERVAL_DAILY, start, end)
            ?.asSequence()
            ?.filter { !UsagePackages.isExcluded(it.packageName) }
            ?.filter { it.totalTimeInForeground > 0 }
            ?.groupBy { it.packageName }
            ?.map { (pkg, values) ->
                val label = labels.getOrPut(pkg) {
                    runCatching {
                        context.packageManager.getApplicationInfo(pkg, 0)
                            .loadLabel(context.packageManager).toString().trim().take(80)
                    }.getOrNull()?.ifEmpty { null } ?: pkg
                }
                mapOf(
                    "package" to pkg,
                    "label" to label,
                    "foregroundMs" to values.sumOf { it.totalTimeInForeground },
                    "lastUsedAt" to values.maxOf { it.lastTimeUsed },
                )
            }
            ?.toList()
            ?: emptyList()
        val screenOnMs = if (Build.VERSION.SDK_INT >= 28) {
            runCatching {
                manager.queryEventStats(UsageStatsManager.INTERVAL_DAILY, start, end)
                    ?.filter { it.eventType == UsageEvents.Event.SCREEN_INTERACTIVE }
                    ?.sumOf { it.totalTime }
            }.getOrNull()
        } else null
        return mapOf(
            "ok" to true,
            "apps" to apps,
            "screenOnMs" to screenOnMs,
            "selfPackage" to context.packageName,
        )
    }
}
