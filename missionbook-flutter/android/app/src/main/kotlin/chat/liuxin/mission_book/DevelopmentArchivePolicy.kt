package chat.liuxin.mission_book

/** 归档中的一个条目：类型字符（tar 首列）、归档内路径与链接目标。 */
internal data class DevelopmentArchiveEntry(
    val path: String,
    val type: Char,
    val linkTarget: String?,
)

/**
 * Android rootfs 归档的纯规则校验：所有条目与链接目标都不得逃逸出解压根目录。
 * toybox `--restrict` 以首个条目作为解压锚点，缺少 `./` 首条目时只能普通模式解压，
 * 因此首条目是否锚定由 [isRootAnchored] 单独判断，不再作为拒绝条件。
 * 这里只做文本与路径判断，不触碰文件系统，便于单测。
 */
internal object DevelopmentArchivePolicy {
    private val tarTypes = "-dlhcbps".toSet()
    // perm/owner/size/date/time 五个字段之后才是路径；路径允许包含空格。
    private val listingPattern = Regex("""^(\S+)\s+\S+\s+\S+\s+\S+\s+\S+\s+(.*)$""")

    /** 解析 `toybox tar -tvzf` 文本；无法识别的行直接忽略。 */
    fun parseListing(text: String): List<DevelopmentArchiveEntry> {
        val entries = mutableListOf<DevelopmentArchiveEntry>()
        for (raw in text.lineSequence()) {
            val trimmed = raw.trimEnd('\r').trimStart()
            if (trimmed.isEmpty() || trimmed[0] !in tarTypes) continue
            val match = listingPattern.find(trimmed) ?: continue
            val type = match.groupValues[1].first()
            val rest = match.groupValues[2]
            val arrowIndex = rest.lastIndexOf(" -> ")
            val path: String
            val linkTarget: String?
            if (arrowIndex >= 0) {
                path = rest.substring(0, arrowIndex)
                linkTarget = rest.substring(arrowIndex + 4).trim().ifEmpty { null }
            } else {
                path = rest
                linkTarget = null
            }
            if (path.isBlank()) continue
            entries.add(DevelopmentArchiveEntry(path, type, linkTarget))
        }
        return entries
    }

    /** toybox `--restrict` 以首个条目为解压锚点，只有 `.` / `./` 首条目才能安全启用。 */
    fun isRootAnchored(entries: List<DevelopmentArchiveEntry>): Boolean =
        entries.firstOrNull()?.path.let { it == "." || it == "./" }

    /** 返回 null 表示通过；否则返回面向用户的中文失败原因。 */
    fun validate(entries: List<DevelopmentArchiveEntry>): String? {
        if (entries.isEmpty()) return "归档中没有可识别的条目"

        for (entry in entries) {
            val path = entry.path
            if (path.startsWith("/")) return "归档包含绝对路径：$path"
            if (hasParentSegment(path)) return "归档路径包含 .. 段：$path"
        }

        val normalizedPaths = entries
            .mapNotNull { normalize(it.path) }
            .toSet()
        for (entry in entries) {
            val target = entry.linkTarget ?: continue
            when (entry.type) {
                'l' -> {
                    val resolved = resolvePath(entry.path, target)
                        ?: return "归档符号链接目标逃逸：${entry.path} -> $target"
                    // guest 内绝对链接是合法 rootfs 内容；但目标必须落在归档内的真实条目，
                    // 防止宿主机绝对路径在解压阶段被误当作根外部目标。
                    if (target.startsWith("/") && resolved !in normalizedPaths) {
                        return "归档符号链接目标不在归档内：${entry.path} -> $target"
                    }
                }
                'h' -> {
                    val resolved = resolvePath(entry.path, target)
                        ?: return "归档硬链接目标逃逸：${entry.path} -> $target"
                    if (resolved !in normalizedPaths) {
                        return "归档硬链接目标不在归档内：${entry.path} -> $target"
                    }
                }
            }
        }
        return null
    }

    /** 将归档路径归一为不含 ./、根前缀和 .. 的相对路径；越界返回 null。 */
    private fun normalize(path: String): String? {
        val parts = ArrayDeque<String>()
        for (part in path.split('/')) {
            when (part) {
                "", "." -> Unit
                ".." -> if (parts.isEmpty()) return null else parts.removeLast()
                else -> parts.addLast(part)
            }
        }
        return parts.joinToString("/").ifEmpty { null }
    }

    private fun resolvePath(entryPath: String, target: String): String? {
        // 以 / 或 ./ 开头都表示归档根；普通相对路径才以条目目录为基准。
        if (target.startsWith("/") || target.startsWith("./")) {
            return normalize(target)
        }
        val entry = normalize(entryPath) ?: return null
        val parent = entry.substringBeforeLast('/', "")
        return normalize(if (parent.isEmpty()) target else "$parent/$target")
    }

    private fun hasParentSegment(path: String): Boolean = path.split('/').any { it == ".." }

    /** 判断符号链接目标按条目所在目录解析后是否逃逸出归档根。 */
    private fun escapesRoot(entryPath: String, target: String): Boolean {
        val segments = entryPath.split('/').filter { it.isNotEmpty() && it != "." }.toMutableList()
        if (segments.isNotEmpty()) segments.removeAt(segments.size - 1)
        for (part in target.split('/')) {
            when (part) {
                "", "." -> Unit
                ".." -> {
                    if (segments.isEmpty()) return true
                    segments.removeAt(segments.size - 1)
                }
                else -> segments.add(part)
            }
        }
        return false
    }
}