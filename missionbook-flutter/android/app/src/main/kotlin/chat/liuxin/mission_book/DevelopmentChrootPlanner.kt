package chat.liuxin.mission_book

/**
 * chroot 启动器需要的挂载项。
 *
 * `type` 决定 `mount` 参数形态：`bind` 用 `-o bind`，`tmpfs` 带选项，其余用 `-t <type>`。
 * `isFileTarget` 表示目标是普通文件（设备节点 bind），脚本需要先创建文件而不是目录。
 */
internal data class ChrootMount(
    val target: String,
    val type: String,
    val source: String,
    val options: String? = null,
    val isFileTarget: Boolean = false,
)

/**
 * 一次 chroot 启动的完整命令规划。
 *
 * 所有字段都是已经过注入校验的字面值或脚本；原生层只负责执行与进程管理，
 * 不在这里读写设备。
 */
internal data class ChrootPlan(
    val rootfs: String,
    val wrapperPidFile: String,
    /** guest 内 pid 文件在宿主的路径：`<rootfs>/tmp/dsh-web.pid`。 */
    val guestPidFile: String,
    val mountMarker: String,
    val mounts: List<ChrootMount>,
    val startScript: String,
    val umountScript: String,
    val tokenRegex: Regex,
    val environment: Map<String, String>,
    val guestCommand: String,
    val port: Int,
)

/**
 * 纯 Kotlin 的 chroot 命令规划器。
 *
 * 参考已安装 manifest 的 `launch.tokenLine.regex` 与固定 guest 环境；
 * 所有路径、环境名和值都做白名单校验，生成脚本不存在 shell 注入入口。
 */
internal object DevelopmentChrootPlanner {
    const val DEFAULT_TOKEN_PATTERN =
        "^dsh web: (http://127\\.0\\.0\\.1:[0-9]+/)\\?token=([A-Za-z0-9_-]+)"

    private const val GUEST_DSH = "/usr/local/bin/dsh"
    private const val GUEST_PATCH = "/etc/dsh-app/dsh-web.patch.yml"
    private const val TOKEN_SAMPLE =
        "dsh web: http://127.0.0.1:3080/?token=abc_DEF-123"

    private val SAFE_PATH = Regex("^/[A-Za-z0-9._/+-]+$")
    private val SAFE_ENV_NAME = Regex("^[A-Za-z_][A-Za-z0-9_]*$")
    private val SAFE_ENV_VALUE = Regex("^[A-Za-z0-9._/:+,=@%~-]*$")

    /** 需要从宿主 bind 进 guest 的设备节点；Android 默认没有 `/dev/shm` 目录。 */
    private val DEVICE_BINDS = listOf(
        "null",
        "zero",
        "full",
        "random",
        "urandom",
        "tty",
        "ptmx",
    )

    /** 与标准 Linux 一致的设备别名，指向 guest 内的 `/proc/self/fd`。 */
    private val DEV_SYMLINKS = listOf(
        "fd" to "/proc/self/fd",
        "stdin" to "/proc/self/fd/0",
        "stdout" to "/proc/self/fd/1",
        "stderr" to "/proc/self/fd/2",
    )

    /** manifest 的固定 guest 环境；PROOT_* 只属于 PRoot，不进入 chroot。 */
    private val FIXED_ENVIRONMENT = linkedMapOf(
        "HOME" to "/root",
        "USER" to "root",
        "LOGNAME" to "root",
        "SHELL" to "/bin/bash",
        "PATH" to "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
        "LANG" to "C.UTF-8",
        "TERM" to "xterm-256color",
        "TMPDIR" to "/tmp",
        "DSH_HOME" to "/root/.dsh",
        "XDG_DATA_DIRS" to "/usr/local/share:/usr/share:/system",
        "pnpm_config_registry" to "https://registry.npmmirror.com/",
        "UV_USE_IO_URING" to "0",
        "NARB_DISABLE_NATIVE_CACHE" to "1",
        "NODE_OPTIONS" to "--dns-result-order=ipv4first",
    )

    fun plan(
        runtimeRoot: String,
        rootfs: String,
        port: Int,
        manifestEnv: Map<String, String> = emptyMap(),
        tokenPattern: String = DEFAULT_TOKEN_PATTERN,
        guestPatch: String? = null,
    ): ChrootPlan {
        requirePort(port)
        val safeRootfs = requireAbsolutePath(rootfs, "rootfs")
        val safeRuntime = requireAbsolutePath(runtimeRoot, "运行时目录")
        val mounts = mountsFor(safeRootfs)
        val environment = buildEnvironment(manifestEnv, port)
        val guestCommand = buildGuestCommand(environment, port, guestPatch)
        val tokenRegex = requireTokenPattern(tokenPattern)
        val mountMarker = join(safeRuntime, "chroot.mounts")
        val wrapperPidFile = join(safeRuntime, "chroot.pid")
        return ChrootPlan(
            rootfs = safeRootfs,
            wrapperPidFile = wrapperPidFile,
            guestPidFile = hostGuestPidFile(safeRootfs),
            mountMarker = mountMarker,
            mounts = mounts,
            startScript = buildStartScript(
                rootfs = safeRootfs,
                marker = mountMarker,
                wrapperPidFile = wrapperPidFile,
                mounts = mounts,
                guestCommand = guestCommand,
            ),
            umountScript = buildUmountScript(
                rootfs = safeRootfs,
                marker = mountMarker,
                wrapperPidFile = wrapperPidFile,
            ),
            tokenRegex = tokenRegex,
            environment = environment,
            guestCommand = guestCommand,
            port = port,
        )
    }

    /** 停止/清理用的卸载脚本；不依赖端口或清单环境，应用重启后仍可使用。 */
    fun umountScript(runtimeRoot: String, rootfs: String): String = buildUmountScript(
        rootfs = requireAbsolutePath(rootfs, "rootfs"),
        marker = join(requireAbsolutePath(runtimeRoot, "运行时目录"), "chroot.mounts"),
        wrapperPidFile = join(
            requireAbsolutePath(runtimeRoot, "运行时目录"),
            "chroot.pid",
        ),
    )

    fun mountMarker(runtimeRoot: String): String =
        join(requireAbsolutePath(runtimeRoot, "运行时目录"), "chroot.mounts")

    fun wrapperPidFile(runtimeRoot: String): String =
        join(requireAbsolutePath(runtimeRoot, "运行时目录"), "chroot.pid")

    fun hostGuestPidFile(rootfs: String): String =
        join(requireAbsolutePath(rootfs, "rootfs"), "tmp/dsh-web.pid")

    /**
     * 自包含的 `/dev` 方案：dev 本身挂 tmpfs，再在 tmpfs 内创建 pts/shm 与设备节点。
     *
     * 不能先 `mkdir rootfs/dev/shm` 再 rbind 宿主 `/dev`：rbind 会遮住刚创建的目录，
     * 而 Android 的 `/dev` 默认没有 `/dev/shm`，后续挂载会因目标不存在失败。
     */
    fun mountsFor(rootfs: String): List<ChrootMount> {
        val safeRootfs = requireAbsolutePath(rootfs, "rootfs")
        val devDir = join(safeRootfs, "dev")
        return listOf(
            ChrootMount(join(safeRootfs, "proc"), "proc", "proc"),
            ChrootMount(join(safeRootfs, "sys"), "sysfs", "sysfs"),
            ChrootMount(devDir, "tmpfs", "tmpfs", "mode=755"),
            ChrootMount(join(devDir, "pts"), "devpts", "devpts"),
            ChrootMount(join(devDir, "shm"), "tmpfs", "tmpfs", "mode=1777"),
        ) + DEVICE_BINDS.map { name ->
            ChrootMount(
                target = join(devDir, name),
                type = "bind",
                source = "/dev/$name",
                isFileTarget = true,
            )
        }
    }

    fun parsePid(text: String?): Int? =
        text?.trim()?.toIntOrNull()?.takeIf { it > 1 }

    internal fun requireAbsolutePath(value: String, label: String): String {
        val trimmed = value.trim()
        val path = if (trimmed.length > 1) trimmed.trimEnd('/') else trimmed
        require(path.isNotEmpty() && SAFE_PATH.matches(path)) {
            "$label 路径包含不允许的字符"
        }
        require(!path.split('/').contains("..")) { "$label 路径不能包含 .." }
        return path
    }

    internal fun requireEnvName(name: String): String {
        require(SAFE_ENV_NAME.matches(name)) { "环境变量名无效" }
        return name
    }

    internal fun requireEnvValue(name: String, value: String): String {
        require(SAFE_ENV_VALUE.matches(value)) { "环境变量 $name 的值包含不允许的字符" }
        return value
    }

    internal fun requirePort(port: Int): Int {
        require(port in 1..65535) { "端口必须在 1..65535" }
        return port
    }

    internal fun requireTokenPattern(pattern: String): Regex {
        require(pattern.isNotBlank() && pattern.length <= 500) { "token 正则无效" }
        val regex = runCatching { Regex(pattern) }.getOrNull()
            ?: throw IllegalArgumentException("token 正则无法解析")
        val match = regex.find(TOKEN_SAMPLE)
            ?: throw IllegalArgumentException("token 正则没有匹配启动行")
        require(match.groupValues.size >= 3) {
            "token 正则需要同时捕获启动 URL 与 token"
        }
        return regex
    }

    internal fun shellQuote(value: String): String =
        "'" + value.replace("'", "'\\''") + "'"

    private fun buildEnvironment(
        manifestEnv: Map<String, String>,
        port: Int,
    ): Map<String, String> {
        val result = LinkedHashMap(FIXED_ENVIRONMENT)
        result["PORT"] = port.toString()
        for ((rawKey, rawValue) in manifestEnv) {
            // PROOT_* 与 LD_LIBRARY_PATH 只服务于 PRoot 加载器；chroot 内没有这些路径，
            // 带未解析 {PLACEHOLDER} 的值也不能进入 guest 环境。
            if (rawKey.startsWith("PROOT_") || rawKey == "LD_LIBRARY_PATH") continue
            if (rawValue.contains('{') || rawValue.contains('}')) continue
            val key = requireEnvName(rawKey)
            result[key] = requireEnvValue(key, rawValue)
        }
        return result
    }

    private fun buildGuestCommand(environment: Map<String, String>, port: Int, guestPatch: String?): String {
        val assignments = environment.entries.joinToString(" ") { (name, value) ->
            "${shellQuote(name)}=${shellQuote(value)}"
        }
        val overlay = guestPatch?.let { "--patch ${shellQuote(it)} " }.orEmpty()
        val dshLine = "echo \$\$ > /tmp/dsh-web.pid; exec $GUEST_DSH web " +
            "--patch $GUEST_PATCH ${overlay}--host 127.0.0.1 --port $port --no-open"
        return "/usr/bin/env -i $assignments /bin/sh -c ${shellQuote(dshLine)}"
    }

    private fun buildStartScript(
        rootfs: String,
        marker: String,
        wrapperPidFile: String,
        mounts: List<ChrootMount>,
        guestCommand: String,
    ): String {
        val devDir = join(rootfs, "dev")
        val fileMounts = mounts.filter { it.isFileTarget }
        val symlinkTargets = DEV_SYMLINKS.map { join(devDir, it.first) }
        return buildString {
            append("set -u\n")
            // cmdline 标记用于孤儿清理时校验身份，避免 pid 复用误杀。
            append("# missionbook-chroot\n")
            append("ROOTFS=").append(shellQuote(rootfs)).append('\n')
            append("MARKER=").append(shellQuote(marker)).append('\n')
            append("WRAPPER_PID=").append(shellQuote(wrapperPidFile)).append('\n')
            append("DEV_MOUNTED=0\n")
            append("cleanup() {\n")
            append("  if [ \"\$DEV_MOUNTED\" = 1 ]; then\n")
            for (mount in fileMounts.asReversed()) {
                append("    umount -l ").append(shellQuote(mount.target))
                    .append(" 2>/dev/null || true\n")
            }
            append("  fi\n")
            append("  umount -l ").append(shellQuote(join(devDir, "shm")))
                .append(" 2>/dev/null || true\n")
            append("  umount -l ").append(shellQuote(join(devDir, "pts")))
                .append(" 2>/dev/null || true\n")
            append("  if [ \"\$DEV_MOUNTED\" = 1 ]; then\n")
            for (target in symlinkTargets) {
                append("    rm -f ").append(shellQuote(target)).append('\n')
            }
            for (mount in fileMounts) {
                append("    rm -f ").append(shellQuote(mount.target)).append('\n')
            }
            append("  fi\n")
            append("  umount -l ").append(shellQuote(devDir))
                .append(" 2>/dev/null || true\n")
            append("  umount -l ").append(shellQuote(join(rootfs, "sys")))
                .append(" 2>/dev/null || true\n")
            append("  umount -l ").append(shellQuote(join(rootfs, "proc")))
                .append(" 2>/dev/null || true\n")
            append("}\n")
            append("fail() {\n")
            append("  cleanup\n")
            append("  rm -f \"\$MARKER\" \"\$WRAPPER_PID\"\n")
            append("  echo \"missionbook:chroot:\$1\"\n")
            append("  exit \"\$2\"\n")
            append("}\n")
            // proc/sys/dev 的挂载点在挂载前创建；pts 与 shm 必须在 dev tmpfs 挂载后创建。
            append("mkdir -p ")
                .append(shellQuote(join(rootfs, "proc"))).append(' ')
                .append(shellQuote(join(rootfs, "sys"))).append(' ')
                .append(shellQuote(devDir))
                .append(" || fail mount_failed:prepare 20\n")
            var code = 21
            for (mount in mounts) {
                val label = mountLabel(mount)
                if (mount.isFileTarget) {
                    // 文件挂载点要在 dev tmpfs 挂好后才创建，不能按目录 mkdir。
                    append(": > ").append(shellQuote(mount.target))
                        .append(" || fail mount_failed:").append(label)
                        .append(' ').append(code).append('\n')
                }
                append(mountCommand(mount))
                    .append(" || fail mount_failed:").append(label)
                    .append(' ').append(code).append('\n')
                if (mount.type == "tmpfs" && mount.target == devDir) {
                    append("DEV_MOUNTED=1\n")
                    append("mkdir -p ")
                        .append(shellQuote(join(devDir, "pts"))).append(' ')
                        .append(shellQuote(join(devDir, "shm")))
                        .append(" || fail mount_failed:prepare ")
                        .append(code).append('\n')
                }
                code++
            }
            for ((name, target) in DEV_SYMLINKS) {
                append("ln -sfn ").append(shellQuote(target)).append(' ')
                    .append(shellQuote(join(devDir, name)))
                    .append(" || fail mount_failed:dev_link ")
                    .append(code).append('\n')
            }
            append("printf '%s\\n'")
            for (mount in mounts) append(' ').append(shellQuote(mount.target))
            append(" > \"\$MARKER\"\n")
            append("echo \$\$ > \"\$WRAPPER_PID\"\n")
            append("chroot ").append(shellQuote(rootfs)).append(' ')
                .append(guestCommand).append('\n')
            append("status=\$?\n")
            append("cleanup\n")
            append("rm -f \"\$MARKER\" \"\$WRAPPER_PID\"\n")
            append("exit \$status\n")
        }
    }

    private fun buildUmountScript(
        rootfs: String,
        marker: String,
        wrapperPidFile: String,
    ): String {
        val devDir = join(rootfs, "dev")
        val mounts = mountsFor(rootfs)
        val fileMounts = mounts.filter { it.isFileTarget }
        return buildString {
            append("# missionbook-chroot-cleanup\n")
            append("ROOTFS=").append(shellQuote(rootfs)).append('\n')
            append("failed=0\n")
            // 先逆序卸载设备 bind，再卸载 dev 内的 tmpfs；最后删除挂载点与符号链接。
            for (mount in fileMounts.asReversed()) {
                append("umount -l ").append(shellQuote(mount.target))
                    .append(" 2>/dev/null || failed=1\n")
            }
            append("umount -l ").append(shellQuote(join(devDir, "shm")))
                .append(" 2>/dev/null || failed=1\n")
            append("umount -l ").append(shellQuote(join(devDir, "pts")))
                .append(" 2>/dev/null || failed=1\n")
            for ((name, _) in DEV_SYMLINKS) {
                append("rm -f ").append(shellQuote(join(devDir, name))).append('\n')
            }
            for (mount in fileMounts) {
                append("rm -f ").append(shellQuote(mount.target)).append('\n')
            }
            for (target in listOf(devDir, join(rootfs, "sys"), join(rootfs, "proc"))) {
                append("umount -l ").append(shellQuote(target))
                    .append(" 2>/dev/null || failed=1\n")
            }
            append("if [ \"\$failed\" -eq 0 ]; then\n")
            append("  rm -f ").append(shellQuote(marker)).append(' ')
                .append(shellQuote(wrapperPidFile)).append(' ')
                .append(shellQuote(hostGuestPidFile(rootfs))).append('\n')
            append("else\n")
            append("  echo \"missionbook:chroot:unmount_failed\"\n")
            append("fi\n")
            append("exit \"\$failed\"\n")
        }
    }

    private fun mountCommand(mount: ChrootMount): String = when (mount.type) {
        "bind" -> "mount -o bind ${shellQuote(mount.source)} ${shellQuote(mount.target)}"
        "rbind" -> "mount -o rbind ${shellQuote(mount.source)} ${shellQuote(mount.target)}"
        "tmpfs" -> "mount -t tmpfs -o ${mount.options ?: "mode=1777"} " +
            "${shellQuote(mount.source)} ${shellQuote(mount.target)}"
        else -> "mount -t ${mount.type} ${shellQuote(mount.source)} " +
            shellQuote(mount.target)
    }

    private fun mountLabel(mount: ChrootMount): String =
        mount.target.substringAfterLast('/')

    private fun join(base: String, child: String): String = "$base/$child"
}
