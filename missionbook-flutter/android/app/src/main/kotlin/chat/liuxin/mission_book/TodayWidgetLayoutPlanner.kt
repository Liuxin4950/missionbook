package chat.liuxin.mission_book

import kotlin.math.ceil
import kotlin.math.roundToInt

/**
 * 尺寸类别与 provider 一一对应；public 因为它出现在 provider 构造参数上，
 * 其余规划器类型保持 internal。
 */
enum class WidgetSizeClass(val wire: String) {
    BAR("bar"),
    SMALL("small"),
    MEDIUM("medium"),
    LARGE("large"),
    ;

    companion object {
        fun fromWire(value: String?): WidgetSizeClass? = entries.firstOrNull { it.wire == value }
    }
}

/** 快照状态：没有当日快照是「等待同步」，有快照但零项才是真空日。 */
internal enum class WidgetSnapshotState { WAITING, EMPTY, DATA }

/** 一档实际的桌面版式，由实例宽高决定。 */
internal enum class TodayWidgetLayout(val wire: String) {
    BAR("bar"),
    SMALL("small"),
    MEDIUM_PHONE("mediumPhone"),
    MEDIUM_TABLET("mediumTablet"),
    LARGE_PHONE("largePhone"),
    LARGE_TABLET("largeTablet"),
}

/** 一条待显示任务；文字与阶段都由快照方提供，规划器不查库、不推算。 */
internal data class WidgetItem(
    val id: String,
    val title: String,
    val startText: String?,
    val endText: String?,
    val statusText: String?,
    val flexibleTime: Boolean,
    val currentSlot: Boolean,
    val progressText: String?,
    val locationText: String? = null,
    /** 语义色调：active=进行中，attention=暂停/待确认，muted=已结束，neutral=待开始。 */
    val statusTone: String = STATUS_TONE_NEUTRAL,
) {
    companion object {
        const val STATUS_TONE_ACTIVE = "active"
        const val STATUS_TONE_ATTENTION = "attention"
        const val STATUS_TONE_MUTED = "muted"
        const val STATUS_TONE_NEUTRAL = "neutral"

        /** 快照阶段 → 色调；未知阶段按中性处理，不改变阶段文字本身。 */
        fun toneForPhase(phase: String): String = when (phase) {
            "running" -> STATUS_TONE_ACTIVE
            "paused", "reportPending", "evidencePending" -> STATUS_TONE_ATTENTION
            "closed", "cancelled" -> STATUS_TONE_MUTED
            else -> STATUS_TONE_NEUTRAL
        }
    }
}

/**
 * 字体度量抽象：Android 用 `TextPaint` + `TypedValue.deriveDimension`（API 34+ 非线性缩放）实现，
 * 单测用可控的近似实现。单位统一为 px。
 */
internal interface WidgetTextMetrics {
    fun textWidthPx(text: String, sizeSp: Int): Float

    fun lineHeightPx(sizeSp: Int): Float
}

/**
 * 契约第 3 节的颜色角色，ARGB。规划器只选角色，不做动态取色。
 *
 * [accentText] 是落在普通表面上的强调文字（森林绿系）；
 * [accentSurface] 是柑橘强调面，只配 [onAccent] 深色文字，二者对比度固定。
 */
internal data class WidgetColors(
    val surface: Int,
    val content: Int,
    val rowSurface: Int,
    val spine: Int,
    val primaryText: Int,
    val secondaryText: Int,
    val accentText: Int,
    val accentSurface: Int,
    val onAccent: Int,
    val warn: Int,
    val hairline: Int,
)

/**
 * 已本地化的文案与格式。Android 从资源构造，单测直接给字面量。
 *
 * [more] 生成尾部「另有 N 项」；[count] 生成头部「+N」；[timeRange] 生成「开始–结束」；
 * [metaJoin] 把时间与阶段拼成一行辅助信息。
 */
internal class WidgetLabels(
    val title: String,
    val date: String,
    val waiting: String,
    val empty: String,
    val open: String,
    val untitled: String,
    val flexible: String,
    val more: (Int) -> String,
    val count: (Int) -> String,
    val timeRange: (String, String) -> String,
    val metaJoin: (String, String) -> String,
    val tomorrow: (Int) -> String = { "明日 · $it 项" },
    val stats: (Int, Int) -> String = { done, total -> "今日已完成 $done / $total" },
    val emptyHint: String = "日程空下来，按自己的节奏来",
    val waitingHint: String = "正在读取今天的安排",
    val nextLabel: String = "接下来",
    val nextEmpty: String = "暂无下一项",
    val followUp: String = "后续安排",
    val now: String = "当前",
    val focus: String = "今日焦点",
    val view: String = "查看 ›",
    val viewAll: String = "查看全部 ›",
    val viewToday: String = "查看今日安排 ›",
    val arrange: String = "今日安排",
    val moreShort: (Int) -> String = { "另有 $it 项" },
    val moreStill: (Int) -> String = { "还有 $it 项" },
    val itemsTrailing: (Int) -> String = { "$it 项 ›" },
    val countItems: (Int) -> String = { "$it 项" },
)

internal data class WidgetRowPlan(
    val id: String,
    val time: String?,
    val title: String,
    val status: String?,
    val showTime: Boolean,
    val showStatus: Boolean,
    val titleMaxLines: Int,
    val progress: String?,
    val currentSlot: Boolean,
    val contentDescription: String,
    val location: String? = null,
    val statusTone: String = WidgetItem.STATUS_TONE_NEUTRAL,
    /** 已完成：列表里显示删除线与弱化文字。 */
    val done: Boolean = false,
)

internal data class WidgetHeaderPlan(
    val visible: Boolean,
    val left: String,
    /** 右侧日期与项数合并文案；关闭日期时只留项数。 */
    val right: String,
    /** 只有 2×1 摘要条的「+N」计数会放在题头。 */
    val count: String?,
)

internal data class WidgetFooterPlan(
    /** 只有尾部「另有 N 项」是可点尾部；头部计数时 `visible=false` 但 [kind] 仍是 `headerCount`。 */
    val visible: Boolean,
    val kind: String,
    val text: String?,
)

internal data class WidgetPlanMetrics(
    val horizontalPaddingDp: Int,
    val verticalPaddingDp: Int,
    val rowPaddingDp: Int,
    val rowGapDp: Int,
    val radiusDp: Int,
    val headerSp: Int,
    val taskSp: Int,
    val metaSp: Int,
    val headerHeightDp: Int,
    val footerHeightDp: Int,
    val rowHeightDp: Int,
    val horizontalPaddingPx: Int,
    val verticalPaddingPx: Int,
    val rowPaddingPx: Int,
    val rowGapPx: Int,
    val headerHeightPx: Int,
    val footerHeightPx: Int,
    val rowHeightPx: Int,
    val rowStartInsetPx: Int,
    val rowEndInsetPx: Int,
    /** 行内容需要额外增加的上下留白（px，单边），用于在宿主忽略固定行高时把行撑到规划高度。 */
    val rowExtraPaddingPx: Int = 0,
    /** 行内时间列宽度（dp）：平板宽栏 100dp，窄栏/手机 76dp，Provider 据此选择行布局。 */
    val timeColumnWidthDp: Int = 76,
    /** 焦点块（当前任务）的规划高度；短信/中卡用于让容器撑满。 */
    val featuredHeightPx: Int = 0,
)

internal data class WidgetPlan(
    val sizeClass: WidgetSizeClass,
    val style: String,
    /** 已解析的 `light` / `dark`（`system` 由调用方按系统夜间模式解析后再传入）。 */
    val theme: String,
    val colors: WidgetColors,
    val metrics: WidgetPlanMetrics,
    val header: WidgetHeaderPlan,
    val rows: List<WidgetRowPlan>,
    val footer: WidgetFooterPlan,
    val empty: String,
    val overflow: String,
    /** `stacked` / `wide` / `bar`：兼容旧回执。 */
    val rowLayout: String,
    val spineVisible: Boolean,
    val dividerVisible: Boolean,
    /** 今日任务已全部展示且有明日快照时的次级摘要；不占任务行。 */
    val tomorrow: String? = null,
    val layout: TodayWidgetLayout = TodayWidgetLayout.MEDIUM_PHONE,
    /** 小/中卡片的当前任务焦点块。 */
    val featured: WidgetRowPlan? = null,
    /** 4×2 手机卡右侧的「接下来」一条。 */
    val next: WidgetRowPlan? = null,
    val footerLeft: String? = null,
    val footerRight: String? = null,
    /** 平板大卡右栏「今日完成」计数。 */
    val doneCount: String? = null,
) {
    val visibleRowCount: Int get() = rows.size

    companion object {
        const val EMPTY_NONE = "none"
        const val EMPTY_WAITING = "waiting"
        const val EMPTY_EMPTY = "empty"

        const val OVERFLOW_NONE = "none"
        const val OVERFLOW_TIGHT = "tight"
        const val OVERFLOW_HEADER_ONLY = "headerOnly"

        const val FOOTER_NONE = "none"
        const val FOOTER_MORE = "more"
        const val FOOTER_HEADER_COUNT = "headerCount"

        const val ROW_LAYOUT_STACKED = "stacked"
        const val ROW_LAYOUT_WIDE = "wide"
        const val ROW_LAYOUT_BAR = "bar"

        const val THEME_LIGHT = "light"
        const val THEME_DARK = "dark"
    }
}

internal data class WidgetTwoColumnRequest(
    val widthPx: Int,
    val heightPx: Int,
    val density: Float,
    val textMetrics: WidgetTextMetrics,
    val appearance: TodayWidgetAppearance,
    val theme: String,
    val leftState: WidgetSnapshotState,
    val leftItems: List<WidgetItem>,
    val leftTotal: Int,
    val leftLabels: WidgetLabels,
    val rightState: WidgetSnapshotState,
    val rightItems: List<WidgetItem>,
    val rightTotal: Int,
    val rightLabels: WidgetLabels,
    val statsText: String,
    val completedCount: Int = 0,
)

internal data class WidgetTwoColumnPlan(
    val left: WidgetPlan,
    val right: WidgetPlan,
    val statsText: String,
    val doneCount: String?,
    val contentDescription: String,
)

/** 4×4 平板：左栏今日任务时间线，右栏明日预览 + 今日完成统计。 */
internal object TodayWidgetTwoColumnPlanner {
    // 分隔线 1dp + 两侧 16dp 留白，与 today_widget_two_column.xml 一致。
    private const val COLUMN_GAP_DP = 33f

    fun plan(request: WidgetTwoColumnRequest): WidgetTwoColumnPlan {
        val density = request.density
        val hPad = Math.round(request.appearance.horizontalPaddingDp * density)
        val vPad = Math.round(request.appearance.verticalPaddingDp * density)
        val usableWidth = (request.widthPx - 2 * hPad).coerceAtLeast(1)
        val usableHeight = (request.heightPx - 2 * vPad).coerceAtLeast(1)
        val gap = Math.round(COLUMN_GAP_DP * density)
        val leftWidth = ((usableWidth - gap) * 0.55f).toInt().coerceAtLeast(1)
        val rightWidth = (usableWidth - gap - leftWidth).coerceAtLeast(1)
        // 左栏够宽才用 100dp 时间列；窄栏退回 76dp，给标题留出空间。
        val timeColumnWidthDp = if (leftWidth / density >= 210f) 100f else 76f
        val left = TodayWidgetLayoutPlanner.planTabletTodayColumn(
            WidgetPlanRequest(
                sizeClass = WidgetSizeClass.LARGE,
                widthPx = leftWidth + 2 * hPad,
                heightPx = usableHeight + 2 * vPad,
                density = density,
                textMetrics = request.textMetrics,
                appearance = request.appearance,
                state = request.leftState,
                items = request.leftItems,
                total = request.leftTotal,
                labels = request.leftLabels,
                theme = request.theme,
                compact = false,
                timeColumnWidthDp = timeColumnWidthDp,
            ),
        )
        val right = TodayWidgetLayoutPlanner.planTabletTomorrowColumn(
            WidgetPlanRequest(
                sizeClass = WidgetSizeClass.LARGE,
                widthPx = rightWidth + 2 * hPad,
                heightPx = usableHeight + 2 * vPad,
                density = density,
                textMetrics = request.textMetrics,
                appearance = request.appearance,
                state = request.rightState,
                items = request.rightItems,
                total = request.rightTotal,
                labels = request.rightLabels,
                theme = request.theme,
                compact = false,
            ),
        )
        val doneCount = if (request.completedCount > 0) request.completedCount.toString() else "0"
        val description = buildString {
            append("今日任务；").append(request.leftLabels.title)
            append("，").append(left.rows.size).append(" 项可见")
            append("；").append(request.statsText)
            append("；").append(request.rightLabels.title)
            if (right.rows.isNotEmpty()) {
                append("，").append(right.rows.take(3).joinToString("，") { it.title })
            }
        }
        return WidgetTwoColumnPlan(left, right, request.statsText, doneCount, description)
    }
}

internal data class WidgetPlanRequest(
    val sizeClass: WidgetSizeClass,
    /** Launcher 实际报出的可用宽（px），已含 Launcher 自己的内边距。 */
    val widthPx: Int,
    val heightPx: Int,
    val density: Float,
    val textMetrics: WidgetTextMetrics,
    val appearance: TodayWidgetAppearance,
    val state: WidgetSnapshotState,
    /** 快照里的条目（已按展示顺序）；焦点条目由 [featuredItem] 单独传入。 */
    val items: List<WidgetItem>,
    /** 当日任务总数，用来算「另有 N 项」与头部 +N，不把上限当总数。 */
    val total: Int,
    val labels: WidgetLabels,
    /** 已解析主题：`light` / `dark`。 */
    val theme: String,
    /** 兼容字段：布局由实际宽高决定，不再依赖 provider 类型。 */
    val compact: Boolean = sizeClass == WidgetSizeClass.SMALL,
    /** 明日总项数；兼容旧布局。 */
    val tomorrowTotal: Int = 0,
    /** 内容耗尽后单行可伸展的上限；两栏右栏允许更舒展。 */
    val maxRowHeightDp: Float = 72f,
    /** 小/中卡要突出显示的当前任务。 */
    val featuredItem: WidgetItem? = null,
    /** 行内时间列预算（dp）：范围放不下时退化为开始时间，避免省略号。 */
    val timeColumnWidthDp: Float = 76f,
)

/**
 * 桌面小组件的纯布局规划器（新视觉）：先算再建。
 *
 * 版式按实例实际宽高连续选择：2×1 摘要条、2×2 焦点卡、4×2 手机卡、
 * 4×2 平板网格、4×4 手机时间线、4×4 平板双栏；字号与间距仍尊重外观设置。
 * 规划器不引用 Android 类型，RemoteViews 与设置预览共用同一份 [WidgetPlan]。
 */
internal object TodayWidgetLayoutPlanner {
    private const val HEADER_MIN_DP = 22f
    private const val FOOTER_MIN_DP = 18f
    private const val ROW_MIN_DP = 26f
    private const val FEATURED_MIN_DP = 58f
    private const val META_GAP_DP = 3f
    private const val SECTION_GAP_DP = 5f
    private const val ROW_START_INSET_DP = 2f
    private const val ROW_END_INSET_DP = 2f
    private const val SPINE_WIDTH_DP = 3f
    private const val SPINE_GAP_DP = 7f

    /**
     * 契约第 3 节的明亮/深色令牌，与 `lib/core/theme/colors.dart` 同源：
     * 暖白/深中性外底、白色/深卡片面、森林绿文字强调、柑橘强调面 + 深色 onAccent。
     */
    private val lightColors = WidgetColors(
        surface = 0xFFF7F8F5.toInt(),
        content = 0xFFFFFFFF.toInt(),
        rowSurface = 0xFFF0F2EE.toInt(),
        spine = 0xFF244D3D.toInt(),
        primaryText = 0xFF282E2A.toInt(),
        secondaryText = 0xFF626A64.toInt(),
        accentText = 0xFF244D3D.toInt(),
        accentSurface = 0xFFD9F28B.toInt(),
        onAccent = 0xFF282E2A.toInt(),
        warn = 0xFF805D28.toInt(),
        hairline = 0xFFE0E5DD.toInt(),
    )
    private val darkColors = WidgetColors(
        surface = 0xFF121513.toInt(),
        content = 0xFF1B211D.toInt(),
        rowSurface = 0xFF252B26.toInt(),
        spine = 0xFFA8CFB8.toInt(),
        primaryText = 0xFFE7EBE6.toInt(),
        secondaryText = 0xFFA2AAA3.toInt(),
        accentText = 0xFFA8CFB8.toInt(),
        accentSurface = 0xFFD9F28B.toInt(),
        onAccent = 0xFF12231A.toInt(),
        warn = 0xFFDAB879.toInt(),
        hairline = 0xFF333A34.toInt(),
    )

    fun colors(theme: String): WidgetColors =
        if (theme == WidgetPlan.THEME_DARK) darkColors else lightColors

    /** 与桌面渲染、设置预览共用的版式判定。 */
    fun chooseLayout(
        sizeClass: WidgetSizeClass,
        widthDp: Float,
        heightDp: Float,
    ): TodayWidgetLayout = when {
        sizeClass == WidgetSizeClass.BAR -> TodayWidgetLayout.BAR
        widthDp <= 160f && heightDp <= 160f -> TodayWidgetLayout.SMALL
        // 双栏左栏要放下 100dp 时间列 + 标题 + 状态，窄于 420dp 时改用单栏，
        // 否则标题会被时间列挤成 0 宽。
        widthDp >= 420f && heightDp >= 280f && widthDp / heightDp <= 2.35f ->
            TodayWidgetLayout.LARGE_TABLET
        widthDp >= 350f && heightDp >= 140f -> TodayWidgetLayout.MEDIUM_TABLET
        heightDp <= 200f -> TodayWidgetLayout.MEDIUM_PHONE
        else -> TodayWidgetLayout.LARGE_PHONE
    }

    fun plan(request: WidgetPlanRequest): WidgetPlan {
        val widthDp = request.widthPx / request.density
        val heightDp = request.heightPx / request.density
        return when (chooseLayout(request.sizeClass, widthDp, heightDp)) {
            TodayWidgetLayout.BAR -> planBar(request)
            TodayWidgetLayout.SMALL -> planSmall(request)
            TodayWidgetLayout.MEDIUM_PHONE -> planMediumPhone(request)
            TodayWidgetLayout.MEDIUM_TABLET -> planMediumTablet(request)
            TodayWidgetLayout.LARGE_PHONE -> planLargePhone(request)
            // 双栏由 provider 单独调用 TodayWidgetTwoColumnPlanner；
            // 直接 preview 到 4×4 平板时按左栏规则给出一份可渲染计划。
            TodayWidgetLayout.LARGE_TABLET -> planTabletTodayColumn(
                request.copy(
                    timeColumnWidthDp = if (widthDp >= 480f) 100f else 76f,
                ),
            )
        }
    }

    /** 2×1 摘要条：日期 / 当前任务 / 剩余数。 */
    fun planBar(request: WidgetPlanRequest): WidgetPlan {
        val density = request.density
        val colors = colors(request.theme)
        val featured = request.featuredItem ?: request.items.firstOrNull()
        val hasData = request.state == WidgetSnapshotState.DATA && featured != null
        val title = when {
            request.state == WidgetSnapshotState.WAITING -> request.labels.waiting
            request.state == WidgetSnapshotState.EMPTY || !hasData -> request.labels.empty
            else -> featured!!.title.ifBlank { request.labels.untitled }
        }
        val remaining = (request.total - 1).coerceAtLeast(0)
        val metrics = WidgetPlanMetrics(
            horizontalPaddingDp = 10,
            verticalPaddingDp = 4,
            rowPaddingDp = 0,
            rowGapDp = 0,
            radiusDp = request.appearance.radiusDp,
            headerSp = 12,
            taskSp = 12,
            metaSp = 10,
            headerHeightDp = 0,
            footerHeightDp = 0,
            rowHeightDp = 0,
            horizontalPaddingPx = Math.round(10 * density),
            verticalPaddingPx = Math.round(4 * density),
            rowPaddingPx = 0,
            rowGapPx = 0,
            headerHeightPx = 0,
            footerHeightPx = 0,
            rowHeightPx = 0,
            rowStartInsetPx = 0,
            rowEndInsetPx = 0,
        )
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = request.appearance.style,
            theme = request.theme,
            colors = colors,
            metrics = metrics,
            header = WidgetHeaderPlan(
                visible = true,
                left = title,
                right = request.labels.date,
                count = if (hasData && remaining > 0) request.labels.count(remaining) else null,
            ),
            rows = emptyList(),
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = when {
                request.state == WidgetSnapshotState.WAITING -> WidgetPlan.EMPTY_WAITING
                request.state == WidgetSnapshotState.EMPTY || !hasData -> WidgetPlan.EMPTY_EMPTY
                else -> WidgetPlan.EMPTY_NONE
            },
            overflow = WidgetPlan.OVERFLOW_NONE,
            rowLayout = WidgetPlan.ROW_LAYOUT_BAR,
            spineVisible = false,
            dividerVisible = false,
            layout = TodayWidgetLayout.BAR,
        )
    }

    /** 2×2 焦点卡：当前任务块 + 底部入口。 */
    private fun planSmall(request: WidgetPlanRequest): WidgetPlan {
        val density = request.density
        val appearance = request.appearance
        val metrics = baseMetrics(request)
        val usableH = (request.heightPx - 2 * metrics.verticalPaddingPx).toFloat().coerceAtLeast(1f)
        val featuredSpace = (usableH - metrics.headerHeightPx - metrics.footerHeightPx -
            dp(SECTION_GAP_DP, density) * 2).coerceAtLeast(1f)
        val featured = request.featuredItem ?: request.items.firstOrNull()
        val planMetrics = metrics.copy(
            rowHeightPx = featuredSpace.toInt(),
            featuredHeightPx = featuredSpace.toInt(),
        )
        if (request.state != WidgetSnapshotState.DATA || featured == null) {
            return emptyPlan(request, TodayWidgetLayout.SMALL, planMetrics)
        }
        val titleLines = if (featuredSpace >= dp(64f, density)) 2 else 1
        val smallBudgetDp = (request.widthPx / density - appearance.horizontalPaddingDp * 2f - 12f)
            .coerceAtLeast(48f)
        val row = featuredRow(
            request = request,
            item = featured,
            timeMode = appearance.timeMode,
            titleMaxLines = titleLines,
            currentLabel = null,
            withLocation = featuredSpace >= dp(76f, density),
            timeBudgetDp = smallBudgetDp,
        )
        val remaining = (request.total - 1).coerceAtLeast(0)
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = appearance.style,
            theme = request.theme,
            colors = colors(request.theme),
            metrics = planMetrics,
            header = header(request, count = null),
            rows = emptyList(),
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = WidgetPlan.EMPTY_NONE,
            overflow = WidgetPlan.OVERFLOW_NONE,
            rowLayout = WidgetPlan.ROW_LAYOUT_STACKED,
            spineVisible = false,
            dividerVisible = false,
            layout = TodayWidgetLayout.SMALL,
            featured = row,
            footerLeft = if (remaining > 0) request.labels.moreShort(remaining) else request.labels.focus,
            footerRight = request.labels.view,
            doneCount = null,
        )
    }

    /** 4×2 手机卡：当前任务 + 「接下来」双栏 + 底部计数。 */
    private fun planMediumPhone(request: WidgetPlanRequest): WidgetPlan {
        val density = request.density
        val appearance = request.appearance
        val metrics = baseMetrics(request)
        val usableH = (request.heightPx - 2 * metrics.verticalPaddingPx).toFloat().coerceAtLeast(1f)
        val duoH = (usableH - metrics.headerHeightPx - metrics.footerHeightPx -
            dp(SECTION_GAP_DP, density) * 2).coerceAtLeast(1f)
        val featured = request.featuredItem ?: request.items.firstOrNull()
        val planMetrics = metrics.copy(
            rowHeightPx = duoH.toInt(),
            featuredHeightPx = duoH.toInt(),
        )
        if (request.state != WidgetSnapshotState.DATA || featured == null) {
            return emptyPlan(request, TodayWidgetLayout.MEDIUM_PHONE, planMetrics)
        }
        val timeMode = request.appearance.timeMode
        val colWidthDp = ((request.widthPx / density - appearance.horizontalPaddingDp * 2f - 25f) / 2f - 12f)
            .coerceAtLeast(56f)
        val next = request.items.firstOrNull { it.id != featured.id && it.statusTone != WidgetItem.STATUS_TONE_MUTED }
        val remaining = (request.total - 2).coerceAtLeast(0)
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = appearance.style,
            theme = request.theme,
            colors = colors(request.theme),
            metrics = planMetrics,
            header = header(request, count = null),
            rows = emptyList(),
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = WidgetPlan.EMPTY_NONE,
            overflow = WidgetPlan.OVERFLOW_NONE,
            rowLayout = WidgetPlan.ROW_LAYOUT_STACKED,
            spineVisible = false,
            dividerVisible = false,
            layout = TodayWidgetLayout.MEDIUM_PHONE,
            featured = featuredRow(
                request = request,
                item = featured,
                timeMode = timeMode,
                titleMaxLines = 2,
                currentLabel = null,
                timeBudgetDp = colWidthDp,
            ),
            next = next?.let {
                buildRow(
                    request = request,
                    item = it,
                    timeMode = timeMode,
                    titleMaxLines = 2,
                    progress = null,
                    currentLabel = null,
                    withLocation = true,
                    timeBudgetDp = colWidthDp,
                )
            },
            footerLeft = if (remaining > 0) {
                request.labels.moreStill(remaining)
            } else {
                request.labels.arrange
            },
            footerRight = request.labels.itemsTrailing(request.total),
            doneCount = null,
        )
    }

    /** 4×2 平板网格：两列行，题头右侧日期 + 项数，底部入口。 */
    private fun planMediumTablet(request: WidgetPlanRequest): WidgetPlan {
        val density = request.density
        val appearance = request.appearance
        val metrics = baseMetrics(request)
        val usableH = (request.heightPx - 2 * metrics.verticalPaddingPx).toFloat().coerceAtLeast(1f)
        val rowsArea = (usableH - metrics.headerHeightPx - metrics.footerHeightPx -
            dp(SECTION_GAP_DP, density)).coerceAtLeast(1f)
        // 地点行会占第二行，容量按带地点估算，避免挤到尾部。
        val locationLine = line(request, appearance.metaSp) + dp(2f, density)
        val locationAware = appearance.showDetails &&
            request.items.take(8).any { !it.locationText.isNullOrBlank() }
        val rowMin = maxOf(
            dp(ROW_MIN_DP, density),
            line(request, appearance.taskSp) + dp(8f, density),
        ) + if (locationAware) locationLine else 0f
        val maxRows = ((rowsArea / rowMin).toInt().coerceAtLeast(1)) * 2
        val visible = minOf(request.items.size, maxRows, 8)
        if (request.state != WidgetSnapshotState.DATA || visible == 0) {
            return emptyPlan(request, TodayWidgetLayout.MEDIUM_TABLET, metrics)
        }
        val rowH = rowsArea / ceil(visible / 2f)
        val rows = request.items.take(visible).map {
            listRow(
                request = request,
                item = it,
                timeMode = request.appearance.timeMode,
                titleMaxLines = 1,
            )
        }
        val remaining = (request.total - visible).coerceAtLeast(0)
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = appearance.style,
            theme = request.theme,
            colors = colors(request.theme),
            metrics = metrics.copy(
                rowHeightPx = rowH.toInt(),
                rowExtraPaddingPx = 0,
            ),
            header = header(request, count = null),
            rows = rows,
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = WidgetPlan.EMPTY_NONE,
            overflow = if (remaining > 0) WidgetPlan.OVERFLOW_TIGHT else WidgetPlan.OVERFLOW_NONE,
            rowLayout = WidgetPlan.ROW_LAYOUT_WIDE,
            spineVisible = false,
            dividerVisible = appearance.style == TodayWidgetAppearance.STYLE_PAPER,
            layout = TodayWidgetLayout.MEDIUM_TABLET,
            footerLeft = if (remaining > 0) {
                "${request.labels.moreShort(remaining)} · ${request.labels.viewToday}"
            } else {
                request.labels.viewToday
            },
            doneCount = null,
        )
    }

    /** 4×4 手机大卡：焦点行 + 时间线任务 + 底部入口。 */
    private fun planLargePhone(request: WidgetPlanRequest): WidgetPlan {
        val density = request.density
        val appearance = request.appearance
        val metrics = baseMetrics(request)
        val usableH = (request.heightPx - 2 * metrics.verticalPaddingPx).toFloat().coerceAtLeast(1f)
        val featured = request.featuredItem ?: request.items.firstOrNull()
        val locationLine = line(request, appearance.metaSp) + dp(2f, density)
        val featuredHasLocation = appearance.showDetails &&
            !featured?.locationText.isNullOrBlank()
        val naturalFocus = line(request, appearance.metaSp) * 2 +
            line(request, appearance.taskSp) + dp(10f, density) + dp(24f, density) +
            if (featuredHasLocation) locationLine else 0f
        val focusH = minOf(
            maxOf(dp(FEATURED_MIN_DP, density), naturalFocus),
            usableH * 0.42f,
        )
        val rowsArea = (usableH - metrics.headerHeightPx - metrics.footerHeightPx -
            dp(SECTION_GAP_DP, density) * 2 - focusH).coerceAtLeast(0f)
        if (request.state != WidgetSnapshotState.DATA || featured == null) {
            return emptyPlan(request, TodayWidgetLayout.LARGE_PHONE, metrics.copy(
                featuredHeightPx = focusH.toInt(),
            ))
        }
        val rest = request.items.filter { it.id != featured.id }
        val rowsLocationAware = appearance.showDetails &&
            rest.any { !it.locationText.isNullOrBlank() }
        val rowMin = maxOf(
            dp(ROW_MIN_DP, density),
            line(request, appearance.taskSp) + dp(8f, density),
        ) + if (rowsLocationAware) locationLine else 0f
        val visible = minOf(rest.size, (rowsArea / rowMin).toInt().coerceAtLeast(0))
        val rowH = if (visible > 0) (rowsArea / visible).toInt() else rowMin.toInt()
        val rows = rest.take(visible).map {
            listRow(
                request = request,
                item = it,
                timeMode = request.appearance.timeMode,
                titleMaxLines = 1,
            )
        }
        val remaining = (request.total - 1 - visible).coerceAtLeast(0)
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = appearance.style,
            theme = request.theme,
            colors = colors(request.theme),
            metrics = metrics.copy(
                rowHeightPx = rowH,
                featuredHeightPx = focusH.toInt(),
            ),
            header = header(request, count = null),
            rows = rows,
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = WidgetPlan.EMPTY_NONE,
            overflow = if (remaining > 0) WidgetPlan.OVERFLOW_TIGHT else WidgetPlan.OVERFLOW_NONE,
            rowLayout = WidgetPlan.ROW_LAYOUT_WIDE,
            spineVisible = false,
            dividerVisible = false,
            layout = TodayWidgetLayout.LARGE_PHONE,
            featured = featuredRow(
                request = request,
                item = featured,
                timeMode = appearance.timeMode,
                titleMaxLines = 1,
                currentLabel = request.labels.now,
            ),
            footerLeft = if (remaining > 0) request.labels.moreShort(remaining) else request.labels.arrange,
            footerRight = request.labels.viewAll,
            doneCount = null,
        )
    }

    /** 4×4 平板左栏：今日任务时间线（含当前行）+ 底部入口。 */
    internal fun planTabletTodayColumn(request: WidgetPlanRequest): WidgetPlan {
        val density = request.density
        val appearance = request.appearance
        val metrics = baseMetrics(request)
        val usableH = (request.heightPx - 2 * metrics.verticalPaddingPx).toFloat().coerceAtLeast(1f)
        val rowsArea = (usableH - metrics.headerHeightPx - metrics.footerHeightPx -
            dp(SECTION_GAP_DP, density)).coerceAtLeast(1f)
        val locationLine = line(request, appearance.metaSp) + dp(2f, density)
        val locationAware = appearance.showDetails &&
            request.items.any { !it.locationText.isNullOrBlank() }
        val rowMin = maxOf(
            40f * density,
            line(request, appearance.taskSp) + dp(18f, density),
        ) + if (locationAware) locationLine else 0f
        if (request.state != WidgetSnapshotState.DATA || request.items.isEmpty()) {
            return emptyPlan(request, TodayWidgetLayout.LARGE_TABLET, metrics)
        }
        val visible = minOf(request.items.size, (rowsArea / rowMin).toInt().coerceAtLeast(1))
        val rowH = rowsArea / visible
        val rows = request.items.take(visible).map {
            listRow(
                request = request,
                item = it,
                timeMode = request.appearance.timeMode,
                titleMaxLines = 1,
            )
        }
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = appearance.style,
            theme = request.theme,
            colors = colors(request.theme),
            metrics = metrics.copy(
                rowHeightPx = rowH.toInt(),
                timeColumnWidthDp = Math.round(request.timeColumnWidthDp),
            ),
            header = header(request, count = null),
            rows = rows,
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = WidgetPlan.EMPTY_NONE,
            overflow = if (visible < request.total) WidgetPlan.OVERFLOW_TIGHT else WidgetPlan.OVERFLOW_NONE,
            rowLayout = WidgetPlan.ROW_LAYOUT_WIDE,
            spineVisible = false,
            dividerVisible = false,
            layout = TodayWidgetLayout.LARGE_TABLET,
            footerLeft = request.labels.viewToday,
            doneCount = null,
        )
    }

    /** 4×4 平板右栏：明日预览（时间 + 任务名）+ 今日完成统计。 */
    internal fun planTabletTomorrowColumn(request: WidgetPlanRequest): WidgetPlan {
        val density = request.density
        val appearance = request.appearance
        val metrics = baseMetrics(request)
        val title = request.labels.title
        val rows = if (request.state == WidgetSnapshotState.DATA) {
            request.items.map {
                listRow(
                    request = request,
                    item = it,
                    timeMode = appearance.timeMode,
                    titleMaxLines = 1,
                    // 明日预览保持「时间 + 任务名」两列，不带地点。
                    withLocation = false,
                )
            }
        } else {
            emptyList()
        }
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = appearance.style,
            theme = request.theme,
            colors = colors(request.theme),
            metrics = metrics.copy(rowHeightPx = Math.round(34 * density)),
            header = WidgetHeaderPlan(
                visible = true,
                left = title,
                right = "",
                count = null,
            ),
            rows = rows,
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = when {
                request.state == WidgetSnapshotState.WAITING -> WidgetPlan.EMPTY_WAITING
                request.items.isEmpty() -> WidgetPlan.EMPTY_EMPTY
                else -> WidgetPlan.EMPTY_NONE
            },
            overflow = WidgetPlan.OVERFLOW_NONE,
            rowLayout = WidgetPlan.ROW_LAYOUT_WIDE,
            spineVisible = false,
            dividerVisible = false,
            layout = TodayWidgetLayout.LARGE_TABLET,
            doneCount = null,
        )
    }

    private fun emptyPlan(
        request: WidgetPlanRequest,
        layout: TodayWidgetLayout,
        metrics: WidgetPlanMetrics,
    ): WidgetPlan {
        val empty = when (request.state) {
            WidgetSnapshotState.WAITING -> WidgetPlan.EMPTY_WAITING
            WidgetSnapshotState.EMPTY -> WidgetPlan.EMPTY_EMPTY
            else -> WidgetPlan.EMPTY_EMPTY
        }
        return WidgetPlan(
            sizeClass = request.sizeClass,
            style = request.appearance.style,
            theme = request.theme,
            colors = colors(request.theme),
            metrics = metrics,
            header = header(request, count = null),
            rows = emptyList(),
            footer = WidgetFooterPlan(false, WidgetPlan.FOOTER_NONE, null),
            empty = empty,
            overflow = WidgetPlan.OVERFLOW_NONE,
            rowLayout = if (layout == TodayWidgetLayout.SMALL ||
                layout == TodayWidgetLayout.MEDIUM_PHONE
            ) {
                WidgetPlan.ROW_LAYOUT_STACKED
            } else {
                WidgetPlan.ROW_LAYOUT_WIDE
            },
            spineVisible = false,
            dividerVisible = false,
            layout = layout,
        )
    }

    private fun baseMetrics(request: WidgetPlanRequest): WidgetPlanMetrics {
        val appearance = request.appearance
        val density = request.density
        val hPad = px(appearance.horizontalPaddingDp, density)
        val vPad = px(appearance.verticalPaddingDp, density)
        val headerH = maxOf(
            dp(HEADER_MIN_DP, density),
            maxOf(line(request, appearance.headerSp), line(request, appearance.metaSp)),
        )
        val footerH = maxOf(dp(FOOTER_MIN_DP, density), line(request, appearance.metaSp))
        return WidgetPlanMetrics(
            horizontalPaddingDp = appearance.horizontalPaddingDp,
            verticalPaddingDp = appearance.verticalPaddingDp,
            rowPaddingDp = appearance.rowPaddingDp,
            rowGapDp = appearance.rowGapDp,
            radiusDp = appearance.radiusDp,
            headerSp = appearance.headerSp,
            taskSp = appearance.taskSp,
            metaSp = appearance.metaSp,
            headerHeightDp = Math.round(headerH / density),
            footerHeightDp = Math.round(footerH / density),
            rowHeightDp = 0,
            horizontalPaddingPx = hPad,
            verticalPaddingPx = vPad,
            rowPaddingPx = px(appearance.rowPaddingDp, density),
            rowGapPx = px(appearance.rowGapDp, density),
            headerHeightPx = headerH.toInt(),
            footerHeightPx = footerH.toInt(),
            rowHeightPx = 0,
            rowStartInsetPx = px(ROW_START_INSET_DP.roundToInt(), density),
            rowEndInsetPx = px(ROW_END_INSET_DP.roundToInt(), density),
        )
    }

    private fun header(request: WidgetPlanRequest, count: String?): WidgetHeaderPlan {
        val countText = if (request.total > 0 && request.state == WidgetSnapshotState.DATA) {
            request.labels.countItems(request.total)
        } else {
            ""
        }
        val right = when {
            request.appearance.showDate && countText.isNotEmpty() ->
                "${request.labels.date}　$countText"
            request.appearance.showDate -> request.labels.date
            else -> countText
        }
        return WidgetHeaderPlan(
            visible = true,
            left = request.labels.title,
            right = right,
            count = count,
        )
    }

    private fun featuredRow(
        request: WidgetPlanRequest,
        item: WidgetItem,
        timeMode: String,
        titleMaxLines: Int,
        currentLabel: String?,
        withLocation: Boolean = true,
        timeBudgetDp: Float = (request.widthPx / request.density - request.appearance.horizontalPaddingDp * 2f - 12f)
            .coerceAtLeast(48f),
    ): WidgetRowPlan = buildRow(
        request = request,
        item = item,
        timeMode = timeMode,
        titleMaxLines = titleMaxLines,
        progress = item.progressText,
        currentLabel = currentLabel,
        withLocation = withLocation,
        timeBudgetDp = timeBudgetDp,
    )

    private fun listRow(
        request: WidgetPlanRequest,
        item: WidgetItem,
        timeMode: String,
        titleMaxLines: Int,
        withLocation: Boolean = true,
    ): WidgetRowPlan = buildRow(
        request = request,
        item = item,
        timeMode = timeMode,
        titleMaxLines = titleMaxLines,
        progress = null,
        currentLabel = null,
        withLocation = withLocation,
        timeBudgetDp = request.timeColumnWidthDp,
    )

    private fun buildRow(
        request: WidgetPlanRequest,
        item: WidgetItem,
        timeMode: String,
        titleMaxLines: Int,
        progress: String?,
        currentLabel: String?,
        withLocation: Boolean,
        timeBudgetDp: Float,
    ): WidgetRowPlan {
        val appearance = request.appearance
        val labels = request.labels
        val title = item.title.ifBlank { labels.untitled }
        val time = if (appearance.showDetails) {
            timeText(request, item, timeMode, labels, timeBudgetDp)
        } else {
            null
        }
        val status = if (appearance.showDetails && appearance.showStatus) {
            item.statusText
        } else {
            null
        }
        val location = if (withLocation && appearance.showDetails) {
            item.locationText?.trim()?.takeIf { it.isNotEmpty() }
        } else {
            null
        }
        val description = buildList {
            add(title)
            if (!time.isNullOrEmpty()) add(time)
            if (!location.isNullOrEmpty()) add(location)
            if (!status.isNullOrEmpty()) add(status)
            if (currentLabel != null) add(currentLabel)
        }.joinToString(", ")
        return WidgetRowPlan(
            id = item.id,
            time = time,
            title = title,
            status = status,
            showTime = !time.isNullOrEmpty(),
            showStatus = !status.isNullOrEmpty(),
            titleMaxLines = titleMaxLines,
            progress = progress,
            currentSlot = item.currentSlot,
            contentDescription = description,
            location = location,
            statusTone = item.statusTone,
            done = item.statusTone == WidgetItem.STATUS_TONE_MUTED,
        )
    }

    /** 时间文案：`none` 不显示；范围超出所在时间列时退化为开始时间，避免省略号。 */
    private fun timeText(
        request: WidgetPlanRequest,
        item: WidgetItem,
        mode: String,
        labels: WidgetLabels,
        timeBudgetDp: Float,
    ): String? {
        if (mode == TodayWidgetAppearance.TIME_NONE) return null
        val start = item.startText
        if (item.flexibleTime || start.isNullOrEmpty()) return labels.flexible
        val end = item.endText
        if (mode == TodayWidgetAppearance.TIME_RANGE && !end.isNullOrEmpty() && end != start) {
            val budgetPx = (timeBudgetDp - 2f) * request.density
            val range = labels.timeRange(start, end)
            if (request.textMetrics.textWidthPx(range, request.appearance.metaSp) <= budgetPx) {
                return range
            }
            return start
        }
        return start
    }

    private fun line(request: WidgetPlanRequest, sp: Int): Float =
        request.textMetrics.lineHeightPx(sp)

    private fun px(dp: Int, density: Float): Int = Math.round(dp * density)

    private fun dp(value: Float, density: Float): Float = value * density
}

/**
 * `previewAppearance` 回执的纯组装：把同一份 [WidgetPlan] 投影成契约 2.4 的字段集合。
 *
 * 放在纯 Kotlin 里是为了让键名、枚举字符串、`rowLayout` 映射与行字段都能在 JVM 单测对拍；
 * Android 侧只补充尺寸来源与示例快照，不在这里推导版式或颜色。
 */
internal object TodayWidgetPreviewPayload {
    fun build(
        plan: WidgetPlan,
        sizeClass: WidgetSizeClass,
        sizeSource: String,
        widthDp: Int,
        heightDp: Int,
    ): Map<String, Any?> = linkedMapOf(
        "version" to TodayWidgetAppearance.VERSION,
        "sizeClass" to sizeClass.wire,
        "sizeSource" to sizeSource,
        "widthDp" to widthDp,
        "heightDp" to heightDp,
        "theme" to plan.theme,
        "style" to plan.style,
        "layout" to plan.layout.wire,
        "colors" to linkedMapOf(
            "surface" to plan.colors.surface,
            "content" to plan.colors.content,
            "rowSurface" to plan.colors.rowSurface,
            "spine" to plan.colors.spine,
            "primaryText" to plan.colors.primaryText,
            "secondaryText" to plan.colors.secondaryText,
            // `accent` 保留为普通表面上的文字强调色，新增柑橘面与 onAccent。
            "accent" to plan.colors.accentText,
            "accentSurface" to plan.colors.accentSurface,
            "onAccent" to plan.colors.onAccent,
            "warn" to plan.colors.warn,
            "hairline" to plan.colors.hairline,
        ),
        "metrics" to linkedMapOf(
            "horizontalPadding" to plan.metrics.horizontalPaddingDp,
            "verticalPadding" to plan.metrics.verticalPaddingDp,
            "rowPadding" to plan.metrics.rowPaddingDp,
            "rowGap" to plan.metrics.rowGapDp,
            "radius" to plan.metrics.radiusDp,
            "headerSp" to plan.metrics.headerSp,
            "taskSp" to plan.metrics.taskSp,
            "metaSp" to plan.metrics.metaSp,
            "headerHeight" to plan.metrics.headerHeightDp,
            "footerHeight" to plan.metrics.footerHeightDp,
            "rowHeight" to plan.metrics.rowHeightDp,
        ),
        "header" to linkedMapOf(
            "visible" to plan.header.visible,
            "left" to plan.header.left,
            "right" to plan.header.right,
            "count" to plan.header.count,
        ),
        "rows" to plan.rows.map { row ->
            linkedMapOf(
                "time" to row.time,
                "title" to row.title,
                "location" to row.location,
                "status" to row.status,
                "showTime" to row.showTime,
                "showStatus" to row.showStatus,
                "titleMaxLines" to row.titleMaxLines,
                "progress" to row.progress,
                "currentSlot" to row.currentSlot,
                "statusTone" to row.statusTone,
                "done" to row.done,
            )
        },
        "featured" to plan.featured?.let { row ->
            linkedMapOf(
                "time" to row.time,
                "title" to row.title,
                "location" to row.location,
                "status" to row.status,
                "progress" to row.progress,
                "currentSlot" to row.currentSlot,
                "statusTone" to row.statusTone,
            )
        },
        "footer" to linkedMapOf(
            "visible" to (plan.footerLeft != null || plan.footerRight != null),
            "kind" to plan.footer.kind,
            "text" to plan.footerLeft,
            "right" to plan.footerRight,
        ),
        "empty" to plan.empty,
        "overflow" to plan.overflow,
        "rowLayout" to plan.rowLayout,
        "spineVisible" to plan.spineVisible,
        "dividerVisible" to plan.dividerVisible,
        "sample" to true,
    )
}
