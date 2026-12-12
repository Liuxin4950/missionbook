package chat.liuxin.mission_book

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.BitmapFactory
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.text.TextUtils
import android.text.InputType
import android.text.InputFilter
import android.text.TextWatcher
import android.text.Editable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/** 只呈现 Dart 工作区快照；草稿、回合和确认仍由应用持有。 */
internal class AssistantOverlayPanel(
    context: Context,
    onCapture: () -> Unit,
    onVoice: () -> Unit,
    private val onOpen: () -> Unit,
    private val onMission: (String) -> Unit,
    private val onClose: () -> Unit,
    private val onUsageSettings: () -> Unit,
    private val onRecord: (String) -> Unit,
    private val enableIme: () -> Unit,
    private val noticeOnly: Boolean = false,
) : LinearLayout(context) {
    private val heading = textView("书祺", AssistantNativeTheme.textBody, AssistantNativeTheme.textPrimary).apply {
        setTypeface(null, Typeface.BOLD); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
    }
    private val hint = textView("正在准备助手…", AssistantNativeTheme.textCaption, AssistantNativeTheme.textSecondary)
    private val imageHeading = textView("待发送附件", AssistantNativeTheme.textCaption, AssistantNativeTheme.textSecondary)
    private val images = LinearLayout(context).apply { orientation = HORIZONTAL }
    private val imageStrip = HorizontalScrollView(context).apply {
        isHorizontalScrollBarEnabled = false
        addView(images, LayoutParams(-2, -2))
        visibility = GONE
    }
    private val attachmentArea = LinearLayout(context).apply {
        orientation = VERTICAL
        visibility = GONE
        addView(imageHeading, LayoutParams(-1, -2))
        addView(imageStrip, LayoutParams(-1, -2))
    }
    private val timeline = LinearLayout(context).apply { orientation = VERTICAL }
    private val noticeArea = LinearLayout(context).apply { orientation = VERTICAL; visibility = GONE }
    private val moreArea = LinearLayout(context).apply { visibility = GONE; orientation = VERTICAL }
    private val tools = LinearLayout(context).apply { orientation = HORIZONTAL }
    private val body = LinearLayout(context).apply { orientation = VERTICAL }
    private val scroll = ScrollView(context).apply {
        isFillViewport = false
        addView(body, LayoutParams(-1, -2))
    }
    private val input = EditText(context).apply {
        hint = "问书祺…"
        textSize = AssistantNativeTheme.textMetadata
        minHeight = dp(AssistantNativeTheme.minTouchDp)
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        maxLines = 3
        filters = arrayOf(InputFilter.LengthFilter(16000))
        setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
            dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
        setTextColor(AssistantNativeTheme.textPrimary)
        setHintTextColor(AssistantNativeTheme.textSecondary)
        background = shape(AssistantNativeTheme.surfaceMuted, AssistantNativeTheme.radiusMd)
    }
    private val sendButton = icon(R.drawable.assistant_arrow_up, "发送", AssistantNativeTheme.primarySoft, AssistantNativeTheme.primary) {
        if (running) requestStop() else requestSend()
    }
    private val composer = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        addView(input, LayoutParams(0, -2, 1f))
        addView(sendButton, LayoutParams(dp(AssistantNativeTheme.minTouchDp), dp(AssistantNativeTheme.minTouchDp)).apply {
            marginStart = dp(AssistantNativeTheme.spaceSm)
        })
        setPadding(0, dp(AssistantNativeTheme.spaceXs), 0, 0)
        visibility = GONE
    }
    private var key: String? = null
    private var synced = ""
    private var editing = false
    private var hostWrite = false
    private var sendPending = false
    private var sending = false
    private var stopping = false
    private var busy = false
    private var changingInput = false
    private var attachmentIds = emptyList<String>()
    private var history: List<Map<*, *>> = emptyList()
    private var operations: List<Map<*, *>> = emptyList()
    private var partial = ""
    private var running = false
    var inConversation = false
        private set
    private var heightLimit = Int.MAX_VALUE
    private var previewId: String? = null
    private var snapshotRevision = -1
    private var snapshotGeneration = -1
    private var expectedDraft: String? = null
    private var draftMismatch: (() -> Unit)? = null
    private var pendingVoiceDraft: String? = null
    /** 当前仍在提醒面上的主动提醒身份；截图来源会带上它，恢复时据此保住提醒。 */
    var activeNoticeId: String? = null
        private set
    val showingNoticeOnly: Boolean get() = noticeOnly
    private val back = icon(R.drawable.assistant_back, "返回工具") { showTools() }.apply { visibility = GONE }

    init {
        orientation = VERTICAL
        descendantFocusability = FOCUS_BEFORE_DESCENDANTS
        isFocusableInTouchMode = true
        setPadding(dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceXs),
            dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceMd))
        background = AssistantNativeTheme.surface(
            context,
            AssistantNativeTheme.cardSurface,
            AssistantNativeTheme.radiusLg,
            AssistantNativeTheme.hairline,
            1f,
        )
        elevation = dp(4).toFloat()
        val titleRow = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(back)
            addView(heading, LayoutParams(0, -2, 1f))
            addView(icon(R.drawable.assistant_more, "更多操作") {
                if (moreArea.visibility == VISIBLE) moreArea.visibility = GONE else showMore()
            })
        }
        addView(titleRow, LayoutParams(-1, -2))
        tools.addView(tool(R.drawable.assistant_capture, "截图", onCapture))
        tools.addView(tool(R.drawable.assistant_mic, "语音", onVoice))
        tools.addView(tool(R.drawable.assistant_chat, "文字") { openComposer(true) })
        body.addView(tools)
        body.addView(moreArea)
        body.addView(noticeArea)
        body.addView(timeline)
        body.addView(hint)
        // 待发送附件属于当前草稿，不属于历史消息。放在滚动区外，
        // 长对话滚到末尾后仍然可以预览、移除或发送。
        addView(attachmentArea, LayoutParams(-1, -2))
        addView(scroll, LayoutParams(-1, -2, 1f))
        addView(composer, LayoutParams(-1, -2))
        timeline.visibility = GONE
        sendButton.isEnabled = false
        input.setOnTouchListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_DOWN && !editing) {
                editing = true; enableIme()
                input.post { input.requestFocus(); context.getSystemService(InputMethodManager::class.java).showSoftInput(input, InputMethodManager.SHOW_IMPLICIT) }
            }
            false
        }
        input.setOnEditorActionListener { _, action, _ ->
            if (action == EditorInfo.IME_ACTION_SEND) { requestSend(); true } else false
        }
        input.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable?) {
                if (!changingInput) { updateSend(); syncDraft() }
            }
        })
        if (noticeOnly) {
            // 主动提醒面只承载提醒内容与动作，不重新出现“书祺 + 截图/语音/文字”的矩形工具首页。
            tools.visibility = GONE
            moreArea.visibility = GONE
            back.visibility = GONE
        }
        updateSend()
    }

    fun limitHeight(pixels: Int) {
        if (heightLimit != pixels) { heightLimit = pixels; requestLayout() }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val available = if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED) heightLimit
            else minOf(heightLimit, MeasureSpec.getSize(heightMeasureSpec))
        super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(available, MeasureSpec.AT_MOST))
    }

    private fun showMore() {
        moreArea.removeAllViews()
        moreArea.visibility = VISIBLE

        fun section(value: String) {
            moreArea.addView(
                textView(value, AssistantNativeTheme.textCaption, AssistantNativeTheme.textSecondary).apply {
                    setTypeface(null, Typeface.BOLD)
                    setPadding(0, dp(AssistantNativeTheme.spaceXs), 0, dp(2))
                },
                LayoutParams(-1, -2),
            )
        }

        fun divider() {
            moreArea.addView(
                View(context).apply { setBackgroundColor(AssistantNativeTheme.hairline) },
                LayoutParams(-1, dp(1)).apply {
                    topMargin = dp(AssistantNativeTheme.spaceXs)
                    bottomMargin = dp(AssistantNativeTheme.spaceXs)
                },
            )
        }

        fun option(title: String, icon: Int, danger: Boolean = false, action: () -> Unit) {
            val row = LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(AssistantNativeTheme.minTouchDp)
                isClickable = true
                isFocusable = true
                setPadding(dp(AssistantNativeTheme.spaceLg), 0, dp(AssistantNativeTheme.spaceLg), 0)
                background = touchSurface(AssistantNativeTheme.cardSurface, AssistantNativeTheme.radiusMd)
            }
            row.addView(
                ImageView(context).apply {
                    setImageResource(icon)
                    imageTintList = ColorStateList.valueOf(
                        if (danger) AssistantNativeTheme.error else AssistantNativeTheme.textSecondary,
                    )
                },
                LayoutParams(dp(18), dp(18)),
            )
            row.addView(
                textView(
                    title,
                    AssistantNativeTheme.textBody,
                    if (danger) AssistantNativeTheme.error else AssistantNativeTheme.textPrimary,
                ).apply { setPadding(dp(AssistantNativeTheme.spaceMd), 0, 0, 0) },
                LayoutParams(0, -2, 1f),
            )
            row.addView(
                ImageView(context).apply {
                    setImageResource(R.drawable.assistant_back)
                    rotation = 180f
                    imageTintList = ColorStateList.valueOf(AssistantNativeTheme.textSecondary)
                },
                LayoutParams(dp(14), dp(14)),
            )
            row.setOnClickListener { action() }
            moreArea.addView(row, LayoutParams(-1, -2).apply { topMargin = dp(2) })
        }

        val status = AssistantUsageMonitorService.status(context)
        val enabled = status["enabled"] == true
        val paused = status["paused"] == true
        val granted = status["granted"] == true
        val running = status["running"] == true
        val starting = status["starting"] == true
        val error = status["error"] as? String

        section("会话")
        option("打开完整会话", R.drawable.assistant_chat) { onOpen() }

        divider()
        section("应用感知")
        val card = LinearLayout(context).apply {
            orientation = VERTICAL
            setPadding(
                dp(AssistantNativeTheme.spaceMd),
                dp(AssistantNativeTheme.spaceSm),
                dp(AssistantNativeTheme.spaceMd),
                dp(AssistantNativeTheme.spaceSm),
            )
            background = touchSurface(AssistantNativeTheme.surfaceMuted, AssistantNativeTheme.radiusMd)
        }
        val summary = when {
            !enabled -> "未开启 · 开启后记录前台应用与屏幕时长"
            paused -> "已暂停 · 不会记录新的使用"
            !granted -> "等待系统授权使用情况访问"
            starting -> "正在启动采集服务…"
            !running -> "服务未运行 · 点击重试"
            status["self"] == true -> "正在使用 MissionBook（本应用）"
            status["app"] is String && status["seconds"] is Int -> {
                val seconds = status["seconds"] as Int
                val minutes = seconds / 60
                "当前应用 · ${status["app"]} · 约 $minutes 分钟"
            }
            else -> "正在等待前台应用"
        }
        val statusRow = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        statusRow.addView(
            TextView(context).apply {
                text = "●"
                setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, AssistantNativeTheme.textCaption)
                setTextColor(
                    when {
                        running && enabled && granted && !paused -> AssistantNativeTheme.primary
                        enabled && !paused -> AssistantNativeTheme.warning
                        else -> AssistantNativeTheme.textSecondary
                    },
                )
            },
            LayoutParams(-2, -2),
        )
        statusRow.addView(
            textView(summary, AssistantNativeTheme.textCaption, AssistantNativeTheme.textPrimary).apply {
                setPadding(dp(AssistantNativeTheme.spaceSm), 0, 0, 0)
            },
            LayoutParams(0, -2, 1f),
        )
        card.addView(statusRow, LayoutParams(-1, -2))
        if (error != null) {
            card.addView(
                textView("启动失败：$error", AssistantNativeTheme.textCaption, AssistantNativeTheme.error),
                LayoutParams(-1, -2).apply { topMargin = dp(2) },
            )
        }
        card.addView(
            textView("关闭悬浮球不会停止使用记录", AssistantNativeTheme.textCaption, AssistantNativeTheme.textSecondary),
            LayoutParams(-1, -2).apply { topMargin = dp(2) },
        )
        moreArea.addView(card, LayoutParams(-1, -2).apply { topMargin = dp(2) })

        when {
            !enabled -> option("开启应用感知", R.drawable.assistant_compass) {
                runCatching {
                    AssistantUsageMonitorService.configure(context, mapOf("enabled" to true))
                }.onFailure { showError("无法开启应用感知") }
                if (!granted) onUsageSettings()
                postDelayed({ if (moreArea.visibility == VISIBLE) showMore() }, 800)
            }
            !granted -> option("授权应用使用情况", R.drawable.assistant_compass) { onUsageSettings() }
            paused -> option("恢复应用感知", R.drawable.assistant_compass) {
                runCatching {
                    AssistantUsageMonitorService.configure(context, mapOf("paused" to false))
                }.onFailure { showError("无法恢复应用感知") }
                postDelayed({ if (moreArea.visibility == VISIBLE) showMore() }, 800)
            }
            !running -> option("重试启动采集", R.drawable.assistant_compass) {
                runCatching {
                    AssistantUsageMonitorService.configure(context, mapOf("paused" to false))
                }.onFailure { showError("服务仍未启动：$it") }
                postDelayed({ if (moreArea.visibility == VISIBLE) showMore() }, 800)
            }
            else -> option("暂停应用感知", R.drawable.assistant_compass) {
                runCatching {
                    AssistantUsageMonitorService.configure(context, mapOf("paused" to true))
                }.onFailure { showError("无法暂停应用感知") }
                postDelayed({ if (moreArea.visibility == VISIBLE) showMore() }, 800)
            }
        }
        if (enabled && granted) option("使用情况系统设置", R.drawable.assistant_compass) { onUsageSettings() }

        divider()
        section("系统")
        option("关闭悬浮球", R.drawable.assistant_close, danger = true) { onClose() }
        scroll.scrollTo(0, 0)
    }

    fun refreshUsageStatus() {
        if (moreArea.visibility == VISIBLE) showMore()
    }

    fun load(onLoaded: (() -> Unit)? = null) = AssistantWorkspaceHost.call(
        "watch",
        failure = ::showError,
        success = {
            accept(it)
            onLoaded?.invoke()
        },
    )

    private fun accept(result: Any?) { (result as? Map<*, *>)?.let(::render) }

    fun render(state: Map<*, *>) {
        val target = state["key"] as? String ?: return
        val generation = state["generation"] as? Int ?: return
        val revision = state["revision"] as? Int ?: return
        if (generation == snapshotGeneration && revision <= snapshotRevision) return
        snapshotGeneration = generation; snapshotRevision = revision
        val draft = state["draft"] as? String ?: ""
        if (target != key || (!hostWrite && input.text.toString() == synced && draft != synced)) {
            key = target
            synced = draft
            changeInput(draft)
            sendPending = false
        }
        // 截图/语音恢复只认发起时绑定的草稿；会话已切换时明确报错，不把结果写到其它草稿。
        expectedDraft?.let { wanted ->
            expectedDraft = null
            if (wanted != key) {
                showError("原会话已切换，截图已保存在发起时的草稿")
                draftMismatch?.invoke()
                draftMismatch = null
                if (inConversation) showTools()
            }
        }
        pendingVoiceDraft?.let { wanted ->
            pendingVoiceDraft = null
            if (wanted == key) openComposer(false)
            else showError("语音结果已保存在原草稿，当前会话已切换")
        }
        heading.text = state["name"] as? String ?: "书祺"
        busy = state["busy"] == true
        val error = state["error"] as? String
        applyHint(error)
        hint.text = error ?: if (busy && inConversation && (state["partial"] as? String).isNullOrBlank()) "正在处理…" else ""
        hint.visibility = if (hint.text.isEmpty()) GONE else VISIBLE
        val attachments = maps(state["attachments"]).ifEmpty { maps(state["images"]) }
        val nextIds = attachments.mapNotNull { it["id"] as? String }
        if (nextIds != attachmentIds) {
            attachmentIds = nextIds
            images.removeAllViews()
            attachments.forEach { item ->
                if (item["image"] == true || item["image"] == null) addPhoto(target, item)
                else addFile(target, item)
            }
            imageStrip.visibility = if (nextIds.isEmpty()) GONE else VISIBLE
            attachmentArea.visibility = if (nextIds.isEmpty()) GONE else VISIBLE
            if (previewId != null && previewId !in attachmentIds) { previewId = null; redrawConversation() }
        }
        val messages = maps(state["messages"])
        val pending = maps(state["operations"])
        val body = state["partial"] as? String ?: ""
        val isRunning = state["running"] == true
        if (!isRunning) stopping = false
        if (messages != history || pending != operations || body != partial || running != isRunning) {
            history = messages; operations = pending; partial = body; running = isRunning
            redrawConversation()
        }
        updateSend()
    }

    fun showError(message: String) {
        applyHint(message)
        hint.visibility = VISIBLE
        hint.text = message
    }

    /** 错误状态用错误色与浅错误底；正常提示使用次要文字色，与悬浮主题保持同一套语义。 */
    private fun applyHint(error: String?) {
        hint.setTextColor(if (error == null) AssistantNativeTheme.textSecondary else AssistantNativeTheme.error)
        hint.background = if (error == null) null else shape(AssistantNativeTheme.errorSoft, AssistantNativeTheme.radiusSm)
    }

    fun clearNotice() {
        activeNoticeId = null
        noticeArea.visibility = GONE
        noticeArea.removeAllViews()
    }

    fun notice(value: Map<*, *>, clear: () -> Unit) {
        val id = value["sessionId"] as? String ?: return
        val inboxId = value["inboxId"] as? String
        val task = value["missionId"] as? String
        val message = value["message"] as? String ?: return
        activeNoticeId = id
        fun gone() {
            activeNoticeId = null
            noticeArea.visibility = GONE
            noticeArea.removeAllViews()
            clear()
        }
        noticeArea.removeAllViews()
        if (inboxId != null) {
            val preview = (value["preview"] as? String)?.trim().orEmpty()
            val canApply = value["canApply"] == true
            val autoApplied = value["autoApplied"] == true
            val quickReplies = (value["quickReplies"] as? List<*>)
                ?.filterIsInstance<String>()
                ?.map { it.trim() }
                ?.filter { it.isNotEmpty() }
                ?.take(3)
                ?: emptyList()
            val body = if (preview.isEmpty()) message else "$message\n$preview"
            noticeArea.addView(textView(body, AssistantNativeTheme.textMetadata, AssistantNativeTheme.textPrimary).apply {
                background = shape(AssistantNativeTheme.primarySoft, AssistantNativeTheme.radiusMd)
            }, LayoutParams(-1, -2).apply { bottomMargin = dp(AssistantNativeTheme.spaceXs) })
            if (quickReplies.isNotEmpty() && !autoApplied) {
                quickReplies.forEach { reply ->
                    noticeArea.addView(
                        textView(reply, AssistantNativeTheme.textMetadata, AssistantNativeTheme.primary).apply {
                            minHeight = dp(40)
                            gravity = Gravity.START or Gravity.CENTER_VERTICAL
                            isClickable = true
                            isFocusable = true
                            background = touchSurface(AssistantNativeTheme.surfaceMuted, AssistantNativeTheme.radiusMd)
                            setOnClickListener {
                                AssistantWorkspaceHost.call("replyProactive", mapOf("inboxId" to inboxId, "reply" to reply), ::showError) { snapshot ->
                                    gone(); accept(snapshot); openComposer(true)
                                }
                            }
                        },
                        LayoutParams(-1, -2).apply { bottomMargin = dp(AssistantNativeTheme.spaceXs) },
                    )
                }
            }
            val row = mutableListOf<Pair<String, () -> Unit>>()
            if (canApply) {
                row.add("一键应用" to {
                    AssistantWorkspaceHost.call("applyProactivePlan", mapOf("inboxId" to inboxId), ::showError) { gone() }
                })
            } else if (autoApplied) {
                row.add("撤销调整" to {
                    AssistantWorkspaceHost.call("undoProactivePlan", mapOf("inboxId" to inboxId), ::showError) { gone() }
                })
            }
            row.add((if (canApply) "微调" else "查看") to {
                AssistantWorkspaceHost.call("openProactive", mapOf("inboxId" to inboxId), ::showError) { snapshot ->
                    gone(); accept(snapshot); openComposer(true)
                }
            })
            row.add("忽略" to {
                AssistantWorkspaceHost.call("dismissProactive", mapOf("inboxId" to inboxId), ::showError) { gone() }
            })
            noticeArea.addView(actions(*row.toTypedArray()))
            noticeArea.visibility = VISIBLE
            return
        }
        fun dismiss(later: Boolean) {
            AssistantWorkspaceHost.call("dismissNotice", mapOf("later" to later), ::showError) { gone() }
        }
        noticeArea.addView(textView(message, AssistantNativeTheme.textMetadata, AssistantNativeTheme.textPrimary).apply {
            background = shape(AssistantNativeTheme.primarySoft, AssistantNativeTheme.radiusMd)
        }, LayoutParams(-1, -2).apply { bottomMargin = dp(AssistantNativeTheme.spaceXs) })
        noticeArea.addView(actions("回复" to {
            AssistantWorkspaceHost.call("openNotice", mapOf("sessionId" to id), ::showError) { snapshot ->
                gone(); accept(snapshot); openComposer(true)
            }
        }, "稍后 5 分钟" to { dismiss(true) }, "本次不再" to { dismiss(false) }))
        if (task != null) {
            noticeArea.addView(actions(
                "回到任务" to {
                    AssistantWorkspaceHost.call("returnToTask", emptyMap(), ::showError) { gone(); onMission(task) }
                },
                "我卡住了" to {
                    AssistantWorkspaceHost.call("helpStuck", mapOf("missionId" to task), ::showError) { snapshot ->
                        gone(); accept(snapshot); openComposer(true)
                    }
                },
            ))
        }
        noticeArea.visibility = VISIBLE
    }

    /**
     * 截图来源是已有会话时，等工作区快照确认仍是同一草稿后再进入原会话。
     * [onMismatch] 让服务关闭面板回到主球，而不是把矩形工具首页当失败兜底。
     */
    fun expectDraft(target: String?, onMismatch: (() -> Unit)? = null) {
        expectedDraft = target
        draftMismatch = onMismatch
    }

    /** 语音结果回填：只有当前草稿仍是票据绑定的草稿时才打开输入区。 */
    fun showVoiceDraft(target: String) {
        val current = key
        if (current != null) {
            if (current != target) { showError("语音结果已保存在原草稿，当前会话已切换"); return }
            openComposer(false)
            load()
            return
        }
        pendingVoiceDraft = target
        load()
    }

    fun draftKey(): String? = key

    private fun changeInput(text: String) {
        changingInput = true
        input.setText(text)
        input.setSelection(input.text.length)
        changingInput = false
    }

    private fun syncDraft() {
        val target = key ?: return
        if (hostWrite) return
        val value = input.text.toString()
        if (value == synced) {
            if (sendPending) {
                sendPending = false
                sending = true
                updateSend()
                AssistantWorkspaceHost.call("send", mapOf("key" to target), failure = {
                    sending = false; updateSend(); showError(it)
                }) { sending = false; accept(it); updateSend() }
            }
            return
        }
        hostWrite = true
        AssistantWorkspaceHost.call("draft", mapOf("key" to target, "previous" to synced, "text" to value),
            failure = { hostWrite = false; sendPending = false; updateSend(); showError(it) }) {
            hostWrite = false
            if (key == target) { synced = value; syncDraft() }
        }
    }

    private fun requestSend() {
        if (running || !sendButton.isEnabled) return
        sendPending = true
        updateSend()
        syncDraft()
        hideKeyboard()
    }

    private fun requestStop() {
        val target = key ?: return
        if (!running || stopping) return
        stopping = true
        updateSend()
        AssistantWorkspaceHost.call("stop", mapOf("key" to target), failure = {
            stopping = false
            updateSend()
            showError(it)
        }, success = ::accept)
    }

    private fun updateSend() {
        val label = if (stopping) "正在停止" else if (running) "停止回复" else "发送"
        if (sendButton.contentDescription != label) {
            sendButton.setImageResource(if (running) R.drawable.assistant_stop else R.drawable.assistant_arrow_up)
            sendButton.contentDescription = label
            if (android.os.Build.VERSION.SDK_INT >= 26) sendButton.tooltipText = label
        }
        val enabled = key != null && if (running) !stopping else
            !busy && !sending && !sendPending && (input.text.isNotBlank() || attachmentIds.isNotEmpty())
        sendButton.isEnabled = enabled
        // 禁用状态用语义色而不是只降透明度，按压/焦点由统一水波纹提供。
        sendButton.background = AssistantNativeTheme.clickableSurface(
            context,
            if (enabled) AssistantNativeTheme.primarySoft else AssistantNativeTheme.disabled,
            AssistantNativeTheme.radiusXxl,
        )
        sendButton.imageTintList = ColorStateList.valueOf(
            if (enabled) AssistantNativeTheme.primary else AssistantNativeTheme.onDisabled,
        )
        sendButton.alpha = 1f
    }

    fun openConversation() = openComposer(false)

    private fun openComposer(focus: Boolean) {
        composer.visibility = VISIBLE
        inConversation = true
        // 提醒面进入会话后不再提供“返回工具”，避免把主动提醒面变成矩形工具首页。
        back.visibility = if (noticeOnly) GONE else VISIBLE
        tools.visibility = GONE; moreArea.visibility = GONE
        previewId = null
        redrawConversation()
        if (focus) {
            editing = true
            enableIme()
            input.requestFocus()
            input.post { context.getSystemService(InputMethodManager::class.java).showSoftInput(input, InputMethodManager.SHOW_IMPLICIT) }
        }
    }

    private fun showTools() {
        if (noticeOnly) return
        hideKeyboard(); requestFocus(); editing = false
        inConversation = false; previewId = null
        back.visibility = GONE; composer.visibility = GONE; moreArea.visibility = GONE
        tools.visibility = VISIBLE; timeline.visibility = GONE; timeline.removeAllViews()
        if (busy && hint.currentTextColor != AssistantNativeTheme.error) hint.visibility = GONE
        scroll.scrollTo(0, 0)
    }

    fun hideKeyboard() {
        if (editing) {
            context.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(input.windowToken, 0)
        }
    }

    private fun command(method: String, extra: Map<String, Any?> = emptyMap()) {
        val target = key ?: return
        AssistantWorkspaceHost.call(method, extra + ("key" to target), ::showError, ::accept)
    }

    private fun addPhoto(target: String, photo: Map<*, *>) {
        val id = photo["id"] as? String ?: return
        val name = photo["name"] as? String ?: "图片附件"
        val thumb = icon(R.drawable.assistant_capture, "预览并管理附件 $name", AssistantNativeTheme.primarySoft) { preview(target, id) }
        thumb.setPadding(0, 0, 0, 0); thumb.clipToOutline = true
        images.addView(thumb, LayoutParams(dp(AssistantNativeTheme.minTouchDp), dp(AssistantNativeTheme.minTouchDp)).apply {
            setMargins(0, dp(AssistantNativeTheme.spaceXs), dp(AssistantNativeTheme.spaceXs), 0)
        })
        AssistantWorkspaceHost.call("image", mapOf("key" to target, "image" to id), failure = {}) { payload ->
            if (key != target || id !in attachmentIds) return@call
            val bytes = payload as? ByteArray ?: return@call
            val bitmap = decode(bytes, 84) ?: return@call
            thumb.imageTintList = null
            thumb.scaleType = ImageView.ScaleType.CENTER_CROP
            thumb.setImageBitmap(bitmap)
        }
    }

    private fun preview(target: String, id: String) {
        AssistantWorkspaceHost.call("image", mapOf("key" to target, "image" to id), ::showError) { payload ->
            val bytes = payload as? ByteArray ?: return@call
            if (key != target || id !in attachmentIds || !isAttachedToWindow) return@call
            val image = decode(bytes, 640) ?: return@call
            previewId = id
            timeline.removeAllViews()
            addToTimeline(ImageView(context).apply {
                adjustViewBounds = true
                setImageBitmap(image)
                contentDescription = "截图预览"
            })
            addToTimeline(actions("返回" to { previewId = null; redrawConversation() }, "移除图片" to {
                previewId = null; command("removeImage", mapOf("image" to id)); redrawConversation()
            }))
            addToTimeline(actions("保存为记录" to {
                AssistantWorkspaceHost.call("stageRecord", mapOf("key" to target, "image" to id), ::showError) {
                    (it as? String)?.let(onRecord)
                }
            }))
            timeline.visibility = VISIBLE
        }
    }

    private fun redrawConversation() {
        if (previewId != null) return
        if (!inConversation) { timeline.visibility = GONE; return }
        val priorScroll = scroll.scrollY
        val following = !scroll.canScrollVertically(1)
        timeline.removeAllViews()
        for (message in history) {
            val user = message["user"] == true
            val count = message["images"] as? Int ?: 0
            val body = message["text"] as? String ?: ""
            val content = if (count == 0) body else if (body.isBlank()) "$count 张图片" else body + "\n$count 张图片"
            addMessage(content, user)
        }
        if (running && partial.isNotBlank()) addMessage(partial, false)
        for (operation in operations) {
            val id = operation["id"] as? String ?: continue
            val state = operation["status"]
            if (state !in setOf("waitingConfirmation", "unknown", "succeeded", "failed")) continue
            val label = operation["label"] as? String ?: "操作"
            val detail = (operation["detail"] as? String).orEmpty()
            val preview = (operation["preview"] as? String).orEmpty()
            val status = when (state) { "succeeded" -> if (operation["writes"] == true) "已保存" else "已读取"; "failed" -> "未完成"; "unknown" -> "结果待核对"; else -> "待确认" }
            addToTimeline(textView(listOf("$label · $status", preview, detail).filter(String::isNotBlank).joinToString("\n"), AssistantNativeTheme.textMetadata, AssistantNativeTheme.textPrimary))
            if (state == "waitingConfirmation") {
                val reject = "取消" to { command("reject", mapOf("operation" to id)) }
                if (operation["confirmable"] == true) addToTimeline(actions(reject, "确认" to { command("confirm", mapOf("operation" to id, "version" to operation["version"])) }))
                else addToTimeline(actions(reject, "打开核对" to onOpen))
            } else if (state == "unknown") {
                addToTimeline(actions("核对结果" to { command("checkOutcome", mapOf("operation" to id)) }))
            } else if (state == "succeeded") {
                (operation["missionId"] as? String)?.let { mission ->
                    addToTimeline(actions("查看日程" to { onMission(mission) }))
                }
            }
        }
        timeline.visibility = if (timeline.childCount == 0) GONE else VISIBLE
        scroll.post { scroll.scrollTo(0, if (following && moreArea.visibility != VISIBLE) body.height else priorScroll) }
    }

    private fun addMessage(content: String, user: Boolean) {
        val message = textView(content, AssistantNativeTheme.textMetadata, AssistantNativeTheme.textPrimary).apply {
            setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
                dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
            background = shape(
                if (user) AssistantNativeTheme.primarySoft else AssistantNativeTheme.pageBackground,
                AssistantNativeTheme.radiusMd,
            )
        }
        timeline.addView(message, LayoutParams(-2, -2).apply {
            gravity = if (user) Gravity.END else Gravity.START
            setMargins(
                if (user) dp(AssistantNativeTheme.spaceXl) else 0, dp(AssistantNativeTheme.spaceXs),
                if (user) 0 else dp(AssistantNativeTheme.spaceXl), dp(AssistantNativeTheme.spaceXs),
            )
        })
    }

    private fun addFile(target: String, file: Map<*, *>) {
        val id = file["id"] as? String ?: return
        val name = file["name"] as? String ?: "附件"
        val chip = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            isClickable = true
            isFocusable = true
            contentDescription = "附件 $name，点按移除"
            background = touchSurface(AssistantNativeTheme.primarySoft, AssistantNativeTheme.radiusMd)
            setPadding(dp(AssistantNativeTheme.spaceSm), 0, dp(AssistantNativeTheme.spaceSm), 0)
            setOnClickListener {
                command("removeImage", mapOf("image" to id))
            }
        }
        chip.addView(ImageView(context).apply {
            setImageResource(R.drawable.assistant_attachment)
            imageTintList = ColorStateList.valueOf(AssistantNativeTheme.primary)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(dp(16), dp(16)))
        chip.addView(textView(name, AssistantNativeTheme.textCaption, AssistantNativeTheme.textPrimary).apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.MIDDLE
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(dp(96), -2).apply { marginStart = dp(AssistantNativeTheme.spaceXs) })
        images.addView(chip, LayoutParams(-2, dp(AssistantNativeTheme.minTouchDp)).apply {
            setMargins(0, dp(AssistantNativeTheme.spaceXs), dp(AssistantNativeTheme.spaceXs), 0)
        })
    }

    private fun addToTimeline(view: View, left: Int = 0, right: Int = 0) {
        timeline.addView(view, LayoutParams(-1, -2).apply { setMargins(left, 0, right, dp(AssistantNativeTheme.spaceXs)) })
    }

    private fun actions(vararg items: Pair<String, () -> Unit>) = LinearLayout(context).apply {
        gravity = Gravity.END
        items.forEach { (title, action) ->
            addView(textView(title, AssistantNativeTheme.textMetadata, AssistantNativeTheme.primary).apply {
                minHeight = dp(AssistantNativeTheme.minTouchDp)
                gravity = Gravity.CENTER
                isFocusable = true
                background = RippleDrawable(ColorStateList.valueOf(AssistantNativeTheme.ripple), null, null)
                setOnClickListener { action() }
            }, LayoutParams(0, -2, 1f))
        }
    }

    private fun textView(value: String, size: Float, color: Int) = TextView(context).apply {
        text = value; textSize = size; setTextColor(color)
        setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
            dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
    }

    private fun tool(resource: Int, label: String, action: () -> Unit) = LinearLayout(context).apply {
        orientation = VERTICAL; gravity = Gravity.CENTER
        layoutParams = LayoutParams(0, -2, 1f)
        minimumHeight = dp(AssistantNativeTheme.minTouchDp)
        addView(ImageView(context).apply {
            setImageResource(resource); imageTintList = ColorStateList.valueOf(AssistantNativeTheme.primary)
            setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceSm),
                dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceSm))
            background = shape(AssistantNativeTheme.primarySoft, AssistantNativeTheme.radiusXxl)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(dp(40), dp(40)))
        addView(textView(label, AssistantNativeTheme.textCaption, AssistantNativeTheme.textPrimary).apply {
            gravity = Gravity.CENTER
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        })
        contentDescription = label; isFocusable = true
        background = touchSurface(AssistantNativeTheme.cardSurface, AssistantNativeTheme.radiusSm)
        if (android.os.Build.VERSION.SDK_INT >= 26) tooltipText = label
        setOnClickListener { action() }
    }

    private fun icon(resource: Int, label: String, fill: Int = AssistantNativeTheme.cardSurface, tint: Int = AssistantNativeTheme.primary, action: () -> Unit) = ImageButton(context).apply {
        layoutParams = LayoutParams(dp(AssistantNativeTheme.minTouchDp), dp(AssistantNativeTheme.minTouchDp))
        setPadding(dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceMd),
            dp(AssistantNativeTheme.spaceMd), dp(AssistantNativeTheme.spaceMd))
        setImageResource(resource); imageTintList = ColorStateList.valueOf(tint)
        contentDescription = label
        if (android.os.Build.VERSION.SDK_INT >= 26) tooltipText = label
        background = touchSurface(fill, AssistantNativeTheme.radiusXxl)
        setOnClickListener { action() }
    }

    private fun touchSurface(color: Int, radiusDp: Float): RippleDrawable =
        AssistantNativeTheme.clickableSurface(context, color, radiusDp)

    private fun shape(color: Int, radiusDp: Float): GradientDrawable =
        AssistantNativeTheme.surface(context, color, radiusDp)

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
    private fun maps(value: Any?) = (value as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
    private fun decode(bytes: ByteArray, size: Int) = BitmapFactory.Options().run {
        inJustDecodeBounds = true
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, this)
        inSampleSize = 1
        while (maxOf(outWidth, outHeight) / inSampleSize > size * 2) inSampleSize *= 2
        inJustDecodeBounds = false
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, this)
    }
}
