package chat.liuxin.mission_book

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import android.app.Activity
import android.os.Bundle
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Android 系统桥：文件选择、备份保存、版本与通知能力查询。
 *
 * 系统 ACTION_OPEN_DOCUMENT 负责授权；选中的外部 Uri 会先复制到应用 cache，
 * Flutter 随后再复制到正式的 Evidence 私有目录。这样既不申请存储权限，也不
 * 长期依赖 ContentProvider 的临时授权。
 */
class MainActivity : FlutterActivity() {
    private val workspaceLease = Any()
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        AssistantWorkspaceHost.acquire(context, workspaceLease)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    private var pendingBackupResult: MethodChannel.Result? = null
    private var pendingBackupFile: File? = null
    private var pendingWebDownloadFile: File? = null
    private var pendingWebFileCallback: ValueCallback<Array<Uri>>? = null
    private var pendingFileResult: MethodChannel.Result? = null
    private var pendingFileLimit = MAX_ATTACHMENT_BYTES
    private var pendingOverlayResult: MethodChannel.Result? = null
    private var pendingOverlayActivation = false
    private var pendingAssistantOpen = false
    private var pendingMission: String? = null
    private var pendingAssistantSession: String? = null
    private var pendingAssistantRequest: String? = null
    private var pendingAssistantRecord: String? = null
    private var pendingAssistantRoute: String? = null
    private var pendingExternalLaunch = false
    private var assistantOverlayChannel: MethodChannel? = null
    private var pendingWidgetOpen = false
    private var pendingWidgetMission: String? = null
    private var pendingUsageOpen = false
    private var deviceChannel: MethodChannel? = null
    private var fileSelectorChannel: MethodChannel? = null
    private var developmentRuntimeProgress: EventChannel.EventSink? = null
    // ContentProvider 读取、能力查询和文件写入交给后台线程，避免阻塞 Flutter 界面。
    private val fileCopyExecutor = Executors.newSingleThreadExecutor()
    private val developmentRuntimeExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingExternalLaunch = intent?.action != Intent.ACTION_MAIN
        super.onCreate(savedInstanceState)
        ensureNotificationChannels()
        pendingAssistantOpen = intent?.getBooleanExtra(EXTRA_OPEN_ASSISTANT, false) == true
        pendingMission = intent?.getStringExtra(EXTRA_ASSISTANT_MISSION)
        pendingAssistantSession = intent?.getStringExtra(EXTRA_ASSISTANT_SESSION)
        pendingAssistantRequest = intent?.getStringExtra(AssistantRequestNotifications.REQUEST)
        pendingAssistantRecord = intent?.getStringExtra(EXTRA_ASSISTANT_RECORD)
        captureAssistantRoute(intent)
        captureWidgetEntry(intent)
    }

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val execution = NotificationChannel(
            "mission_execution_v2",
            "执行状态",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "专注计时与暂停任务，静默更新"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        val reminders = NotificationChannel(
            "mission_reminders",
            "任务提醒",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "固定任务开始前的提醒"
        }
        val proactive = NotificationChannel(
            "proactive_assistant",
            "主动助手",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "主动助手建议与提醒，低优先级且可清除"
            setSound(null, null)
            enableVibration(false)
        }
        manager.createNotificationChannels(listOf(execution, reminders, proactive))
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        registerPlanningOcr(flutterEngine.dartExecutor.binaryMessenger)
        super.configureFlutterEngine(flutterEngine)
        PlannedAlarm.attach(flutterEngine, applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mission_book/development_runtime")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hostRunning" -> developmentRuntimeExecutor.execute {
                        val backend = call.argument<String>("backend") ?: "proot"
                        val running = runCatching { DevelopmentRuntime.hostRunning(applicationContext, backend) }.getOrDefault(false)
                        runOnUiThread { result.success(running) }
                    }
                    "status" -> developmentRuntimeExecutor.execute {
                        val backend = call.argument<String>("backend") ?: "proot"
                        runCatching { DevelopmentRuntime.status(applicationContext, backend) }
                            .onSuccess { value -> runOnUiThread { result.success(value) } }
                            .onFailure { error ->
                                runOnUiThread {
                                    result.error("runtime_status_failed", error.message, null)
                                }
                            }
                    }
                    "probeRoot" -> developmentRuntimeExecutor.execute {
                        runCatching { RootProbe.probe() }
                            .onSuccess { value -> runOnUiThread { result.success(value) } }
                            .onFailure { error ->
                                runOnUiThread {
                                    result.error("root_probe_failed", error.message, null)
                                }
                            }
                    }
                    "install" -> {
                        val baseUrl = call.argument<String>("baseUrl")
                        if (baseUrl.isNullOrBlank()) {
                            result.error("invalid_runtime_source", "运行环境下载地址为空", null)
                        } else if (!DevelopmentRuntime.beginInstall()) {
                            result.error(
                                "runtime_install_in_progress",
                                "运行环境安装已在进行中",
                                null,
                            )
                        } else {
                            developmentRuntimeExecutor.execute {
                                try {
                                    runCatching {
                                        DevelopmentRuntime.install(applicationContext, baseUrl) { progress ->
                                            runOnUiThread { developmentRuntimeProgress?.success(progress) }
                                        }
                                    }.onSuccess { value -> runOnUiThread { result.success(value) } }
                                        .onFailure { error ->
                                            val code = if (error is java.util.concurrent.CancellationException) {
                                                "runtime_install_cancelled"
                                            } else {
                                                "runtime_install_failed"
                                            }
                                            runOnUiThread { result.error(code, error.message, null) }
                                        }
                                } finally {
                                    DevelopmentRuntime.finishInstall()
                                }
                            }
                        }
                    }
                    "cancelInstall" -> {
                        // 不能排进单线程执行器：它会排在正在进行的安装之后。
                        DevelopmentRuntime.cancelInstall()
                        result.success(null)
                    }
                    "checkUpdate" -> {
                        val baseUrl = call.argument<String>("baseUrl")
                        if (baseUrl.isNullOrBlank()) {
                            result.error("invalid_runtime_source", "运行环境下载地址为空", null)
                        } else {
                            developmentRuntimeExecutor.execute {
                                runCatching {
                                    DevelopmentRuntime.checkUpdate(applicationContext, baseUrl)
                                }.onSuccess { value -> runOnUiThread { result.success(value) } }
                                    .onFailure { error ->
                                        runOnUiThread {
                                            result.error("runtime_update_failed", error.message, null)
                                        }
                                    }
                            }
                        }
                    }
                    "start" -> developmentRuntimeExecutor.execute {
                        val backend = call.argument<String>("backend") ?: "proot"
                        runCatching {
                            DevelopmentRuntime.start(
                                applicationContext, backend,
                                call.argument<String>("missionBookOverlay"),
                                call.argument<Map<String, String>>("missionBookGuides"),
                            )
                        }
                            .onSuccess { url -> runOnUiThread { result.success(url) } }
                            .onFailure { error ->
                                val code = (error as? DevelopmentStartException)?.code
                                    ?: "runtime_start_failed"
                                runOnUiThread { result.error(code, error.message, null) }
                            }
                    }
                    "stop" -> developmentRuntimeExecutor.execute {
                        runCatching { DevelopmentRuntime.stop(applicationContext) }
                            .onSuccess { runOnUiThread { result.success(null) } }
                            .onFailure { error ->
                                runOnUiThread { result.error("runtime_stop_failed", error.message, null) }
                            }
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "mission_book/development_runtime/events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    developmentRuntimeProgress = events
                }

                override fun onCancel(arguments: Any?) {
                    developmentRuntimeProgress = null
                }
            })
        assistantOverlayChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ASSISTANT_OVERLAY_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingOpen" -> {
                        val pending = pendingAssistantOpen
                        pendingAssistantOpen = false
                        intent?.removeExtra(EXTRA_OPEN_ASSISTANT)
                        result.success(pending)
                    }
                    "consumeExternalLaunch" -> {
                        val pending = pendingExternalLaunch
                        pendingExternalLaunch = false
                        result.success(pending)
                    }
                    "consumeAssistantSession" -> {
                        val id = pendingAssistantSession
                        pendingAssistantSession = null
                        intent?.removeExtra(EXTRA_ASSISTANT_SESSION)
                        result.success(id)
                    }
                    "consumePendingMission" -> {
                        val id = pendingMission
                        pendingMission = null
                        intent?.removeExtra(EXTRA_ASSISTANT_MISSION)
                        result.success(id)
                    }
                    "consumeWidgetOpen" -> {
                        val entry = when {
                            !pendingWidgetOpen -> null
                            pendingUsageOpen -> mapOf("route" to "usage")
                            else -> mapOf("missionId" to pendingWidgetMission)
                        }
                        pendingWidgetOpen = false
                        pendingWidgetMission = null
                        pendingUsageOpen = false
                        if (entry != null) intent?.removeExtra(TodayWidgetProvider.MISSION_ID)
                        result.success(entry)
                    }
                    "consumeAssistantRecord" -> {
                        val id = pendingAssistantRecord
                        pendingAssistantRecord = null
                        intent?.removeExtra(EXTRA_ASSISTANT_RECORD)
                        result.success(id)
                    }
                    // 悬浮语音面板的「打开语音设置」：一次性取走，重复调用返回 null。
                    "consumeAssistantRequest" -> {
                        result.success(pendingAssistantRequest)
                        pendingAssistantRequest = null
                        intent?.removeExtra(AssistantRequestNotifications.REQUEST)
                    }
                    "consumeAssistantRoute" -> {
                        val route = pendingAssistantRoute
                        pendingAssistantRoute = null
                        intent?.removeExtra(AssistantOverlayVoiceActivity.EXTRA_ASSISTANT_ROUTE)
                        result.success(route?.let { mapOf("route" to it) })
                    }
                    else -> result.notImplemented()
                }
            }
        }
        fileCopyExecutor.execute {
            fileSelectorCacheRoot().deleteRecursively()
            deleteStaleAssistantCaptures()
        }
        deviceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mission_book/device")
        deviceChannel?.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "installUpdate" -> {
                            val path = requireNotNull(call.argument<String>("path"))
                            val build = requireNotNull(call.argument<Number>("build"))
                            result.success(installUpdate(File(path), build.toLong()))
                        }
                        "capabilities" -> {
                            fileCopyExecutor.execute {
                                try {
                                    ensureNotificationChannels()
                                    val info = packageManager.getPackageInfo(packageName, 0)
                                    val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                                    val manager = getSystemService(NotificationManager::class.java)
                                    val channelEnabled = if (Build.VERSION.SDK_INT >= 26)
                                        manager.getNotificationChannel("mission_execution_v2")?.let { it.importance != NotificationManager.IMPORTANCE_NONE }
                                        else true
                                    val focus = XiaomiFocusSupport.read(applicationContext)
                                    val value = mapOf(
                                        "version" to "${info.versionName} ($code)",
                                        "buildNumber" to code,
                                        "notifications" to manager.areNotificationsEnabled(),
                                        "exactAlarms" to (Build.VERSION.SDK_INT < 31 || getSystemService(AlarmManager::class.java).canScheduleExactAlarms()),
                                        "executionNotifications" to channelEnabled,
                                        "islandSupported" to focus.islandSupported,
                                        "focusPermission" to focus.focusPermission,
                                        "focusConfigured" to focus.configured,
                                    )
                                    runOnUiThread { result.success(value) }
                                } catch (error: Exception) {
                                    runOnUiThread { result.error("device_operation_failed", error.message, null) }
                                }
                            }
                        }
                        "notificationSettings" -> {
                            ensureNotificationChannels()
                            val intent = if (Build.VERSION.SDK_INT >= 26) Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            else appDetailsIntent()
                            startActivityWithFallback(intent)
                            result.success(null)
                        }
                        "exactAlarmSettings" -> {
                            val intent = if (Build.VERSION.SDK_INT >= 31) Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName"))
                            else appDetailsIntent()
                            startActivityWithFallback(intent)
                            result.success(null)
                        }
                        "overlaySettings" -> {
                            pendingOverlayActivation = true
                            openOverlaySettings()
                            result.success(null)
                        }
                        "syncAssistantOverlayPersona" -> {
                            val prefs = getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
                            val name = call.argument<String>("name") ?: "书祺"
                            val avatar = call.argument<String>("avatar") ?: "spark"
                            val asset = call.argument<String>("avatarAsset")
                            val custom = call.argument<String>("customAvatarBase64")
                            check(name.length <= 48 && (custom?.length ?: 0) <= 262144) { "头像数据过大" }
                            val changed = prefs.getString("persona_name", null) != name ||
                                prefs.getString("persona_avatar", null) != avatar ||
                                prefs.getString("persona_avatar_asset", null) != asset ||
                                prefs.getString("persona_custom_avatar", null) != custom
                            if (changed) {
                                prefs.edit().putString("persona_name", name).putString("persona_avatar", avatar)
                                    .putString("persona_avatar_asset", asset)
                                    .putString("persona_custom_avatar", custom).apply()
                                if (overlayEnabled()) sendOverlayAction(AssistantOverlayService.ACTION_REFRESH)
                            }
                            result.success(null)
                        }
                        "refreshAssistantOverlayAppearance" -> {
                            // Flutter 已原子保存完整偏好，原生只通知悬浮入口重读。
                            if (overlayEnabled()) sendOverlayAction(AssistantOverlayService.ACTION_REFRESH)
                            result.success(null)
                        }
                        "toggleAssistantOverlay" -> toggleAssistantOverlay(result)
                        "requestAssistantOverlay" -> requestAssistantOverlay(result)
                        "assistantOverlayEnabled" -> result.success(overlayEnabled() && Settings.canDrawOverlays(this))
                        "observationStatus" -> result.success(AssistantUsageMonitorService.status(this))
                        "configureObservation" -> {
                            AssistantUsageMonitorService.configure(this, call.arguments as? Map<*, *> ?: emptyMap<String, Any?>())
                            result.success(AssistantUsageMonitorService.status(this))
                        }
                        "usageLogDirectory" -> result.success(AssistantUsageMonitorService.usageDirectory(this))
                        "supervisionApps" -> result.success(UsagePackages.launchable(this))
                        "clearUsageLogs" -> {
                            AssistantUsageMonitorService.clearUsageLogs(this) { result.success(null) }
                        }
                        "usageSystemAggregate" -> {
                            val start = call.argument<Number>("start")?.toLong()
                            val end = call.argument<Number>("end")?.toLong()
                            if (start == null || end == null) {
                                result.error("invalid_range", "缺少日期范围", null)
                            } else {
                                result.success(UsageSystemAggregate.query(this, start, end))
                            }
                        }
                        "requestUsageAccess" -> {
                            startActivity(Intent(this, AssistantUsageAccessActivity::class.java))
                            result.success(null)
                        }
                        "availableDiskSpace" -> {
                            val rawPath = call.argument<String>("path")
                            val target = if (rawPath.isNullOrBlank()) filesDir else File(rawPath)
                            val probe = generateSequence(target) { it.parentFile }.firstOrNull { it.exists() } ?: filesDir
                            val bytes = android.os.StatFs(probe.absolutePath).availableBytes
                            result.success(bytes)
                        }
                        "saveBackup" -> {
                            check(pendingBackupResult == null) { "已有备份保存窗口" }
                            val source = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                            check(source.path.startsWith(cacheDir.canonicalPath + File.separator) && source.isFile) { "备份缓存文件无效" }
                            pendingBackupFile = source
                            pendingBackupResult = result
                            try {
                                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "application/zip"
                                    putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                                }, SAVE_BACKUP_REQUEST_CODE)
                            } catch (error: Exception) {
                                pendingBackupFile = null
                                pendingBackupResult = null
                                throw error
                            }
                        }
                        "saveFile" -> {
                            check(pendingBackupResult == null) { "已有文件保存窗口" }
                            val source = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                            check(source.path.startsWith(cacheDir.canonicalPath + File.separator) && source.isFile) { "导出缓存文件无效" }
                            val mimeType = call.argument<String>("mimeType")?.takeIf { it.isNotBlank() }
                                ?: "application/octet-stream"
                            pendingBackupFile = source
                            pendingBackupResult = result
                            try {
                                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = mimeType
                                    putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                                }, SAVE_BACKUP_REQUEST_CODE)
                            } catch (error: Exception) {
                                pendingBackupFile = null
                                pendingBackupResult = null
                                throw error
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("device_operation_failed", error.message, null)
                }
            }
        fileSelectorChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FILE_SELECTOR_CHANNEL,
        )
        fileSelectorChannel?.setMethodCallHandler(::handleFileSelectorCall)
        DevelopmentWebViewHost.register(flutterEngine, this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        pendingWebFileCallback?.onReceiveValue(null)
        pendingWebFileCallback = null
        DevelopmentWebViewHost.detach(this)
        deviceChannel?.setMethodCallHandler(null)
        deviceChannel = null
        AssistantWorkspaceHost.restoreDeviceChannel()
        fileSelectorChannel?.setMethodCallHandler(null)
        fileSelectorChannel = null
        assistantOverlayChannel?.setMethodCallHandler(null)
        assistantOverlayChannel = null
        PlannedAlarm.detachPrimary()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val launcherEntry = intent.action == Intent.ACTION_MAIN &&
            intent.categories?.contains(Intent.CATEGORY_LAUNCHER) == true
        if (launcherEntry) {
            pendingExternalLaunch = false
            deviceChannel?.invokeMethod("launcherOpened", null)
        } else {
            pendingExternalLaunch = true
            deviceChannel?.invokeMethod("externalEntryOpened", null)
        }
        pendingAssistantSession = intent.getStringExtra(EXTRA_ASSISTANT_SESSION)
        pendingAssistantRequest = intent.getStringExtra(AssistantRequestNotifications.REQUEST)
        if (pendingAssistantRequest != null) assistantOverlayChannel?.invokeMethod("pendingAssistantRequest", null)
        captureWidgetEntry(intent)
        // 热启动：应用已在运行时也要把同一份路由交给已在监听的外壳。
        if (captureAssistantRoute(intent) != null) {
            assistantOverlayChannel?.invokeMethod("pendingAssistantRoute", null)
        }
        intent.getStringExtra(EXTRA_ASSISTANT_RECORD)?.let { id ->
            pendingAssistantRecord = id
            assistantOverlayChannel?.invokeMethod("pendingRecord", null)
        }
        if (pendingWidgetOpen) assistantOverlayChannel?.invokeMethod("pendingWidgetOpen", null)
        if (intent.getBooleanExtra(EXTRA_OPEN_ASSISTANT, false)) {
            pendingAssistantOpen = true
            assistantOverlayChannel?.invokeMethod("pendingOpen", null)
        }
        intent.getStringExtra(EXTRA_ASSISTANT_MISSION)?.let { id ->
            pendingMission = id
            assistantOverlayChannel?.invokeMethod("pendingMission", null)
        }
    }

    // 主窗口仍可见时（含分屏、临时失焦）由应用内入口承接助手。
    override fun onStart() {
        super.onStart()
        AssistantOverlayService.setMainWindowVisible(true)
    }

    override fun onStop() {
        super.onStop()
        AssistantOverlayService.setMainWindowVisible(false)
    }

    override fun onResume() {
        super.onResume()
        val pending = pendingOverlayResult
        if (pending != null) {
            pendingOverlayResult = null
            if (Settings.canDrawOverlays(this)) {
                pendingOverlayActivation = false
                enableAssistantOverlay(pending)
            } else {
                pending.success(false)
            }
        } else if (pendingOverlayActivation && Settings.canDrawOverlays(this)) {
            pendingOverlayActivation = false
            startAssistantOverlaySilently()
        }
        runCatching { TodayWidgetProvider.updateAll(applicationContext) }
        runCatching { UsageWidgetProvider.updateAll(applicationContext) }
        runCatching { UsageWidgetRefreshJob.request(applicationContext) }
        runCatching { AssistantUsageMonitorService.resumeIfAuthorized(this) }
        if (pendingAssistantOpen) assistantOverlayChannel?.invokeMethod("pendingOpen", null)
        if (pendingMission != null) assistantOverlayChannel?.invokeMethod("pendingMission", null)
        if (pendingAssistantRecord != null) assistantOverlayChannel?.invokeMethod("pendingRecord", null)
        if (pendingWidgetOpen) assistantOverlayChannel?.invokeMethod("pendingWidgetOpen", null)
        if (pendingAssistantRoute != null) assistantOverlayChannel?.invokeMethod("pendingAssistantRoute", null)
        if (overlayEnabled() && Settings.canDrawOverlays(this)) {
            runCatching { sendOverlayAction(AssistantOverlayService.ACTION_SHOW) }
        }
    }

    /**
     * 悬浮语音面板的「打开语音设置」路由：extra 由
     * [AssistantOverlayVoiceActivity.EXTRA_ASSISTANT_ROUTE] 写入，取值
     * [AssistantOverlayVoiceActivity.ROUTE_VOICE_SETTINGS]，两个常量只引用不复制。
     *
     * 路由自己决定落点，所以同一 intent 里的通用「打开助手」标志不再单独排队，
     * 否则会先打开会话再叠一层设置页。extra 读到就立即移除，值只在内存暂存一次，
     * 等 Flutter 调用 `consumeAssistantRoute` 取走；重复启动因此不会重复打开。
     */
    private fun captureAssistantRoute(intent: Intent?): String? {
        val target = intent ?: return null
        val route = target.getStringExtra(AssistantOverlayVoiceActivity.EXTRA_ASSISTANT_ROUTE)
        target.removeExtra(AssistantOverlayVoiceActivity.EXTRA_ASSISTANT_ROUTE)
        // 只接受契约登记的已知路由；未知值不打扰 Flutter 界面。
        if (route != AssistantOverlayVoiceActivity.ROUTE_VOICE_SETTINGS) return null
        pendingAssistantRoute = route
        pendingAssistantOpen = false
        target.removeExtra(EXTRA_OPEN_ASSISTANT)
        return route
    }

    private fun captureWidgetEntry(intent: Intent?) {
        val action = intent?.action
        if (action != TodayWidgetProvider.OPEN_ACTION &&
            action != UsageWidgetProvider.OPEN_ACTION
        ) {
            return
        }
        pendingWidgetOpen = true
        pendingUsageOpen = action == UsageWidgetProvider.OPEN_ACTION
        pendingWidgetMission = if (pendingUsageOpen) {
            null
        } else {
            intent.getStringExtra(TodayWidgetProvider.MISSION_ID)
        }
        intent.action = null
    }

    private fun installUpdate(file: File, build: Long): Boolean {
        val directory = File(cacheDir, "missionbook-updates").canonicalFile
        require(file.canonicalFile.parentFile == directory && file.extension == "apk")
        val archive = requireNotNull(packageManager.getPackageArchiveInfo(file.path, 0))
        val version = if (Build.VERSION.SDK_INT >= 28) archive.longVersionCode else archive.versionCode.toLong()
        require(archive.packageName == packageName && version == build)
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
            return false
        }
        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.updates", file)
        startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
        return true
    }

    private fun toggleAssistantOverlay(result: MethodChannel.Result) {
        if (overlayEnabled()) {
            pendingOverlayActivation = false
            getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
                .edit().putBoolean(AssistantOverlayService.ENABLED_KEY, false).apply()
            stopService(Intent(this, AssistantOverlayService::class.java))
            result.success(false)
            return
        }
        requestAssistantOverlay(result)
    }

    private fun requestAssistantOverlay(result: MethodChannel.Result) {
        if (Settings.canDrawOverlays(this)) {
            pendingOverlayActivation = false
            enableAssistantOverlay(result)
            return
        }
        pendingOverlayResult?.success(false)
        pendingOverlayResult = result
        pendingOverlayActivation = true
        try {
            startActivityForResult(
                overlaySettingsIntent(),
                OVERLAY_PERMISSION_REQUEST_CODE,
            )
        } catch (error: Exception) {
            pendingOverlayResult = null
            pendingOverlayActivation = false
            result.error("overlay_settings_failed", error.message, null)
        }
    }

    private fun openOverlaySettings() {
        startActivityWithFallback(overlaySettingsIntent())
    }

    private fun overlaySettingsIntent() = Intent(
        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
        Uri.parse("package:$packageName"),
    )

    private fun appDetailsIntent() = Intent(
        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
        Uri.parse("package:$packageName"),
    )

    private fun startActivityWithFallback(intent: Intent) {
        try {
            startActivity(intent)
        } catch (_: Exception) {
            startActivity(appDetailsIntent())
        }
    }

    private fun startAssistantOverlaySilently() {
        getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
            .edit().putBoolean(AssistantOverlayService.ENABLED_KEY, true).apply()
        runCatching {
            val intent = Intent(this, AssistantOverlayService::class.java)
                .setAction(AssistantOverlayService.ACTION_SHOW)
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
        }.onFailure {
            getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
                .edit().putBoolean(AssistantOverlayService.ENABLED_KEY, false).apply()
        }
    }

    private fun enableAssistantOverlay(result: MethodChannel.Result) {
        getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
            .edit().putBoolean(AssistantOverlayService.ENABLED_KEY, true).apply()
        try {
            val intent = Intent(this, AssistantOverlayService::class.java)
                .setAction(AssistantOverlayService.ACTION_SHOW)
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
            result.success(true)
        } catch (error: Exception) {
            getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
                .edit().putBoolean(AssistantOverlayService.ENABLED_KEY, false).apply()
            result.error("overlay_start_failed", error.message, null)
        }
    }

    private fun overlayEnabled(): Boolean =
        getSharedPreferences(AssistantOverlayService.PREFS, MODE_PRIVATE)
            .getBoolean(AssistantOverlayService.ENABLED_KEY, false)

    private fun sendOverlayAction(action: String) {
        val intent = Intent(this, AssistantOverlayService::class.java).setAction(action)
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
    }

    internal fun openWebFileChooser(
        callback: ValueCallback<Array<Uri>>,
        params: WebChromeClient.FileChooserParams?,
    ) {
        // Android WebView 要求每次 onShowFileChooser 都必须最终回调 onReceiveValue，
        // 否则后续点击上传文件按钮会静默失效。
        pendingWebFileCallback?.onReceiveValue(null)
        pendingWebFileCallback = callback
        val multiple = params?.mode == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE
        val acceptTypes = params?.acceptTypes
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?.distinct()
            ?: emptyList()
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            type = if (acceptTypes.size == 1 && acceptTypes.first().contains('/')) {
                acceptTypes.first()
            } else {
                "*/*"
            }
            val mimeFilters = acceptTypes.filter { it.contains('/') }
            if (mimeFilters.size > 1) {
                putExtra(Intent.EXTRA_MIME_TYPES, mimeFilters.toTypedArray())
            }
        }
        try {
            startActivityForResult(intent, WEB_FILE_CHOOSER_REQUEST_CODE)
        } catch (_: Exception) {
            pendingWebFileCallback = null
            callback.onReceiveValue(null)
        }
    }

    internal fun saveWebDownload(
        sourceFile: File,
        displayName: String,
        mimeType: String,
    ) {
        pendingWebDownloadFile?.delete()
        pendingWebDownloadFile = sourceFile
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, displayName)
        }
        try {
            startActivityForResult(intent, SAVE_WEB_DOWNLOAD_REQUEST_CODE)
        } catch (_: Exception) {
            pendingWebDownloadFile = null
            sourceFile.delete()
        }
    }

    private fun handleFileSelectorCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "releaseSelectedFile") {
            val rawPath = call.arguments as? String
            fileCopyExecutor.execute {
                try {
                    if (!rawPath.isNullOrBlank()) {
                        val root = fileSelectorCacheRoot().canonicalFile
                        val target = File(rawPath).canonicalFile
                        if (target.path.startsWith(root.path + File.separator)) {
                            val parent = target.parentFile
                            target.delete()
                            if (parent != null && parent != root && parent.list().isNullOrEmpty()) {
                                parent.delete()
                            }
                        }
                    }
                    runOnUiThread { result.success(null) }
                } catch (_: Exception) {
                    runOnUiThread { result.success(null) }
                }
            }
            return
        }
        if (call.method != "openFile") {
            result.notImplemented()
            return
        }
        if (pendingFileResult != null) {
            result.error("selection_in_progress", "已有文件选择窗口正在打开。", null)
            return
        }

        val mimeTypes = extractMimeTypes(call)
        pendingFileLimit = when {
            mimeTypes.isEmpty() -> MAX_BACKUP_BYTES
            mimeTypes.contains("application/pdf") -> MAX_BACKUP_BYTES
            mimeTypes.contains("application/zip") -> MAX_BACKUP_BYTES
            mimeTypes.contains("application/json") -> MAX_GOAL_JSON_BYTES
            else -> MAX_ATTACHMENT_BYTES
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, call.argument<Boolean>("multiple") == true)
            type = if (mimeTypes.size == 1) mimeTypes.single() else "*/*"
            if (mimeTypes.size > 1) {
                putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
            }
        }
        pendingFileResult = result
        try {
            startActivityForResult(intent, OPEN_FILE_REQUEST_CODE)
        } catch (error: Exception) {
            pendingFileResult = null
            result.error("open_file_failed", error.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == WEB_FILE_CHOOSER_REQUEST_CODE) {
            val callback = pendingWebFileCallback ?: return
            pendingWebFileCallback = null
            if (resultCode != Activity.RESULT_OK) {
                callback.onReceiveValue(null)
                return
            }
            val uris = data?.clipData?.let { clip ->
                (0 until clip.itemCount).map { clip.getItemAt(it).uri }
            } ?: listOfNotNull(data?.data)
            callback.onReceiveValue(if (uris.isEmpty()) null else uris.toTypedArray())
            return
        }
        if (requestCode == SAVE_WEB_DOWNLOAD_REQUEST_CODE) {
            val source = pendingWebDownloadFile
            pendingWebDownloadFile = null
            if (resultCode != Activity.RESULT_OK || data?.data == null || source == null) {
                source?.delete()
                return
            }
            val uri = data.data!!
            fileCopyExecutor.execute {
                val savedName = runCatching {
                    source.inputStream().use { input ->
                        requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { output ->
                            input.copyTo(output)
                        }
                    }
                    queryDisplayName(uri) ?: "文件"
                }.getOrNull()
                source.delete()
                runOnUiThread {
                    val toast = if (savedName != null) "已保存：$savedName" else "保存失败"
                    Toast.makeText(this, toast, Toast.LENGTH_SHORT).show()
                }
            }
            return
        }
        if (requestCode == OVERLAY_PERMISSION_REQUEST_CODE) {
            val result = pendingOverlayResult ?: return
            pendingOverlayResult = null
            if (Settings.canDrawOverlays(this)) {
                pendingOverlayActivation = false
                enableAssistantOverlay(result)
            } else {
                // 保留 pendingOverlayActivation：若 singleTask 导致结果提前回调，onResume 会再次收敛。
                result.success(false)
            }
            return
        }
        if (requestCode == SAVE_BACKUP_REQUEST_CODE) {
            val result = pendingBackupResult ?: return
            val source = pendingBackupFile
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                pendingBackupResult = null
                pendingBackupFile = null
                result.success(null)
                return
            }
            val uri = data.data!!
            fileCopyExecutor.execute {
                try {
                    requireNotNull(source).inputStream().use { input ->
                        requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { output ->
                            input.copyTo(output)
                        }
                    }
                    val name = queryDisplayName(uri) ?: uri.toString()
                    runOnUiThread {
                        pendingBackupResult = null
                        pendingBackupFile = null
                        val location = when (uri.authority) {
                            "com.android.providers.downloads.documents" -> "下载"
                            "com.android.externalstorage.documents" -> {
                                val documentId = android.provider.DocumentsContract.getDocumentId(uri)
                                documentId.substringAfter(':', "").substringBeforeLast('/', "")
                            }
                            else -> ""
                        }
                        result.success(if (location.isBlank()) "已保存：$name" else "已保存到 $location\n$name")
                    }
                } catch (error: Exception) {
                    // 本次系统选择器刚创建的目标，失败时尽量回收不完整文件。
                    try { android.provider.DocumentsContract.deleteDocument(contentResolver, uri) } catch (_: Exception) { }
                    runOnUiThread {
                        pendingBackupResult = null
                        pendingBackupFile = null
                        result.error("backup_save_failed", error.message, null)
                    }
                }
            }
            return
        }
        if (requestCode != OPEN_FILE_REQUEST_CODE) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }

        val result = pendingFileResult ?: return
        if (resultCode != Activity.RESULT_OK) {
            pendingFileResult = null
            result.success(null)
            return
        }
        val uris = data?.clipData?.let { clip ->
            (0 until clip.itemCount).map { clip.getItemAt(it).uri }
        } ?: listOfNotNull(data?.data)
        if (uris.isEmpty()) {
            pendingFileResult = null
            result.error("empty_selection", "系统没有返回可读取的文件。", null)
            return
        }
        fileCopyExecutor.execute {
            try {
                check(uris.size <= 12) { "一次最多选择 12 个文件" }
                val selectedPaths = mutableListOf<String>()
                try {
                    fileSelectorCacheRoot().deleteRecursively()
                    for (uri in uris) selectedPaths.add(copySelectionToCache(uri, pendingFileLimit).absolutePath)
                } catch (error: Exception) {
                    selectedPaths.forEach { File(it).delete() }
                    throw error
                }
                runOnUiThread {
                    pendingFileResult = null
                    result.success(selectedPaths)
                }
            } catch (error: Exception) {
                runOnUiThread {
                    pendingFileResult = null
                    result.error("copy_selection_failed", error.message, null)
                }
            }
        }
    }

    private fun copySelectionToCache(uri: Uri, maxBytes: Long): File {
        val rawName = queryDisplayName(uri) ?: "attachment"
        // ContentProvider 的文件名属于不可信输入：去掉路径片段与控制字符。
        val safeName = rawName
            .replace('\\', '/')
            .substringAfterLast('/')
            .replace(Regex("[\\u0000-\\u001F\\u007F]"), "_")
            .take(180)
            .ifBlank { "attachment" }
        val root = fileSelectorCacheRoot()
        val targetDirectory = File(root, UUID.randomUUID().toString())
        check(targetDirectory.mkdirs() || targetDirectory.isDirectory) {
            "无法创建文件选择缓存目录。"
        }
        val target = File(targetDirectory, safeName)
        try {
            contentResolver.openInputStream(uri).use { input ->
                checkNotNull(input) { "无法读取所选文件。" }
                target.outputStream().use { output ->
                    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                    var totalBytes = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        totalBytes += count
                        check(totalBytes <= maxBytes) {
                            when {
                                maxBytes >= MAX_BACKUP_BYTES -> "选中的文件不能超过 4 GiB。"
                                maxBytes >= MAX_GOAL_JSON_BYTES -> "目标 JSON 不能超过 32 MiB。"
                                else -> "选中的文件不能超过 ${maxBytes / (1024L * 1024L)} MiB。"
                            }
                        }
                        output.write(buffer, 0, count)
                    }
                }
            }
        } catch (error: Exception) {
            target.delete()
            throw error
        }
        return target
    }

    private fun queryDisplayName(uri: Uri): String? {
        return contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (!cursor.moveToFirst()) return@use null
            val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (index < 0) null else cursor.getString(index)
        }
    }

    private fun extractMimeTypes(call: MethodCall): List<String> {
        val groups = call.argument<List<*>>("acceptedTypeGroups") ?: return emptyList()
        return groups.flatMap { group ->
            val map = group as? Map<*, *> ?: return@flatMap emptyList()
            val values = map["mimeTypes"] as? List<*> ?: return@flatMap emptyList()
            values.filterIsInstance<String>()
        }.distinct()
    }

    private fun assistantCaptureRoot(): File = File(cacheDir, ASSISTANT_CAPTURE_DIR)

    private fun deleteStaleAssistantCaptures() {
        val files = assistantCaptureRoot().listFiles() ?: return
        val cutoff = System.currentTimeMillis() - STALE_ASSISTANT_CAPTURE_MILLIS
        for (file in files) {
            if (file.lastModified() >= cutoff) continue
            if (file.isDirectory) file.deleteRecursively() else file.delete()
        }
    }

    private fun fileSelectorCacheRoot(): File =
        File(cacheDir, "mission_book_file_selector")

    override fun onDestroy() {
        pendingWebFileCallback?.onReceiveValue(null)
        pendingWebFileCallback = null
        pendingWebDownloadFile?.delete()
        pendingWebDownloadFile = null
        // Activity 销毁后不再有 Flutter 引擎接收结果；中断排队任务并释放线程。
        developmentRuntimeExecutor.shutdownNow()
        fileCopyExecutor.shutdown()
        super.onDestroy()
        AssistantWorkspaceHost.release(workspaceLease)
    }

    companion object {
        // 所有悬浮入口共用同一个主 Activity；由 singleTask 接收 onNewIntent。
        fun assistantHostIntent(context: Context): Intent =
            Intent(context, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT,
                )
            }

        fun assistantIntent(context: Context, missionId: String? = null, sessionId: String? = null, recordId: String? = null): Intent =
            Intent(context, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT,
                )
                when {
                    missionId != null -> putExtra(EXTRA_ASSISTANT_MISSION, missionId)
                    recordId != null -> putExtra(EXTRA_ASSISTANT_RECORD, recordId)
                    else -> putExtra(EXTRA_OPEN_ASSISTANT, true)
                }
                if (sessionId != null) putExtra(EXTRA_ASSISTANT_SESSION, sessionId)
            }

        const val MAX_ATTACHMENT_BYTES = 20L * 1024L * 1024L
        const val MAX_BACKUP_BYTES = 4L * 1024L * 1024L * 1024L
        const val MAX_GOAL_JSON_BYTES = 32L * 1024L * 1024L
        const val FILE_SELECTOR_CHANNEL = "plugins.flutter.io/file_selector"
        const val OPEN_FILE_REQUEST_CODE = 43021
        const val SAVE_BACKUP_REQUEST_CODE = 43022
        const val OVERLAY_PERMISSION_REQUEST_CODE = 43023
        const val WEB_FILE_CHOOSER_REQUEST_CODE = 43024
        const val SAVE_WEB_DOWNLOAD_REQUEST_CODE = 43025
        const val ASSISTANT_OVERLAY_CHANNEL = "mission_book/assistant_overlay"
        const val EXTRA_OPEN_ASSISTANT = "assistant_overlay_open"
        private const val EXTRA_ASSISTANT_MISSION = "assistant_mission_id"
        private const val EXTRA_ASSISTANT_SESSION = "assistant_session_id"
        private const val EXTRA_ASSISTANT_RECORD = "assistant_record_ticket"
        const val ASSISTANT_CAPTURE_DIR = "assistant_capture"
        const val MAX_ASSISTANT_CAPTURE_BYTES = 4L * 1024L * 1024L
        private const val STALE_ASSISTANT_CAPTURE_MILLIS = 60L * 60L * 1000L
        private const val TAG = "MainActivity"
    }
}
