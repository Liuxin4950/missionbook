package chat.liuxin.mission_book

import android.content.Context
import android.os.Build
import android.os.StatFs
import android.system.Os
import android.system.OsConstants
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.ServerSocket
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.CancellationException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import org.json.JSONObject

/** PRoot 与 chroot 两种本机运行方式；wire 名称与 Dart 枚举一致。 */
internal enum class DevelopmentBackend(val wire: String) {
    PROOT("proot"),
    CHROOT("chroot");

    companion object {
        fun parse(value: String?): DevelopmentBackend =
            if (value?.trim()?.lowercase() == CHROOT.wire) CHROOT else PROOT
    }
}

/** 可区分错误码的启动失败；MainActivity 把它原样交给 Dart。 */
internal class DevelopmentStartException(
    val code: String,
    message: String,
) : IllegalStateException(message)

/** Downloads, installs, and runs MissionBook's private Android development runtime. */
internal object DevelopmentRuntime {
    private const val MAX_ARCHIVE_BYTES = 1_500_000_000L
    private const val INSTALL_MARGIN_BYTES = 96L * 1024 * 1024
    private const val CHROOT_MARKER = "missionbook-chroot"
    private const val LOG_TAG = "DevelopmentRuntime"
    private const val PROGRESS_INTERVAL_MS = 100L

    /** 安装包内置资产的 assets 目录；存在时安装与更新检查不再依赖远端。 */
    private const val BUNDLED_ASSET_DIR = "development_runtime"

    /** 发布者公钥（X.509 SubjectPublicKeyInfo）；缺失时清单签名无法校验，只告警放行。 */
    private const val BUNDLED_PUBLIC_KEY = "$BUNDLED_ASSET_DIR/manifest-public.pem"
    private val processRef = AtomicReference<Process?>()
    private val chrootProcessRef = AtomicReference<Process?>()
    @Volatile private var launchUrl: String? = null

    /** 当前安装的取消标记；只在安装期间有意义。 */
    @Volatile private var installCancelled = false
    @Volatile private var installInProgress = false
    @Volatile private var activeDownload: HttpURLConnection? = null
    @Volatile private var activePreflight: Process? = null
    @Volatile private var activeExtract: Process? = null

    private data class Manifest(
        val abi: String,
        val version: String,
        val archive: String,
        val bytes: Long,
        val sha256: String,
        val uncompressedBytes: Long,
        val argv: List<String>,
        val env: Map<String, String>,
        val tokenPattern: Regex,
        val tokenPatternText: String,
        val dshVersion: String?,
        val nodeVersion: String?,
        val ubuntuVersion: String?,
        val bridgeVersion: String?,
        val pythonVersion: String?,
        val gitVersion: String?,
        val pnpmVersion: String?,
        val manifestToolchain: Map<String, String>,
        val signature: String?,
        val keyId: String?,
    )

    private fun probeRootfsToolchain(rootfs: File, manifest: Manifest?): Map<String, String> {
        val result = linkedMapOf<String, String>()
        if (manifest != null) {
            result.putAll(manifest.manifestToolchain)
        }
        fun existsAny(vararg relativePaths: String): Boolean =
            relativePaths.any { path ->
                val f = File(rootfs, path)
                f.isFile || runCatching { f.exists() }.getOrDefault(false)
            }
        fun mark(tool: String, explicitVersion: String?, vararg paths: String) {
            if (existsAny(*paths)) {
                val version = explicitVersion?.trim()?.takeIf { it.isNotEmpty() }
                if (version != null) {
                    result[tool] = version
                } else {
                    result.putIfAbsent(tool, "已安装")
                }
            }
        }
        if (rootfs.isDirectory) {
            mark("node", manifest?.nodeVersion, "opt/node/bin/node", "usr/local/bin/node")
            mark("npm", null, "opt/node/bin/npm", "usr/local/bin/npm")
            mark("pnpm", manifest?.pnpmVersion, "usr/local/bin/pnpm", "opt/pnpm/pnpm", "opt/node/bin/pnpm")
            mark("git", manifest?.gitVersion, "usr/bin/git", "usr/local/bin/git")
            mark("python", manifest?.pythonVersion, "usr/local/bin/python3", "opt/python/bin/python3", "usr/bin/python3")
            mark("curl", null, "usr/bin/curl", "usr/local/bin/curl")
            mark("ssh", null, "usr/bin/ssh")
            mark(
                "rg",
                null,
                "usr/local/bin/rg",
                "usr/bin/rg",
                "opt/dsh/node_modules/@vscode/ripgrep-linux-arm64/bin/rg",
                "opt/dsh/node_modules/@vscode/ripgrep-linux-x64/bin/rg",
            )
        }
        return result
    }

    fun status(context: Context, backend: String = DevelopmentBackend.PROOT.wire): Map<String, Any?> {
        val selected = DevelopmentBackend.parse(backend)
        val abi = deviceAbi()
        val root = runtimeRoot(context)
        recoverIfIdle(root)
        val versionFile = File(root, "rootfs.version")
        val version = runCatching { versionFile.takeIf(File::isFile)?.readText()?.trim() }
            .getOrNull()
        val rootfs = File(root, "rootfs")
        val dsh = File(rootfs, "usr/local/bin/dsh")
        val node = File(rootfs, "opt/node/bin/node")
        val manifestFile = File(root, "manifest.json")
        val hasRuntimeFiles = versionFile.exists() || rootfs.exists() || manifestFile.exists()
        val manifest = runCatching {
            parseManifest(JSONObject(manifestFile.readText()), abi)
        }.getOrNull()
        // 状态查询不因签名失效而拒绝：已安装用户的启动路径不能因缺少签名而中断。
        val signature = manifest?.let { signatureState(context, it) }
        if (signature != null && !signature.verified) Log.w(LOG_TAG, signature.message)
        val installed = runCatching {
            !version.isNullOrEmpty() &&
                manifest != null &&
                manifest.version == version &&
                rootfs.isDirectory &&
                dsh.isFile && dsh.canExecute() &&
                node.isFile && node.canExecute()
        }.getOrDefault(false)
        val corrupt = hasRuntimeFiles && !installed
        val running = when (selected) {
            DevelopmentBackend.PROOT -> processRef.get()?.isAlive.orFalse()
            DevelopmentBackend.CHROOT -> chrootGuestRunning(root)
        }
        val toolchain = if (installed) probeRootfsToolchain(rootfs, manifest) else emptyMap()
        return mapOf(
            "abi" to abi,
            "backend" to selected.wire,
            "installed" to installed,
            "corrupt" to corrupt,
            "runtimeVersion" to version,
            "dshVersion" to manifest?.dshVersion,
            "nodeVersion" to manifest?.nodeVersion,
            "ubuntuVersion" to manifest?.ubuntuVersion,
            "bridgeVersion" to manifest?.bridgeVersion,
            "toolchain" to toolchain,
            "running" to running,
            "launchUrl" to launchUrl,
            "bundledAvailable" to bundledRuntimeAvailable(context, abi),
            "signature" to (signature?.status?.wire ?: ManifestSignature.Result.Status.UNVERIFIED.wire),
            "signatureWarning" to signature?.takeIf { !it.verified }?.message,
        )
    }

    /** 远端清单版本与已安装版本对比；不改动任何文件。 */
    fun checkUpdate(context: Context, baseUrl: String): Map<String, Any?> {
        val abi = deviceAbi()
        val bundled = bundledManifest(context, abi)
        val base = validatedRemoteBase(bundled, baseUrl, abi)
        val manifestJson = bundled ?: downloadJson("$base/manifest-$abi.json")
        val manifest = parseManifest(manifestJson, abi)
        verifyManifestSignature(context, manifest)
        val installedVersion =
            File(runtimeRoot(context), "rootfs.version").takeIf(File::isFile)?.readText()?.trim()
        return mapOf(
            "abi" to abi,
            "installedVersion" to installedVersion,
            "remoteVersion" to manifest.version,
            "rootfsBytes" to manifest.bytes,
            "rootfsSha256" to manifest.sha256,
            "updateAvailable" to (installedVersion != manifest.version),
        )
    }

    @Synchronized
    fun beginInstall(): Boolean {
        if (installInProgress) return false
        installInProgress = true
        installCancelled = false
        return true
    }

    @Synchronized
    fun finishInstall() {
        installInProgress = false
        installCancelled = false
    }

    fun install(
        context: Context,
        baseUrl: String,
        onProgress: (Map<String, Any>) -> Unit,
    ): Map<String, Any?> {
        try {
            ensureNotCancelled()
            val abi = deviceAbi()
            val bundled = bundledManifest(context, abi)
            val base = validatedRemoteBase(bundled, baseUrl, abi)
            onProgress(mapOf("phase" to "preparing", "received" to 0L, "total" to 0L))
            val manifestJson = bundled ?: downloadJson("$base/manifest-$abi.json")
            val manifest = parseManifest(manifestJson, abi)
            verifyManifestSignature(context, manifest)
            ensureNotCancelled()

            val root = runtimeRoot(context).apply { mkdirs() }
            // 运行中的 PRoot 会持有旧 rootfs；安装/升级前先干净停止。
            stop(context)
            recoverInterruptedInstall(root)
            requireFreeSpace(root, manifest)
            ensureNotCancelled()

            val downloads = File(root, "downloads").apply { mkdirs() }
            val partial = File(downloads, "${manifest.archive}.part")
            val completeArchive = File(downloads, manifest.archive)
            val reusable = completeArchive.takeIf {
                it.isFile && it.length() == manifest.bytes && sha256(it) == manifest.sha256
            }
            if (reusable == null) {
                completeArchive.delete()
                if (partial.length() == manifest.bytes) partial.delete()
                if (bundled != null && hasBundledArchive(context, manifest.archive)) {
                    onProgress(
                        mapOf("phase" to "downloading", "received" to 0L, "total" to manifest.bytes),
                    )
                    copyBundledArchive(context, manifest, partial, completeArchive, onProgress)
                } else {
                    check(base.isNotEmpty()) {
                        "安装包内置运行环境不完整（缺少 " +
                            "assets/development_runtime/${manifest.archive}.bin），且未配置可用的发布地址"
                    }
                    onProgress(
                        mapOf(
                            "phase" to "downloading",
                            "received" to existingBytes(partial, manifest.bytes),
                            "total" to manifest.bytes,
                        ),
                    )
                    downloadArchive(
                        URL("$base/${manifest.archive}"),
                        partial,
                        completeArchive,
                        manifest,
                        onProgress,
                    )
                }
            } else {
                onProgress(
                    mapOf(
                        "phase" to "downloading",
                        "received" to manifest.bytes,
                        "total" to manifest.bytes,
                    ),
                )
            }
            ensureNotCancelled()

            val staging = File(root, "installing").apply {
                deleteRecursively()
                mkdirs()
            }
            // 预检与解压共享“正在解压安装”阶段，避免校验期间进度停在下载 100%。
            onProgress(
                mapOf(
                    "phase" to "extracting",
                    "received" to manifest.bytes,
                    "total" to manifest.bytes,
                ),
            )
            // 解压前先校验归档条目契约，避免在非法归档上产生部分结果；返回是否以 ./ 锚定。
            val rooted = preflightArchive(completeArchive)
            ensureNotCancelled()
            // toybox --restrict 把首个条目当作解压锚点：仅 ./ 锚定归档可启用；
            // 线上 rootfs 首条目为 bin，此时条目校验已通过，改用普通模式解压。
            val extractCommand = mutableListOf(
                "/system/bin/toybox", "tar", "-xzf", completeArchive.absolutePath,
                "-C", staging.absolutePath, "-o",
            )
            if (rooted) extractCommand.add("--restrict")
            val extract = ProcessBuilder(extractCommand).redirectErrorStream(true).start()
            activeExtract = extract
            val extractOutput = StringBuilder()
            val extractReader = Thread {
                runCatching {
                    extract.inputStream.bufferedReader().useLines { lines ->
                        lines.forEach { line ->
                            synchronized(extractOutput) {
                                if (extractOutput.length > 4000) {
                                    extractOutput.delete(0, extractOutput.length - 3000)
                                }
                                extractOutput.append(line).append('\n')
                            }
                        }
                    }
                }
            }.apply { name = "missionbook-runtime-extract"; isDaemon = true; start() }
            val extractFinished = runCatching {
                extract.waitFor(10, TimeUnit.MINUTES)
            }.getOrDefault(false)
            activeExtract = null
            runCatching { extractReader.join(1_000) }
            val extractTail = synchronized(extractOutput) { extractOutput.toString() }.takeLast(1200)
            if (!extractFinished) {
                extract.destroyForcibly()
                runCatching { extract.waitFor(5, TimeUnit.SECONDS) }
                throw IllegalStateException("运行环境解压超时，已终止并保留原有环境")
            }
            ensureNotCancelled()
            check(extract.exitValue() == 0) { "运行环境解压失败：$extractTail" }
            check(
                File(staging, "usr/local/bin/dsh").isFile &&
                    File(staging, "opt/node/bin/node").isFile,
            ) { "运行环境不完整，缺少 DSH 或 Node.js" }

            // 解包阶段也可能撑满磁盘：事务提交前再次检查取消状态。
            ensureNotCancelled()
            DevelopmentRuntimeInstallTransaction.commit(
                root = root,
                staging = staging,
                version = manifest.version,
                manifestJson = manifestJson.toString(),
                ensureNotCancelled = ::ensureNotCancelled,
            )
            completeArchive.delete()
            downloads.deleteRecursively()
            onProgress(
                mapOf("phase" to "installed", "received" to manifest.bytes, "total" to manifest.bytes),
            )
            return status(context)
        } catch (error: Exception) {
            // 取消时删除临时下载；其它失败保留 .part 供断点续传，但清理解包暂存。
            val recoveryError = runCatching {
                recoverInterruptedInstall(runtimeRoot(context))
            }.exceptionOrNull()
            if (recoveryError != null) {
                error.addSuppressed(recoveryError)
                throw IllegalStateException("运行环境恢复未完成，已有文件已保留。${recoveryError.message}", error)
            }
            if (installCancelled || error is CancellationException) {
                cleanDownloads(context)
                throw CancellationException("安装已取消")
            }
            throw error
        } finally {
            activeDownload = null
            activePreflight = null
            activeExtract = null
        }
    }

    /** 从 UI 线程直接调用；让阻塞中的下载/校验/解包尽快退出。 */
    fun cancelInstall() {
        synchronized(this) {
            if (!installInProgress) return
            installCancelled = true
        }
        runCatching { activeDownload?.disconnect() }
        runCatching { activePreflight?.destroyForcibly() }
        runCatching { activeExtract?.destroyForcibly() }
    }

    fun hostRunning(context: Context, backend: String): Boolean =
        when (DevelopmentBackend.parse(backend)) {
            DevelopmentBackend.PROOT -> processRef.get()?.isAlive.orFalse()
            DevelopmentBackend.CHROOT -> chrootGuestRunning(runtimeRoot(context))
        }

    private var guideFiles = emptyList<File>()
    private var guideDirectory: File? = null

    private fun clearGuide() {
        guideFiles.forEach { it.delete() }
        guideFiles = emptyList()
        guideDirectory?.delete()
        guideDirectory = null
    }

    fun start(
        context: Context,
        backend: String = DevelopmentBackend.PROOT.wire,
        overlay: String? = null,
        guides: Map<String, String>? = null,
    ): String {
        val selected = DevelopmentBackend.parse(backend)
        val root = runtimeRoot(context)
        recoverIfIdle(root)
        val rootfs = File(root, "rootfs")
        val extra = overlay?.let {
            val dir = File(rootfs, "etc/dsh-app")
            check(dir.isDirectory && dir.canonicalFile == File(rootfs.canonicalFile, "etc/dsh-app"))
            File.createTempFile("missionbook-", ".patch.yml", dir)
        }
        try {
            if (extra != null) {
                clearGuide()
                val skills = File(extra.parentFile, extra.name + ".skills")
                check(skills.mkdir())
                guideDirectory = skills
                val documents = requireNotNull(guides)
                require(documents.isNotEmpty() && documents.keys.all { it.matches(Regex("missionbook-[a-z0-9-]+")) })
                guideFiles = documents.keys.map { File(skills, "$it.md") }
                guideFiles.forEach { it.writeText(documents.getValue(it.nameWithoutExtension)) }
                extra.writeText(requireNotNull(overlay).replace("__MISSIONBOOK_SKILLS__", "/etc/dsh-app/${skills.name}"))
            }
            val guestPatch = extra?.let { "/etc/dsh-app/${it.name}" }
            return when (selected) {
                DevelopmentBackend.PROOT -> {
                    // 同一 rootfs 不能同时被两种方式持有。
                    stopChroot(root, throwOnFailure = true)
                    startProot(context, guestPatch)
                }
                DevelopmentBackend.CHROOT -> {
                    stopProot(context, root)
                    startChroot(context, guestPatch)
                }
            }
        } catch (error: Exception) {
            if (extra != null) clearGuide()
            throw error
        } finally {
            extra?.delete()
        }
    }

    /**
     * PRoot 的 manifest.argv 把 `dsh web ...` 整条 shell 命令作为一项传入，参数以空白分隔。
     * 开发服务只许监听回环：缺少 `--host` 时补 `--host 127.0.0.1`，给出非回环值时拒绝启动。
     */
    private fun checkLoopbackHost(command: List<String>): List<String> {
        val dshWeb = Regex("(^|[\\s;])[^\\s;]*dsh\\s+web(?=[\\s;]|$)")
        val result = mutableListOf<String>()
        for (argument in command) {
            val match = dshWeb.find(argument)
            if (match == null) {
                result += argument
                continue
            }
            val paramsStart = match.range.last + 1
            // 参数区止于 shell 控制符，避免把后续命令当成 dsh web 的参数。
            var paramsEnd = paramsStart
            while (paramsEnd < argument.length && argument[paramsEnd] !in ";&|") paramsEnd++
            val params = if (paramsEnd == paramsStart) {
                emptyList()
            } else {
                argument.substring(paramsStart, paramsEnd).trim()
                    .split(Regex("\\s+")).filter { it.isNotEmpty() }
            }
            val host = params.firstOrNull { it == "--host" || it.startsWith("--host=") }
            if (host == null) {
                // 纯插入而不重建参数串：argv 项可能含带空格的引号段，split/join 会破坏它。
                result += argument.substring(0, paramsStart) + " --host 127.0.0.1" +
                    argument.substring(paramsStart)
                continue
            }
            val hostValue = if (host == "--host") {
                params.getOrNull(params.indexOf(host) + 1)
            } else {
                host.substringAfter('=')
            }
            check(hostValue == "127.0.0.1" || hostValue == "localhost") {
                "dsh web 必须监听回环地址（127.0.0.1 或 localhost），当前为 ${hostValue ?: "缺失 --host 值"}"
            }
            result += argument
        }
        return result
    }

    private fun startProot(context: Context, guestPatch: String?): String {
        val running = processRef.get()
        if (running?.isAlive == true) return checkNotNull(launchUrl)

        val root = runtimeRoot(context)
        // 上次进程被系统回收时可能留下仍在运行的 PRoot；先按 pid 文件清理。
        stopOrphan(root)
        File(root, "proot.pid").delete()
        File(root, "rootfs/tmp/dsh-web.pid").delete()

        val rootfs = File(root, "rootfs")
        check(status(context)["installed"] == true && rootfs.isDirectory) {
            "请先下载并安装本地 Linux 环境"
        }
        val manifest = parseManifest(
            JSONObject(File(root, "manifest.json").readText()), deviceAbi(),
        )
        val port = ServerSocket(0).use { it.localPort }
        val nativeDir = context.applicationInfo.nativeLibraryDir
        val tmp = File(context.cacheDir, "development-proot-tmp").apply { mkdirs() }
        val replacements = mapOf(
            "{NATIVE_LIB_DIR}" to nativeDir,
            "{ROOTFS}" to rootfs.canonicalPath,
            "{TMP}" to tmp.absolutePath,
            "{FILES_DIR}" to context.filesDir.absolutePath,
            "{PORT}" to port.toString(),
        )
        val command = mutableListOf<String>()
        var environmentInserted = false
        for (argument in manifest.argv) {
            if (argument == "{GUEST_ENV}") {
                command += "DSH_GO_RUNTIME_ROOT=${rootfs.canonicalPath}"
                environmentInserted = true
            } else {
                command += replacements.entries.fold(argument) { value, (key, replacement) ->
                    value.replace(key, replacement)
                }
            }
        }
        check(environmentInserted) { "运行环境启动参数不完整" }
        if (guestPatch != null) {
            val index = command.indexOfFirst { it.contains("dsh web --patch ") }
            check(index >= 0) { "当前运行环境不支持追加 MissionBook MCP 配置" }
            command[index] = command[index].replaceFirst("dsh web --patch ", "dsh web --patch $guestPatch --patch ")
        }
        val hardened = checkLoopbackHost(command)

        val prootPidFile = File(root, "proot.pid")
        val processCommand = listOf(
            "/system/bin/sh",
            "-c",
            "echo \$\$ > \"\$1\"; shift; exec \"\$@\"",
            "missionbook-proot",
            prootPidFile.absolutePath,
        ) + hardened
        val builder = ProcessBuilder(processCommand).directory(context.filesDir).redirectErrorStream(true)
        val environment = builder.environment()
        environment.clear()
        environment["PATH"] = "/system/bin:/system/xbin"
        environment["HOME"] = context.filesDir.absolutePath
        environment["TMPDIR"] = tmp.absolutePath
        environment["PROOT_TMP_DIR"] = tmp.absolutePath
        manifest.env.forEach { (key, value) ->
            environment[key] = replacements.entries.fold(value) { current, (placeholder, replacement) ->
                current.replace(placeholder, replacement)
            }
        }

        val process = builder.start()
        processRef.set(process)
        val ready = CompletableFuture<String>()
        val recentOutput = StringBuilder()
        Thread {
            process.inputStream.bufferedReader().useLines { lines ->
                lines.forEach { line ->
                    synchronized(recentOutput) {
                        if (recentOutput.length > 5000) recentOutput.delete(0, recentOutput.length - 3000)
                        recentOutput.append(line).append('\n')
                    }
                    manifest.tokenPattern.find(line)?.let { match ->
                        ready.complete("${match.groupValues[1]}?token=${match.groupValues[2]}")
                    }
                }
            }
        }.apply { name = "missionbook-dsh-output"; isDaemon = true; start() }

        try {
            val url = ready.get(90, TimeUnit.SECONDS)
            launchUrl = url
            return url
        } catch (error: Exception) {
            // 清理失败不应掩盖真正的启动错误。
            runCatching { stop(context) }
            val detail = synchronized(recentOutput) { recentOutput.toString() }
            throw IllegalStateException(
                "本地开发环境启动失败。${sanitizeStartOutput(detail, keepLast = 1800)}",
                error,
            )
        }
    }

    fun stop(context: Context) {
        clearGuide()
        val root = runtimeRoot(context)
        launchUrl = null
        // 两种方式共用同一个 guest pid 文件，先停止 chroot 再停止 PRoot。
        stopChroot(root, throwOnFailure = true)
        stopProot(context, root)
    }

    private fun stopProot(context: Context, root: File) {
        val process = processRef.getAndSet(null)
        val pidFile = File(root, "rootfs/tmp/dsh-web.pid")
        val guestPid = pidFile.takeIf(File::isFile)?.readText()?.trim()?.toIntOrNull()
        val prootPidFile = File(root, "proot.pid")
        val prootPid = prootPidFile.takeIf(File::isFile)?.readText()?.trim()?.toIntOrNull()
        // 先让 DSH 优雅退出，再由 PRoot 回收 tracee。
        killIfMatches(guestPid, "dsh", OsConstants.SIGTERM)
        if (process != null) {
            if (!process.waitFor(5, TimeUnit.SECONDS)) {
                killIfMatches(prootPid, "proot", OsConstants.SIGQUIT)
            }
            if (!process.waitFor(5, TimeUnit.SECONDS)) process.destroyForcibly()
        } else {
            // 应用进程被回收后句柄已丢失，但 pid 文件仍指向遗留进程。
            stopOrphan(root)
        }
        pidFile.delete()
        prootPidFile.delete()
    }

    private fun stopOrphan(root: File) {
        val guestPid = File(root, "rootfs/tmp/dsh-web.pid")
            .takeIf(File::isFile)?.readText()?.trim()?.toIntOrNull()
        val prootPid = File(root, "proot.pid")
            .takeIf(File::isFile)?.readText()?.trim()?.toIntOrNull()
        killIfMatches(guestPid, "dsh", OsConstants.SIGTERM)
        killIfMatches(prootPid, "proot", OsConstants.SIGQUIT)
    }

    /** 只向 cmdline 仍匹配目标程序的 pid 发信号，避免重启后 pid 复用误杀。 */
    private fun killIfMatches(pid: Int?, needle: String, signal: Int) {
        if (pid == null || pid <= 1) return
        val command = runCatching { File("/proc/$pid/cmdline").readText() }.getOrNull() ?: return
        if (!command.contains(needle)) return
        runCatching { Os.kill(pid, signal) }
    }

    // ---- chroot 后端 ----

    private fun chrootGuestRunning(root: File): Boolean {
        val pid = readPid(File(root, "rootfs/tmp/dsh-web.pid")) ?: return false
        return cmdlineMatches(pid, "dsh")
    }

    private fun readPid(file: File): Int? =
        DevelopmentChrootPlanner.parsePid(
            file.takeIf(File::isFile)?.let { runCatching { it.readText() }.getOrNull() },
        )

    private fun cmdlineMatches(pid: Int, needle: String): Boolean {
        if (pid <= 1) return false
        val command = runCatching { File("/proc/$pid/cmdline").readText() }.getOrNull()
            ?: return false
        return command.contains(needle)
    }

    private fun waitGone(pid: Int, timeoutMillis: Long) {
        val deadline = System.currentTimeMillis() + timeoutMillis
        while (System.currentTimeMillis() < deadline) {
            if (!cmdlineMatches(pid, "dsh")) return
            runCatching { Thread.sleep(100) }
        }
    }

    private data class RootCommandResult(val exitCode: Int, val output: String)

    /** 通过 su 执行一次性脚本；没有可用 su 时返回 null。 */
    private fun runAsRoot(
        script: String,
        timeoutMillis: Long,
        suPath: String? = RootProbe.firstSuPath(),
    ): RootCommandResult? {
        val path = suPath ?: return null
        val process = runCatching {
            ProcessBuilder(path, "-c", script).redirectErrorStream(true).start()
        }.getOrNull() ?: return null
        // 读取与等待并行，保证 su 等待授权时超时仍然生效。
        val output = StringBuilder()
        val reader = Thread {
            runCatching {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        synchronized(output) { output.append(line).append('\n') }
                    }
                }
            }
        }.apply { isDaemon = true; start() }
        val finished = runCatching {
            process.waitFor(timeoutMillis, TimeUnit.MILLISECONDS)
        }.getOrDefault(false)
        if (!finished) {
            process.destroyForcibly()
            runCatching { process.waitFor(1, TimeUnit.SECONDS) }
            runCatching { reader.join(500) }
            return RootCommandResult(-1, synchronized(output) { output.toString() })
        }
        runCatching { reader.join(1_000) }
        val text = synchronized(output) { output.toString() }
        return RootCommandResult(runCatching { process.exitValue() }.getOrDefault(-1), text)
    }

    /** 等待授权时可能触发的系统弹窗不可重复；失败信息不含 token 或完整 URL。 */
    private fun sanitizeStartOutput(text: String, keepLast: Int = 600): String = text
        .replace(Regex("(?i)Bearer [A-Za-z0-9_=+-]+"), "Bearer ***")
        .replace(Regex("token=[A-Za-z0-9_-]+"), "token=***")
        .replace(Regex("https?://127\\.0\\.0\\.1:[0-9]+/\\S*"), "http://127.0.0.1/***")
        .takeLast(keepLast)

    private fun startChroot(context: Context, guestPatch: String?): String {
        val root = runtimeRoot(context)
        val rootfs = File(root, "rootfs")
        check(status(context, DevelopmentBackend.CHROOT.wire)["installed"] == true &&
            rootfs.isDirectory) {
            "请先下载并安装本地 Linux 环境"
        }
        // 应用进程被回收后可能留下 chroot/挂载；先按 pid 与 cmdline 校验清理。
        if (chrootGuestRunning(root)) {
            launchUrl?.let { return it }
        }
        stopChroot(root, throwOnFailure = true)

        val probe = RootProbe.probeInternal()
        if (!probe.available) {
            val code = when (probe.reasonCode) {
                "root_timeout", "root_unavailable" -> probe.reasonCode
                else -> "root_denied"
            }
            throw DevelopmentStartException(code, "需要 Root 授权才能使用 chroot 运行方式")
        }
        val suPath = probe.suPath
            ?: throw DevelopmentStartException("chroot_unavailable", "没有可用的 su 路径")
        val preflight = runAsRoot(
            "command -v chroot >/dev/null 2>&1 && command -v mount >/dev/null 2>&1 && " +
                "command -v umount >/dev/null 2>&1 && echo missionbook:chroot:ok",
            15_000,
            suPath,
        )
        if (preflight == null || preflight.exitCode != 0 ||
            !preflight.output.contains("missionbook:chroot:ok")) {
            throw DevelopmentStartException(
                "chroot_unavailable",
                "当前系统缺少 chroot、mount 或 umount 命令",
            )
        }

        val manifest = parseManifest(
            JSONObject(File(root, "manifest.json").readText()), deviceAbi(),
        )
        val port = ServerSocket(0).use { it.localPort }
        val plan = try {
            DevelopmentChrootPlanner.plan(
                runtimeRoot = root.absolutePath,
                rootfs = rootfs.absolutePath,
                port = port,
                manifestEnv = manifest.env,
                guestPatch = guestPatch,
                tokenPattern = manifest.tokenPatternText,
            )
        } catch (error: IllegalArgumentException) {
            throw DevelopmentStartException(
                "chroot_unavailable",
                "运行环境清单不适用于 chroot：${error.message}",
            )
        }

        val process = try {
            ProcessBuilder(suPath, "-c", plan.startScript)
                .redirectErrorStream(true)
                .start()
        } catch (error: Exception) {
            throw DevelopmentStartException("start_failed", "无法执行 chroot 启动命令")
        }
        chrootProcessRef.set(process)
        val ready = CompletableFuture<String>()
        val recentOutput = StringBuilder()
        Thread {
            process.inputStream.bufferedReader().useLines { lines ->
                lines.forEach { line ->
                    synchronized(recentOutput) {
                        if (recentOutput.length > 5000) {
                            recentOutput.delete(0, recentOutput.length - 3000)
                        }
                        recentOutput.append(line).append('\n')
                    }
                    plan.tokenRegex.find(line)?.let { match ->
                        ready.complete("${match.groupValues[1]}?token=${match.groupValues[2]}")
                    }
                }
            }
        }.apply { name = "missionbook-dsh-chroot-output"; isDaemon = true; start() }

        try {
            val url = ready.get(90, TimeUnit.SECONDS)
            launchUrl = url
            return url
        } catch (error: Exception) {
            val detail = synchronized(recentOutput) { recentOutput.toString() }
            val code = when {
                detail.contains("missionbook:chroot:mount_failed") -> "mount_failed"
                detail.contains("missionbook:chroot:unmount_failed") -> "unmount_failed"
                else -> "start_failed"
            }
            stopChroot(root, throwOnFailure = false)
            throw DevelopmentStartException(
                code,
                "本地开发环境启动失败（chroot）。${sanitizeStartOutput(detail)}",
            )
        }
    }

    /**
     * 停止 chroot：guest pid 先 SIGTERM，再回收 wrapper，最后逆序卸载并删除标记。
     * 卸载失败且 [throwOnFailure] 为 true 时保留现场并抛出可重试错误。
     */
    private fun stopChroot(root: File, throwOnFailure: Boolean) {
        val rootfs = File(root, "rootfs")
        val guestPidFile = File(rootfs, "tmp/dsh-web.pid")
        val wrapperPidFile = File(root, "chroot.pid")
        val marker = File(root, "chroot.mounts")
        val process = chrootProcessRef.get()
        val guestPid = readPid(guestPidFile)
        if (guestPid != null) {
            killIfMatches(guestPid, "dsh", OsConstants.SIGTERM)
            waitGone(guestPid, 5_000)
        }
        if (process != null) {
            if (!process.waitFor(3, TimeUnit.SECONDS)) {
                killIfMatches(readPid(wrapperPidFile), CHROOT_MARKER, OsConstants.SIGTERM)
                if (!process.waitFor(3, TimeUnit.SECONDS)) process.destroyForcibly()
            }
            chrootProcessRef.compareAndSet(process, null)
        } else {
            killIfMatches(readPid(wrapperPidFile), CHROOT_MARKER, OsConstants.SIGTERM)
        }
        if (!marker.exists()) {
            guestPidFile.delete()
            wrapperPidFile.delete()
            return
        }
        val result = runAsRoot(
            DevelopmentChrootPlanner.umountScript(root.absolutePath, rootfs.absolutePath),
            15_000,
        )
        if (result?.exitCode == 0) {
            marker.delete()
            wrapperPidFile.delete()
            guestPidFile.delete()
        } else if (throwOnFailure) {
            throw DevelopmentStartException(
                "unmount_failed",
                "无法卸载 chroot 挂载点，已保留现场以便重试",
            )
        }
    }

    private fun parseManifest(json: JSONObject, abi: String): Manifest {
        require(json.optInt("schema") == 1 && json.optString("abi") == abi) {
            "没有适用于此设备的运行环境"
        }
        val archive = json.getString("rootfs")
        require(archive.matches(Regex("rootfs-[a-z0-9_-]+\\.tar\\.gz"))) { "运行环境文件名无效" }
        val bytes = json.getLong("rootfsBytes")
        val sha256 = json.getString("rootfsSha256")
        require(bytes in 1..MAX_ARCHIVE_BYTES && sha256.matches(Regex("[0-9a-f]{64}"))) {
            "运行环境清单无效"
        }
        val launch = json.getJSONObject("launch")
        val argvJson = launch.getJSONArray("argv")
        val argv = List(argvJson.length()) { argvJson.getString(it) }
        val envJson = launch.getJSONObject("env")
        val env = envJson.keys().asSequence().associateWith { envJson.getString(it) }
        val tokenPatternText = launch.getJSONObject("tokenLine").getString("regex")
        val pattern = tokenPatternText.toRegex()
        val version = json.getString("runtimeVersion").trim()
        require(version.isNotEmpty()) { "运行环境版本无效" }
        val uncompressed = json.optLong("uncompressedBytes", 0L).takeIf { it > 0 }
            ?: bytes * 3
        val upgrade = json.optJSONObject("upgrade")
        val toolchainObj = json.optJSONObject("toolchain")
        val manifestToolchain = linkedMapOf<String, String>()
        if (toolchainObj != null) {
            toolchainObj.keys().forEach { key ->
                val v = toolchainObj.optString(key).trim()
                if (v.isNotEmpty()) manifestToolchain[key.lowercase()] = v
            }
        }
        return Manifest(
            abi,
            version,
            archive,
            bytes,
            sha256,
            uncompressed,
            argv,
            env,
            pattern,
            tokenPatternText,
            json.optString("dshVersion").trim().takeIf { it.isNotEmpty() },
            json.optString("nodeVersion").trim().takeIf { it.isNotEmpty() },
            (json.optString("ubuntuVersion").trim().takeIf { it.isNotEmpty() }
                ?: upgrade?.optString("ubuntuVersion")?.trim()?.takeIf { it.isNotEmpty() }),
            json.optJSONObject("dshGoBridge")
                ?.optString("version")?.trim()?.takeIf { it.isNotEmpty() },
            json.optString("pythonVersion").trim().takeIf { it.isNotEmpty() },
            json.optString("gitVersion").trim().takeIf { it.isNotEmpty() },
            json.optString("pnpmVersion").trim().takeIf { it.isNotEmpty() },
            manifestToolchain,
            json.optString("signature").trim().takeIf { it.isNotEmpty() },
            json.optString("keyId").trim().takeIf { it.isNotEmpty() },
        )
    }

    /** 公钥缺失时返回 UNVERIFIED；状态查询用它，不打断已安装用户的启动。 */
    private fun signatureState(context: Context, manifest: Manifest): ManifestSignature.Result =
        ManifestSignature.evaluate(
            payload = ManifestSignature.payload(
                manifest.abi, manifest.version, manifest.sha256, manifest.bytes,
            ),
            signatureBase64 = manifest.signature,
            keyId = manifest.keyId,
            archiveSha256 = manifest.sha256,
            publicKeyPem = bundledPublicKey(context),
        )

    /** 安装与更新检查前强制校验；公钥已配置时任何不匹配都抛出可读错误。 */
    private fun verifyManifestSignature(context: Context, manifest: Manifest) {
        val result = ManifestSignature.requireValid(
            payload = ManifestSignature.payload(
                manifest.abi, manifest.version, manifest.sha256, manifest.bytes,
            ),
            signatureBase64 = manifest.signature,
            keyId = manifest.keyId,
            archiveSha256 = manifest.sha256,
            publicKeyPem = bundledPublicKey(context),
        )
        if (result.unverified) Log.w(LOG_TAG, result.message)
    }

    private fun bundledPublicKey(context: Context): String? = runCatching {
        context.assets.open(BUNDLED_PUBLIC_KEY).bufferedReader().use { it.readText() }
    }.getOrNull()

    /** 内置清单与归档同时存在才算可离线安装；否则由 Dart 决定是否允许远端。 */
    private fun bundledRuntimeAvailable(context: Context, abi: String): Boolean = runCatching {
        val manifest = bundledManifest(context, abi)?.let { parseManifest(it, abi) } ?: return false
        hasBundledArchive(context, manifest.archive)
    }.getOrDefault(false)

    private fun missingBundledRuntimeMessage(abi: String): String =
        "安装包未内置本地运行环境（缺少 assets/development_runtime/manifest-$abi.json），" +
            "且未配置可用的发布地址。需由构建脚本 tool/development_runtime/build_manifest.ps1 " +
            "生成清单并放入内置资产，或使用 " +
            "--dart-define=MISSIONBOOK_DEVELOPMENT_RUNTIME_BASE_URL 指向已发布地址。"

    private fun validatedRemoteBase(bundled: JSONObject?, baseUrl: String, abi: String): String {
        if (bundled == null) {
            check(baseUrl.isNotBlank()) { missingBundledRuntimeMessage(abi) }
            Log.i(LOG_TAG, "内置运行环境缺失，使用远端地址：${baseUrl.trimEnd('/')}")
        }
        return if (baseUrl.isBlank()) "" else validatedBase(baseUrl)
    }

    private fun validatedBase(baseUrl: String): String {
        val base = baseUrl.trimEnd('/')
        require(base.startsWith("https://") || isLoopbackHttp(base)) { "运行环境下载地址无效" }
        return base
    }

    private fun requireFreeSpace(root: File, manifest: Manifest) {
        // 升级时旧 rootfs、已下载归档与新解压目录并存，按三者之和估算峰值占用。
        val installedBytes = directorySize(File(root, "rootfs"))
        val required = installedBytes + manifest.bytes + manifest.uncompressedBytes + INSTALL_MARGIN_BYTES
        val available = runCatching { StatFs(root.absolutePath).availableBytes }.getOrDefault(Long.MAX_VALUE)
        check(available >= required) {
            "存储空间不足：安装至少需要 ${required / 1048576} MiB，当前可用 ${available / 1048576} MiB"
        }
    }

    private fun directorySize(directory: File): Long {
        if (!directory.isDirectory) return 0L
        return runCatching {
            directory.walkTopDown().filter { it.isFile }.sumOf { it.length() }
        }.getOrDefault(0L)
    }

    /** 用 toybox 读取归档条目并校验路径与链接逃逸；返回值表示归档是否以 ./ 锚定（可启用 --restrict）。 */
    private fun preflightArchive(archive: File): Boolean {
        ensureNotCancelled()
        val process = runCatching {
            ProcessBuilder("/system/bin/toybox", "tar", "-tvzf", archive.absolutePath)
                .redirectErrorStream(true)
                .start()
        }.getOrElse {
            throw IllegalStateException("运行环境归档不兼容：无法启动归档检查", it)
        }
        activePreflight = process
        if (installCancelled) runCatching { process.destroyForcibly() }
        val output = StringBuilder()
        val reader = Thread {
            runCatching {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        synchronized(output) { output.append(line).append('\n') }
                    }
                }
            }
        }.apply { name = "missionbook-runtime-preflight"; isDaemon = true; start() }
        try {
            // 312 MiB 归档解压后约 955 MiB，平板上列表耗时可达数十秒，不能用 15 秒这类短预算。
            val finished = runCatching { process.waitFor(90, TimeUnit.SECONDS) }.getOrDefault(false)
            if (installCancelled) throw CancellationException("安装已取消")
            if (!finished) {
                process.destroyForcibly()
                runCatching { reader.join(500) }
                throw IllegalStateException("运行环境归档不兼容：读取归档目录超时")
            }
            runCatching { reader.join(1_000) }
            ensureNotCancelled()
            if (runCatching { process.exitValue() }.getOrDefault(-1) != 0) {
                throw IllegalStateException("运行环境归档不兼容：无法读取归档目录")
            }
            val entries = DevelopmentArchivePolicy.parseListing(synchronized(output) { output.toString() })
            val reason = DevelopmentArchivePolicy.validate(entries)
            if (reason != null) {
                throw IllegalStateException("运行环境归档不兼容：$reason")
            }
            return DevelopmentArchivePolicy.isRootAnchored(entries)
        } finally {
            if (activePreflight === process) activePreflight = null
            if (process.isAlive) runCatching { process.destroyForcibly() }
        }
    }

    private fun downloadJson(url: String): JSONObject {
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.connectTimeout = 15_000
        connection.readTimeout = 30_000
        connection.instanceFollowRedirects = true
        return try {
            check(connection.responseCode in 200..299) {
                "获取运行环境清单失败，HTTP ${connection.responseCode}"
            }
            connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
        } finally {
            connection.disconnect()
        }
    }

    private fun existingBytes(partial: File, total: Long): Long =
        partial.takeIf(File::isFile)?.length()?.takeIf { it in 1 until total } ?: 0L

    /** 安装包内置清单；没有内置资产时返回 null，继续走远端下载。 */
    private fun bundledManifest(context: Context, abi: String): JSONObject? {
        val stream = runCatching {
            context.assets.open("$BUNDLED_ASSET_DIR/manifest-$abi.json")
        }.getOrNull() ?: return null
        return stream.bufferedReader().use { JSONObject(it.readText()) }
    }

    private fun hasBundledArchive(context: Context, name: String): Boolean =
        runCatching { context.assets.open(bundledArchivePath(name)).close() }.isSuccess

    /** aapt2 会解压 `.gz` 资产并去掉扩展名，所以内置归档以 `.bin` 存放，内容仍是 gzip。 */
    private fun bundledArchivePath(name: String) = "$BUNDLED_ASSET_DIR/$name.bin"

    /** 把内置归档复制到下载目录；仍按清单校验字节数与 SHA-256。 */
    private fun copyBundledArchive(
        context: Context,
        manifest: Manifest,
        partial: File,
        complete: File,
        onProgress: (Map<String, Any>) -> Unit,
    ) {
        partial.delete()
        var received = 0L
        var lastReportedAt = 0L
        fun reportProgress(force: Boolean = false) {
            val now = System.nanoTime() / 1_000_000L
            if (!force && lastReportedAt != 0L && now - lastReportedAt < PROGRESS_INTERVAL_MS) return
            lastReportedAt = now
            onProgress(
                mapOf("phase" to "downloading", "received" to received, "total" to manifest.bytes),
            )
        }
        context.assets.open(bundledArchivePath(manifest.archive)).use { input ->
            FileOutputStream(partial).buffered().use { output ->
                val buffer = ByteArray(512 * 1024)
                while (true) {
                    ensureNotCancelled()
                    val count = input.read(buffer)
                    if (count < 0) break
                    output.write(buffer, 0, count)
                    received += count
                    reportProgress()
                }
            }
        }
        ensureNotCancelled()
        reportProgress(force = true)
        check(received == manifest.bytes) { "内置运行环境不完整，文件大小不匹配" }
        check(sha256(partial) == manifest.sha256) { "运行环境校验失败，文件摘要不匹配" }
        complete.delete()
        check(partial.renameTo(complete)) { "无法保存运行环境归档" }
    }

    private fun downloadArchive(
        url: URL,
        partial: File,
        complete: File,
        manifest: Manifest,
        onProgress: (Map<String, Any>) -> Unit,
    ) {
        var existing = existingBytes(partial, manifest.bytes)
        if (partial.isFile && existing == 0L) partial.delete()
        val connection = url.openConnection() as HttpURLConnection
        activeDownload = connection
        connection.connectTimeout = 20_000
        connection.readTimeout = 60_000
        connection.instanceFollowRedirects = true
        if (existing > 0) {
            connection.setRequestProperty("Range", "bytes=$existing-")
        }
        try {
            val code = connection.responseCode
            check(code in 200..299) { "下载运行环境失败，HTTP $code" }
            // 服务器不支持 Range 时返回 200，从头开始而不是追加损坏文件。
            if (existing > 0 && code != HttpURLConnection.HTTP_PARTIAL) {
                partial.delete()
                existing = 0
            }
            var received = existing
            var lastReportedAt = 0L
            fun reportProgress(force: Boolean = false) {
                val now = System.nanoTime() / 1_000_000L
                if (!force && lastReportedAt != 0L && now - lastReportedAt < PROGRESS_INTERVAL_MS) return
                lastReportedAt = now
                onProgress(
                    mapOf("phase" to "downloading", "received" to received, "total" to manifest.bytes),
                )
            }
            connection.inputStream.use { input ->
                FileOutputStream(partial, existing > 0).buffered().use { output ->
                    val buffer = ByteArray(512 * 1024)
                    while (true) {
                        ensureNotCancelled()
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        received += count
                        reportProgress()
                    }
                }
            }
            ensureNotCancelled()
            reportProgress(force = true)
            check(received == manifest.bytes) { "运行环境下载不完整，文件大小不匹配" }
            val actual = sha256(partial)
            check(actual == manifest.sha256) { "运行环境校验失败，文件摘要不匹配" }
            complete.delete()
            check(partial.renameTo(complete)) { "无法保存运行环境下载文件" }
        } finally {
            activeDownload = null
            connection.disconnect()
        }
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buffer = ByteArray(512 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun ensureNotCancelled() {
        if (installCancelled) throw CancellationException("安装已取消")
    }

    private fun cleanDownloads(context: Context) {
        File(runtimeRoot(context), "downloads").deleteRecursively()
    }

    private fun isLoopbackHttp(value: String): Boolean = runCatching {
        val url = URL(value)
        url.protocol == "http" && url.host in setOf("127.0.0.1", "localhost", "10.0.2.2")
    }.getOrDefault(false)

    private fun runtimeRoot(context: Context) = File(context.filesDir, "development-runtime")

    private fun recoverInterruptedInstall(root: File) {
        DevelopmentRuntimeInstallTransaction.recover(root)
    }

    /** 仅在非安装且无活跃解压时恢复被中断的替换事务，避免与正在进行的安装冲突。 */
    private fun recoverIfIdle(root: File) {
        if (installInProgress || activeExtract != null) return
        runCatching { DevelopmentRuntimeInstallTransaction.recover(root) }
            .onFailure { Log.w(LOG_TAG, "运行环境事务恢复失败：${it.message}") }
    }

    private fun deviceAbi(): String = Build.SUPPORTED_ABIS.firstOrNull { it == "arm64-v8a" || it == "x86_64" }
        ?: error("此设备暂不支持本地开发环境")

    private fun Boolean?.orFalse() = this ?: false
}
