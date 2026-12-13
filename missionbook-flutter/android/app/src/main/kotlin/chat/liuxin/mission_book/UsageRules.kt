package chat.liuxin.mission_book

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
