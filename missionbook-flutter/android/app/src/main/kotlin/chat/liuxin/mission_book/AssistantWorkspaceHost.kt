package chat.liuxin.mission_book

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** 主界面和 Android 助手在一个进程内租用同一个 FlutterEngine。 */
internal object AssistantWorkspaceHost {
    private val handler = Handler(Looper.getMainLooper())
    private val clients = mutableSetOf<Any>()
    private var engine: FlutterEngine? = null
    private var bridge: MethodChannel? = null
    private var lifecycle: MethodChannel? = null
    private var appContext: Context? = null
    private var deviceFallback: MethodChannel? = null
    private var closing = false
    private var latestAttachmentState: Map<*, *>? = null
    var generation: Int? = null
        private set
    var onState: ((Map<*, *>) -> Unit)? = null
    var onAttachmentState: ((Map<*, *>) -> Unit)? = null
        set(value) {
            field = value
            val state = latestAttachmentState
            if (value != null && state != null && state["generation"] == generation) {
                value(state)
            }
        }
    var onReady: (() -> Unit)? = null
    var onUnavailable: (() -> Unit)? = null
    var onError: ((String) -> Unit)? = null
    var onPresentRequest: ((Map<*, *>) -> String)? = null
    var onClearPresentedRequest: (() -> Unit)? = null
    /** 待处理摘要不受 watch（聊天面板是否打开）限制，面板收起时也要能更新角标。 */
    var onPendingSummary: ((Map<*, *>) -> Unit)? = null

    /** 语音录入阶段；悬浮球据此在球旁展示录音/识别进度。 */
    var onVoiceState: ((Map<*, *>) -> Unit)? = null
    var onCallState: ((Map<*, *>) -> Unit)? = null

    fun acquire(context: Context, owner: Any): FlutterEngine {
        val app = context.applicationContext
        appContext = app
        clients.add(owner)
        handler.removeCallbacks(idle)
        engine?.let { return it }
        val created = FlutterEngine(context.applicationContext)
        engine = created
        AssistantVoiceCallAudio.attach(app, created.dartExecutor.binaryMessenger)
        BundledSpeechModel.attach(created, app)
        TodayWidgetChannel.attach(created, app)
        UsageWidgetChannel.attach(created, app)
        lifecycle = MethodChannel(created.dartExecutor.binaryMessenger, "mission_book/workspace_lifecycle")
        bridge = MethodChannel(created.dartExecutor.binaryMessenger, "mission_book/assistant_workspace").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (engine !== created) { result.success(null); return@setMethodCallHandler }
                when (call.method) {
                    "ready" -> if (!closing) {
                        generation = call.arguments as? Int
                        latestAttachmentState = null
                        if (generation != null) {
                            AssistantRequestNotifications.clearLegacy(app)
                            onReady?.invoke()
                        }
                    }
                    "unavailable" -> if (generation == call.arguments) {
                        generation = null
                        latestAttachmentState = null
                        onUnavailable?.invoke()
                    }
                    "state" -> (call.arguments as? Map<*, *>)?.let {
                        if (it["generation"] == generation) onState?.invoke(it)
                    }
                    "attachmentState" -> (call.arguments as? Map<*, *>)?.let {
                        if (it["generation"] == generation) {
                            latestAttachmentState = it
                            onAttachmentState?.invoke(it)
                        }
                    }
                    "presentPendingRequest" -> {
                        val data = call.arguments as? Map<*, *>
                        val request = data?.get("request") as? Map<*, *>
                        val response = if (request != null && data["generation"] == generation)
                            onPresentRequest?.invoke(request) else null
                        result.success(response ?: "unavailable")
                        return@setMethodCallHandler
                    }
                    "clearPresentedRequest" -> if (call.arguments == generation) onClearPresentedRequest?.invoke()
                    "showRequestNotification" -> {
                        result.success(runCatching {
                            AssistantRequestNotifications.show(app, call.arguments as Map<*, *>)
                        }.getOrDefault(false))
                        return@setMethodCallHandler
                    }
                    "cancelRequestNotification" -> (call.arguments as? Map<*, *>)?.let {
                        AssistantRequestNotifications.cancel(app, it)
                    }
                    "pendingSummary" -> (call.arguments as? Map<*, *>)?.let {
                        if (it["generation"] == generation) onPendingSummary?.invoke(it)
                    }
                    "voiceState" -> (call.arguments as? Map<*, *>)?.let {
                        if (it["generation"] == generation) onVoiceState?.invoke(it)
                    }
                    "callState" -> (call.arguments as? Map<*, *>)?.let {
                        if (it["generation"] == generation) onCallState?.invoke(it)
                    }
                    "error" -> if (!closing) (call.arguments as? String)?.let { onError?.invoke(it) }
                    "verifyObservation" -> {
                        val data = call.arguments as? Map<*, *>
                        if (data == null || data["generation"] != generation) result.success(false)
                        else AssistantUsageMonitorService.verify(app, data) { valid ->
                            result.success(valid && data["generation"] == generation)
                        }
                        return@setMethodCallHandler
                    }
                    "resetObservation" -> if (call.arguments == generation) {
                        AssistantUsageMonitorService.configure(app, mapOf("enabled" to false))
                    }
                    else -> { result.notImplemented(); return@setMethodCallHandler }
                }
                result.success(null)
            }
        }
        created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return created
    }

    /**
     * Activity 销毁后 FlutterEngine 仍可能被悬浮服务持有；此时补一个只含感知/
     * 使用记录方法的 device 通道，避免悬浮聊天的 usage_query 因 MissingPlugin 失败。
     * Activity 重建时会用自己的完整 handler 覆盖它。
     */
    fun acquireForNotification(context: Context, owner: Any) {
        val starting = engine == null
        acquire(context, owner)
        if (starting) restoreDeviceChannel()
    }

    fun restoreDeviceChannel() {
        val created = engine ?: return
        val app = appContext ?: return
        val channel = MethodChannel(created.dartExecutor.binaryMessenger, "mission_book/device")
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "observationStatus" -> result.success(AssistantUsageMonitorService.status(app))
                    "configureObservation" -> {
                        AssistantUsageMonitorService.configure(
                            app,
                            call.arguments as? Map<*, *> ?: emptyMap<String, Any?>(),
                        )
                        result.success(AssistantUsageMonitorService.status(app))
                    }
                    "usageLogDirectory" -> result.success(AssistantUsageMonitorService.usageDirectory(app))
                    "supervisionApps" -> result.success(UsagePackages.launchable(app))
                    "clearUsageLogs" -> {
                        AssistantUsageMonitorService.clearUsageLogs(app) { result.success(null) }
                    }
                    "requestUsageAccess" -> {
                        app.startActivity(
                            Intent(app, AssistantUsageAccessActivity::class.java)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("device_operation_failed", error.message, null)
            }
        }
        deviceFallback = channel
    }

    fun release(owner: Any) {
        clients.remove(owner)
        if (clients.isEmpty()) {
            handler.removeCallbacks(idle)
            handler.postDelayed(idle, 900)
        }
    }

    private val idle = Runnable {
        val owner = engine ?: return@Runnable
        if (clients.isNotEmpty() || closing) return@Runnable
        closing = true
        generation = null
        latestAttachmentState = null
        onUnavailable?.invoke()
        lifecycle?.invokeMethod("close", null, object : MethodChannel.Result {
            override fun success(result: Any?) = finishedClose(owner)
            override fun error(code: String, message: String?, details: Any?) = finishedClose(owner)
            override fun notImplemented() = finishedClose(owner)
        })
    }

    private fun finishedClose(owner: FlutterEngine) {
        if (engine !== owner) return
        closing = false
        if (clients.isNotEmpty()) {
            lifecycle?.invokeMethod("open", null)
        } else {
            generation = null
            latestAttachmentState = null
            bridge?.setMethodCallHandler(null)
            bridge = null
            lifecycle = null
            deviceFallback?.setMethodCallHandler(null)
            deviceFallback = null
            appContext = null
            engine = null
            AssistantVoiceCallAudio.detach()
            // 不在 MethodChannel 当前回调栈内销毁引擎。
            handler.post { owner.destroy() }
        }
    }

    fun requestPendingOpen(requestId: String) {
        call(
            "openPendingRequest",
            mapOf("requestId" to requestId),
            success = {
                val app = appContext ?: return@call
                runCatching {
                    app.startActivity(MainActivity.assistantHostIntent(app))
                }.onFailure { error ->
                    onError?.invoke(error.message ?: "无法打开助手审查页面")
                }
            },
        )
    }

    fun call(method: String, data: Map<String, Any?> = emptyMap(),
             failure: (String) -> Unit = { onError?.invoke(it) }, success: (Any?) -> Unit = {}) {
        val channel = bridge
        val revision = generation
        if (channel == null || revision == null || closing) {
            failure("助手正在准备，请稍后重试")
            return
        }
        channel.invokeMethod(method, data + ("generation" to revision), object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (channel === bridge && revision == generation) success(result)
            }
            override fun error(code: String, message: String?, details: Any?) {
                if (channel === bridge && revision == generation) failure(message ?: "助手操作失败")
            }
            override fun notImplemented() = error("missing", "助手尚未准备好", null)
        })
    }
}
