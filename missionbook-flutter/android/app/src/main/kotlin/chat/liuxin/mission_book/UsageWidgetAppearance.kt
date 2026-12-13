package chat.liuxin.mission_book

import android.content.Context
import android.util.AtomicFile
import java.io.File

/**
 * 使用统计小组件外观 v1（设备级，一套值作用于所有使用统计组件）。
 * 与今日任务外观共用 [WidgetAppearanceCodec] 和 [FlatJson]，避免字段校验与原子写漂移。
 */
internal data class UsageWidgetAppearance(
    val version: Int = VERSION,
    val theme: String = THEME_SYSTEM,
    val topCount: Int = DEFAULT_TOP_COUNT,
    val showChart: Boolean = true,
    val showScreenOn: Boolean = true,
    val refreshMinutes: Int = DEFAULT_REFRESH_MINUTES,
    val radiusDp: Int = DEFAULT_RADIUS_DP,
) {
    init {
        require(version == VERSION) { "version 只支持 $VERSION，收到 $version" }
        require(theme in THEMES) { "theme 取值非法：$theme" }
        require(topCount in TOP_COUNT_RANGE) { "topCount 超出 $TOP_COUNT_RANGE：$topCount" }
        require(refreshMinutes in REFRESH_OPTIONS) {
            "refreshMinutes 只能取 $REFRESH_OPTIONS：$refreshMinutes"
        }
        require(radiusDp in RADIUS_OPTIONS) { "radiusDp 只能取 $RADIUS_OPTIONS：$radiusDp" }
    }

    fun toMap(): Map<String, Any> = linkedMapOf(
        "version" to version,
        "theme" to theme,
        "topCount" to topCount,
        "showChart" to showChart,
        "showScreenOn" to showScreenOn,
        "refreshMinutes" to refreshMinutes,
        "radiusDp" to radiusDp,
    )

    companion object {
        const val VERSION = 1

        const val THEME_SYSTEM = "system"
        const val THEME_LIGHT = "light"
        const val THEME_DARK = "dark"
        val THEMES = linkedSetOf(THEME_SYSTEM, THEME_LIGHT, THEME_DARK)

        val TOP_COUNT_RANGE = 1..5
        val REFRESH_OPTIONS = linkedSetOf(15, 30, 60)
        val RADIUS_OPTIONS = linkedSetOf(8, 12, 16)

        const val DEFAULT_TOP_COUNT = 5
        const val DEFAULT_REFRESH_MINUTES = 30
        const val DEFAULT_RADIUS_DP = 16

        val defaults: UsageWidgetAppearance get() = UsageWidgetAppearance()

        /** 缺失键补默认；未知枚举、非整数、越界、版本不符整体拒绝。 */
        fun fromMap(values: Map<*, *>): UsageWidgetAppearance = UsageWidgetAppearance(
            version = WidgetAppearanceCodec.requiredVersion(values, VERSION),
            theme = WidgetAppearanceCodec.stringValue(values, "theme", THEME_SYSTEM, THEMES),
            topCount = WidgetAppearanceCodec.intValue(values, "topCount", DEFAULT_TOP_COUNT, TOP_COUNT_RANGE),
            showChart = WidgetAppearanceCodec.boolValue(values, "showChart", true),
            showScreenOn = WidgetAppearanceCodec.boolValue(values, "showScreenOn", true),
            refreshMinutes = WidgetAppearanceCodec.intValue(
                values, "refreshMinutes", DEFAULT_REFRESH_MINUTES, REFRESH_OPTIONS,
            ),
            radiusDp = WidgetAppearanceCodec.intValue(values, "radiusDp", DEFAULT_RADIUS_DP, RADIUS_OPTIONS),
        )
    }
}

/** 使用统计外观的扁平 JSON 编解码；schema 由本应用独占写入。 */
internal object UsageWidgetAppearanceJson {
    fun encode(appearance: UsageWidgetAppearance): String =
        WidgetAppearanceCodec.encodeFlatObject(appearance.toMap())

    fun decode(text: String): UsageWidgetAppearance =
        UsageWidgetAppearance.fromMap(FlatJson.parseObject(text))
}

/** 设备本地使用统计外观存储：唯一写入点；损坏时回退默认并重写。 */
internal object UsageWidgetAppearanceStore {
    private const val FILE_NAME = "usage-widget-appearance-v1.json"
    private const val MAX_BYTES = 64 * 1024
    private val lock = Any()
    private var cached: UsageWidgetAppearance? = null
    private var cachedStamp: String? = null

    fun read(context: Context): UsageWidgetAppearance {
        val file = file(context)
        val currentStamp = WidgetAppearanceCodec.stamp(file)
        synchronized(lock) {
            cached?.let { if (cachedStamp == currentStamp) return it }
        }
        val bytes = runCatching { AtomicFile(file).readFully() }.getOrNull()
        val resolved = if (bytes == null) {
            UsageWidgetAppearance.defaults.also { defaults ->
                runCatching { WidgetAppearanceCodec.writeUtf8(file, UsageWidgetAppearanceJson.encode(defaults)) }
            }
        } else {
            val text = bytes.toString(Charsets.UTF_8)
            runCatching {
                require(bytes.size <= MAX_BYTES) { "使用统计外观文件过大" }
                UsageWidgetAppearanceJson.decode(text)
            }.getOrElse {
                // 更新版本写过的文件只读默认、不回写，避免把未知结构覆盖成旧格式。
                val future = runCatching {
                    val raw = FlatJson.parseObject(text)["version"] as? Number
                    (raw?.toLong() ?: 0L) > UsageWidgetAppearance.VERSION
                }.getOrDefault(false)
                UsageWidgetAppearance.defaults.also { defaults ->
                    if (!future) {
                        runCatching { WidgetAppearanceCodec.writeUtf8(file, UsageWidgetAppearanceJson.encode(defaults)) }
                    }
                }
            }
        }
        synchronized(lock) {
            cached = resolved
            cachedStamp = WidgetAppearanceCodec.stamp(file)
        }
        return resolved
    }

    fun save(context: Context, values: Map<*, *>): UsageWidgetAppearance {
        val appearance = UsageWidgetAppearance.fromMap(values)
        val file = file(context)
        WidgetAppearanceCodec.writeUtf8(file, UsageWidgetAppearanceJson.encode(appearance))
        synchronized(lock) {
            cached = appearance
            cachedStamp = WidgetAppearanceCodec.stamp(file)
        }
        return appearance
    }

    private fun file(context: Context) = File(context.noBackupFilesDir, FILE_NAME)
}
