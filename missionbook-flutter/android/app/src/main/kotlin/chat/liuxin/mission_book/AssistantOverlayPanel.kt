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
import android.view.ViewTreeObserver
import android.view.inputmethod.InputMethodManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupWindow
import android.widget.ScrollView
import android.widget.TextView
import io.noties.markwon.Markwon
import io.noties.markwon.ext.tables.TablePlugin

/** 只呈现 Dart 工作区快照；草稿、回合和确认仍由应用持有。 */
internal class AssistantOverlayPanel(
    context: Context,
    onCapture: () -> Unit,
    onVoice: () -> Unit,
    private val onOpen: () -> Unit,
    private val onMission: (String) -> Unit,
    private val onTools: (() -> Unit)?,
    private val onRecord: (String) -> Unit,
    private val enableIme: () -> Unit,
    private val onOpenPendingRequest: (String) -> Unit,
    private val onActPendingRequest: (String, String, String, String?, String?, String?) -> Unit,
    private val onDismissPanel: () -> Unit,
    private val pendingOnly: Boolean = false,
) : LinearLayout(context) {
    private val p = AssistantNativeTheme.palette(context)
    private val heading = textView("书祺", AssistantNativeTheme.textBody, p.textPrimary).apply {
        setTypeface(null, Typeface.BOLD); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
    }
    private val hint = textView("加载中…", AssistantNativeTheme.textCaption, p.textSecondary)
    private val images = LinearLayout(context).apply { orientation = HORIZONTAL }
    private val imageStrip = HorizontalScrollView(context).apply {
        isHorizontalScrollBarEnabled = false
        addView(images, LayoutParams(-2, -2))
        visibility = GONE
    }
    private val clearAttachmentsButton = textView("清空", AssistantNativeTheme.textCaption, p.textSecondary).apply {
        gravity = Gravity.CENTER
        minHeight = dp(32)
        isClickable = true
        isFocusable = true
        contentDescription = "清空所有附件"
        background = touchSurface(p.surfaceMuted, AssistantNativeTheme.radiusMd)
        setOnClickListener {
            previewId = null
            command("clearAttachments")
        }
    }
    private val attachmentArea = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        visibility = GONE
        addView(imageStrip, LayoutParams(0, -2, 1f))
        addView(clearAttachmentsButton, LayoutParams(-2, -2).apply {
            marginStart = dp(AssistantNativeTheme.spaceXs)
        })
    }
    private val timeline = LinearLayout(context).apply { orientation = VERTICAL }
    private val pendingArea = LinearLayout(context).apply { orientation = VERTICAL; visibility = GONE }
    private var moreMenu: PopupWindow? = null
    private val moreButton = icon(R.drawable.assistant_more, "更多操作") { showMore() }
    private val markdown = Markwon.builder(context).usePlugin(TablePlugin.create(context)).build()
    private val body = LinearLayout(context).apply { orientation = VERTICAL }
    private val scroll = ScrollView(context).apply {
        isFillViewport = false
        addView(body, LayoutParams(-1, -2))
    }
    private val input = EditText(context).apply {
        hint = "问书祺…"
        textSize = AssistantNativeTheme.overlayText
        includeFontPadding = false
        minHeight = dp(AssistantNativeTheme.minTouchDp)
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        maxLines = 2
        filters = arrayOf(InputFilter.LengthFilter(16000))
        setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
            dp(AssistantNativeTheme.spaceXs), dp(AssistantNativeTheme.spaceXs))
        setTextColor(p.textPrimary)
        setHintTextColor(p.textSecondary)
        background = null
    }
    private val sendButton = icon(R.drawable.assistant_arrow_up, "发送", p.surfaceMuted, p.textSecondary) {
        if (running && input.text.isBlank()) requestStop() else requestSend()
    }
    private val composerControls = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        addView(input, LayoutParams(0, -2, 1f))
        addView(icon(R.drawable.assistant_mic, "语音输入", action = onVoice))
        addView(sendButton)
    }
    private val composer = LinearLayout(context).apply {
        orientation = VERTICAL
        background = AssistantNativeTheme.composerCardSurface(context)
        setPadding(dp(AssistantNativeTheme.spaceSm), 0, 0, 0)
        addView(composerControls, LayoutParams(-1, -2))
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
    private var deliveries: List<Map<*, *>> = emptyList()
    private var processOperations: List<Map<*, *>> = emptyList()
    private var processExpanded = false
    private var thinking = ""
    private var pendingCount = 0
    private var pendingRequests: List<Map<*, *>> = emptyList()
    private var partial = ""
    private var running = false
    val inConversation get() = !pendingOnly
    private var heightLimit = Int.MAX_VALUE
    private var previewId: String? = null
    private var stickToBottom = true
    private var snapshotRevision = -1
    private var snapshotGeneration = -1
    private var expectedDraft: String? = null
    private var draftMismatch: (() -> Unit)? = null
    private var pendingVoiceDraft: String? = null
    val showingPendingOnly: Boolean get() = pendingOnly
    private val capture = icon(R.drawable.assistant_capture, "截图", action = onCapture).apply { visibility = GONE }
    private val collapse = icon(R.drawable.assistant_close, "收起聊天", action = onDismissPanel).apply { visibility = GONE }
    private val deferPendingButton = textView("稍后", AssistantNativeTheme.textCaption, p.textSecondary).apply {
        gravity = Gravity.CENTER
        minHeight = dp(AssistantNativeTheme.minTouchDp)
        isClickable = true
        isFocusable = true
        contentDescription = "稍后处理待处理请求"
        background = touchSurface(p.surfaceMuted, AssistantNativeTheme.radiusMd)
        setOnClickListener { onDismissPanel() }
        visibility = GONE
    }

    init {
        orientation = VERTICAL
        descendantFocusability = FOCUS_BEFORE_DESCENDANTS
        isFocusableInTouchMode = true
        val inset = dp(AssistantNativeTheme.spaceSm)
        setPadding(inset, 0, inset, inset)
        background = AssistantNativeTheme.surface(
            context,
            p.cardSurface,
            AssistantNativeTheme.radiusLg,
            p.hairline,
            1f,
        )
        elevation = dp(4).toFloat()
        val titleRow = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(heading, LayoutParams(0, -2, 1f))
            addView(deferPendingButton, LayoutParams(-2, -2))
            addView(capture)
            addView(moreButton)
            addView(collapse)
        }
        addView(titleRow, LayoutParams(-1, -2))
        addView(View(context).apply { setBackgroundColor(p.hairline) }, LayoutParams(-1, dp(1)).apply {
            bottomMargin = dp(AssistantNativeTheme.spaceXs)
        })
        body.addView(pendingArea)
        body.addView(timeline)
        body.addView(hint)
        // 待发送附件属于当前草稿，不属于历史消息。放在滚动区外，
        // 长对话滚到末尾后仍然可以预览、移除或发送。
        addView(attachmentArea, LayoutParams(-1, -2))
        addView(scroll, LayoutParams(-1, -2, 1f))
        addView(composer, LayoutParams(-1, -2).apply {
            topMargin = dp(AssistantNativeTheme.spaceXs)
        })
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
        if (pendingOnly) {
            // 待处理气泡沿用同一聊天面板卡片和字体，仅保留请求内容与动作。
            moreButton.visibility = GONE
            deferPendingButton.visibility = VISIBLE
            timeline.visibility = GONE
            composer.visibility = GONE
        } else {
            capture.visibility = VISIBLE
            collapse.visibility = VISIBLE
            composer.visibility = VISIBLE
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

    override fun onDetachedFromWindow() {
        moreMenu?.dismiss()
        super.onDetachedFromWindow()
    }

    // 使用锚点的子窗口，菜单高度不参与聊天窗口测量，也不占用消息滚动区。
    private fun showMore() {
        if (!moreButton.isAttachedToWindow || moreMenu != null) return
        val items = LinearLayout(context).apply {
            orientation = VERTICAL
            val inset = dp(AssistantNativeTheme.spaceXs)
            setPadding(inset, inset, inset, inset)
        }
        val menu = PopupWindow(
            ScrollView(context).apply { addView(items, LayoutParams(-1, -2)) },
            minOf(width, dp(AssistantNativeTheme.overlayMenuWidth)), LayoutParams.WRAP_CONTENT, true,
        ).apply {
            setBackgroundDrawable(AssistantNativeTheme.surface(
                context, p.cardSurface, AssistantNativeTheme.radiusLg,
                p.hairline, 1f,
            ))
            isOutsideTouchable = true
            elevation = dp(AssistantNativeTheme.spaceSm).toFloat()
            setOnDismissListener {
                moreMenu = null
                AssistantNativeTheme.styleOverlayIcon(moreButton, p.cardSurface)
            }
        }
        moreMenu = menu
        AssistantNativeTheme.styleOverlayIcon(moreButton, p.primarySoft)
        populateMenu(items)
        runCatching { menu.showAsDropDown(moreButton, 0, 0, Gravity.END) }.onFailure {
            moreMenu = null
            AssistantNativeTheme.styleOverlayIcon(moreButton, p.cardSurface)
        }
    }

    private fun populateMenu(menuItems: LinearLayout) {
        fun option(title: String, icon: Int, action: () -> Unit) {
            val color = p.textPrimary
            val row = LinearLayout(context).apply {
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(AssistantNativeTheme.minTouchDp)
                val x = dp(AssistantNativeTheme.spaceMd)
                setPadding(x, 0, 0, 0)
                background = touchSurface(p.cardSurface, AssistantNativeTheme.radiusMd)
                setOnClickListener {
                    moreMenu?.dismiss()
                    action()
                }
                isFocusable = true
            }
            val size = dp(AssistantNativeTheme.overlayIcon)
            row.addView(ImageView(context).apply {
                setImageResource(icon)
                imageTintList = ColorStateList.valueOf(color)
            }, LayoutParams(size, size))
            row.addView(textView(title, AssistantNativeTheme.overlayText, color), LayoutParams(0, -2, 1f))
            menuItems.addView(row, LayoutParams(-1, -2))
        }

        if (inConversation && !running && !busy && !sending && !sendPending) {
            option("新会话", R.drawable.assistant_chat) {
                previewId = null
                stickToBottom = true
                command("newSession")
            }
        }
        option("打开完整会话", R.drawable.assistant_open) { onOpen() }

        onTools?.let { option("返回工具", R.drawable.assistant_back, it) }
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
        // 待处理摘要独立于会话 revision：先刷新，避免角标/条目等待下一次会话快照。
        updatePending(state["pendingCount"] as? Int ?: 0, state["pendingRequests"])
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
            }
        }
        pendingVoiceDraft?.let { wanted ->
            pendingVoiceDraft = null
            if (wanted == key) restoreConversation()
            else showError("语音结果已保存在原草稿，当前会话已切换")
        }
        val personaName = (state["name"] as? String)?.takeIf { it.isNotBlank() } ?: "书祺"
        heading.text = if (pendingOnly) "待处理请求" else personaName
        input.hint = "问${personaName}…"
        busy = state["busy"] == true
        val error = state["error"] as? String
        applyHint(error)
        hint.text = error ?: if (busy && inConversation && (state["partial"] as? String).isNullOrBlank()) "思考中…" else ""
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
        val delivered = maps(state["deliveries"])
        val process = maps(state["processOperations"])
        val body = state["partial"] as? String ?: ""
        val thought = (state["thinking"] as? String).orEmpty().trim()
        val isRunning = state["running"] == true
        if (!isRunning) stopping = false
        if (messages != history || pending != operations || delivered != deliveries || process != processOperations ||
            body != partial || running != isRunning || thought != thinking) {
            if (messages.lastOrNull { it["user"] == true }?.get("id") !=
                history.lastOrNull { it["user"] == true }?.get("id")) processExpanded = false
            thinking = thought
            history = messages; operations = pending; deliveries = delivered; processOperations = process; partial = body; running = isRunning
            redrawConversation()
        }
        updateSend()
    }

    /** 桥的独立 pendingSummary 推送（面板打开时）与工作区快照共用同一份待处理渲染。 */
    fun pendingSummary(summary: Map<*, *>) {
        updatePending(summary["pendingCount"] as? Int ?: 0, summary["pendingRequests"])
    }

    private fun updatePending(count: Int, requests: Any?) {
        val list = (requests as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
        if (count == pendingCount && list == pendingRequests) return
        pendingCount = count
        pendingRequests = list
        renderPending()
    }

    private fun renderPending() {
        pendingArea.removeAllViews()
        val currentOperationIds = if (inConversation) {
            operations.mapNotNull { it["id"] as? String }.toSet()
        } else emptySet()
        val visible = AssistantOverlayPendingRules.visibleActionableRequests(
            pendingRequests,
            currentOperationIds,
            pendingOnly,
        )
        if (visible.isEmpty()) { pendingArea.visibility = GONE; return }
        pendingArea.addView(
            textView(
                if (pendingOnly) AssistantOverlayPendingRules.popupTitle(visible)
                else AssistantOverlayPendingRules.title(pendingCount),
                AssistantNativeTheme.textCaption,
                p.primary,
            ).apply { setTypeface(null, Typeface.BOLD) },
            LayoutParams(-1, -2),
        )
        visible.forEach { request -> pendingArea.addView(pendingCard(request), LayoutParams(-1, -2).apply {
            bottomMargin = dp(AssistantNativeTheme.spaceSm)
        }) }
        pendingArea.visibility = VISIBLE
    }

    private fun pendingCard(request: Map<*, *>): View {
        val id = request["id"] as? String ?: return View(context)
        val version = request["version"] as? String ?: ""
        val summary = (request["summary"] as? String).orEmpty().ifBlank { "待处理请求" }
        val status = request["status"] as? String ?: "pending"
        val reason = (request["blockingReason"] as? String).orEmpty()
        val actions = maps(request["actions"])
        return LinearLayout(context).apply {
            orientation = VERTICAL
            setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceSm),
                dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
            background = AssistantNativeTheme.surface(
                context,
                p.cardSurface,
                AssistantNativeTheme.radiusMd,
                p.hairline,
                1f,
            )
            addView(LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(textView(
                    AssistantOverlayPendingRules.kindLabel(request["kind"] as? String),
                    AssistantNativeTheme.textCaption,
                    p.primary,
                ).apply {
                    background = shape(p.primarySoft, AssistantNativeTheme.radiusXxl)
                    maxLines = 1
                }, LayoutParams(-2, -2))
                addView(View(context), LayoutParams(0, 1, 1f))
                addView(textView(
                    AssistantOverlayPendingRules.statusLabel(status),
                    AssistantNativeTheme.textCaption,
                    if (status == "failed") p.error else p.textSecondary,
                ).apply { gravity = Gravity.CENTER_VERTICAL or Gravity.END })
            }, LayoutParams(-1, -2))
            addView(textView(summary, AssistantNativeTheme.textBody, p.textPrimary).apply {
                setTypeface(null, Typeface.BOLD)
            }, LayoutParams(-1, -2))
            if (reason.isNotBlank()) addView(
                textView(reason, AssistantNativeTheme.textCaption, p.textSecondary),
                LayoutParams(-1, -2),
            )
            val supplement = actions.firstOrNull { it["takesText"] == true && it["requiresUi"] != true }
            if (supplement != null) {
                val editor = EditText(context).apply {
                    hint = "补充情况…"
                    background = AssistantNativeTheme.inputSurface(context)
                    textSize = AssistantNativeTheme.textMetadata
                    minHeight = dp(AssistantNativeTheme.minTouchDp)
                    val x = dp(AssistantNativeTheme.spaceMd)
                    val y = dp(AssistantNativeTheme.spaceXs)
                    setPadding(x, y, x, y)
                    setTextColor(p.textPrimary)
                    setHintTextColor(p.textSecondary)
                    maxLines = 3
                    isEnabled = status == "pending" && supplement["enabled"] != false
                    setOnTouchListener { _, event ->
                        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                            enableIme()
                            post {
                                requestFocus()
                                context.getSystemService(InputMethodManager::class.java)
                                    .showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
                            }
                        }
                        false
                    }
                }
                addView(LinearLayout(context).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(editor, LayoutParams(0, -2, 1f))
                    addView(pendingActionButton("发送", "answer", editor.isEnabled) {
                        val text = editor.text.toString().trim()
                        if (text.isEmpty()) editor.error = "请输入补充情况"
                        else onActPendingRequest(id, version, "answer", supplement["actionId"] as? String, null, text)
                    })
                }, LayoutParams(-1, -2))
            }
            val choices = actions.filter { it !== supplement }
            if (choices.isNotEmpty()) {
                addView(AssistantRequestActions(context).apply {
                    choices.forEach { spec ->
                        val action = spec["action"] as? String ?: return@forEach
                        val label = spec["label"] as? String ?: return@forEach
                        val enabled = spec["enabled"] != false && status == "pending"
                        val requiresUi = spec["requiresUi"] == true || spec["takesText"] == true || action == "openReview"
                        val actionId = spec["actionId"] as? String
                        val optionId = spec["optionId"] as? String
                        addView(pendingActionButton(label, action, enabled) {
                            if (requiresUi) onOpenPendingRequest(id)
                            else onActPendingRequest(id, version, action,
                                actionId ?: optionId?.let { "$action:$it" } ?: action, optionId, null)
                        })
                    }
                }, LayoutParams(-1, -2))
            }
        }
    }

    private fun pendingActionButton(label: String, action: String, enabled: Boolean, onClick: () -> Unit) =
        TextView(context).apply {
            text = label
            AssistantNativeTheme.styleAction(this, action, enabled)
            isFocusable = enabled
            contentDescription = label
            setOnClickListener { if (enabled) onClick() }
        }

    fun showError(message: String) {
        applyHint(message)
        hint.visibility = VISIBLE
        hint.text = message
    }

    /** 错误状态用错误色与浅错误底；正常提示使用次要文字色，与悬浮主题保持同一套语义。 */
    private fun applyHint(error: String?) {
        hint.setTextColor(if (error == null) p.textSecondary else p.error)
        hint.background = if (error == null) null else shape(p.errorSoft, AssistantNativeTheme.radiusSm)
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
            restoreConversation()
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
        if (!sendButton.isEnabled) return
        if (running && input.text.isBlank()) return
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
        val hasQueueText = input.text.isNotBlank()
        val label = when {
            running && hasQueueText -> "排队发送"
            stopping -> "正在停止"
            running -> "停止回复"
            else -> "发送"
        }
        val useStopIcon = running && !hasQueueText
        if (sendButton.contentDescription != label) {
            sendButton.setImageResource(if (useStopIcon) R.drawable.assistant_stop else R.drawable.assistant_arrow_up)
            sendButton.contentDescription = label
            if (android.os.Build.VERSION.SDK_INT >= 26) sendButton.tooltipText = label
        }
        val enabled = key != null && when {
            running && hasQueueText -> !sending && !sendPending
            running -> !stopping
            else -> !busy && !sending && !sendPending && (hasQueueText || attachmentIds.isNotEmpty())
        }
        sendButton.isEnabled = enabled
        // 禁用状态与 ChatSendButton 对齐：浅灰底 + 次要文字色，按压/焦点由统一水波纹提供。
        val fill = when {
            useStopIcon -> p.primarySoft
            enabled -> p.primary
            else -> p.surfaceMuted
        }
        AssistantNativeTheme.styleOverlayIcon(sendButton, fill, AssistantNativeTheme.overlaySendDiameter)
        sendButton.imageTintList = ColorStateList.valueOf(when {
            useStopIcon -> p.primary
            enabled -> p.onPrimary
            else -> p.textSecondary
        })
    }

    private fun restoreConversation() {
        moreMenu?.dismiss()
        previewId = null
        stickToBottom = true
        renderPending()
        redrawConversation()
        updateSend()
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
        val thumbSize = dp(AssistantNativeTheme.minTouchDp)
        val container = FrameLayout(context)
        val thumb = icon(R.drawable.assistant_capture, "预览 $name", p.primarySoft) {
            if (previewId == id) {
                previewId = null
                stickToBottom = true
                redrawConversation()
            } else {
                preview(target, id)
            }
        }
        thumb.setPadding(0, 0, 0, 0); thumb.clipToOutline = true
        container.addView(thumb, FrameLayout.LayoutParams(thumbSize, thumbSize))
        val badgeSize = dp(18)
        val remove = TextView(context).apply {
            text = "×"
            textSize = 11f
            gravity = Gravity.CENTER
            includeFontPadding = false
            setTextColor(AssistantNativeTheme.onMedia)
            contentDescription = "移除 $name"
            isClickable = true
            isFocusable = true
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0xB316241D.toInt())
            }
            setOnClickListener {
                if (previewId == id) previewId = null
                command("removeImage", mapOf("image" to id))
            }
        }
        container.addView(
            remove,
            FrameLayout.LayoutParams(badgeSize, badgeSize, Gravity.TOP or Gravity.END).apply {
                topMargin = dp(2)
                marginEnd = dp(2)
            },
        )
        images.addView(container, LayoutParams(thumbSize, thumbSize).apply {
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
            val image = decode(bytes, 960) ?: return@call
            previewId = id
            timeline.removeAllViews()
            // 按当前浮窗可用视口等比缩放，确保长图/竖图完整展示且不挤出面板；点击图片直接退出预览。
            val maxH = (if (heightLimit < Int.MAX_VALUE) heightLimit - dp(156) else dp(240))
                .coerceIn(dp(140), dp(280))
            val maxW = (width - paddingLeft - paddingRight).takeIf { it > dp(80) } ?: dp(280)
            val scale = minOf(
                maxW.toFloat() / image.width.coerceAtLeast(1),
                maxH.toFloat() / image.height.coerceAtLeast(1),
                1f,
            )
            val displayW = (image.width * scale).toInt().coerceAtLeast(dp(48))
            val displayH = (image.height * scale).toInt().coerceAtLeast(dp(48))
            val previewImage = ImageView(context).apply {
                scaleType = ImageView.ScaleType.FIT_CENTER
                adjustViewBounds = true
                setImageBitmap(image)
                isClickable = true
                isFocusable = true
                contentDescription = "截图预览，点按关闭"
                background = shape(p.surfaceMuted, AssistantNativeTheme.radiusMd)
                clipToOutline = true
                setOnClickListener {
                    previewId = null
                    stickToBottom = true
                    redrawConversation()
                }
            }
            timeline.addView(
                previewImage,
                LayoutParams(displayW, displayH).apply {
                    gravity = Gravity.CENTER_HORIZONTAL
                    topMargin = dp(AssistantNativeTheme.spaceXs)
                    bottomMargin = dp(AssistantNativeTheme.spaceXs)
                },
            )
            timeline.visibility = VISIBLE
            scroll.post { scroll.scrollTo(0, 0) }
        }
    }

    private fun scrollToBottom() {
        val applyScroll = {
            if (previewId == null) {
                val targetY = (body.height - scroll.height).coerceAtLeast(0)
                scroll.scrollTo(0, targetY)
            }
        }
        scroll.post(applyScroll)
        val observer = body.viewTreeObserver
        if (observer.isAlive) {
            observer.addOnGlobalLayoutListener(object : ViewTreeObserver.OnGlobalLayoutListener {
                override fun onGlobalLayout() {
                    if (body.viewTreeObserver.isAlive) {
                        body.viewTreeObserver.removeOnGlobalLayoutListener(this)
                    }
                    scroll.post(applyScroll)
                }
            })
        }
    }

    private fun redrawConversation() {
        if (previewId != null) return
        if (!inConversation) { timeline.visibility = GONE; return }
        val priorScroll = scroll.scrollY
        val atBottom = stickToBottom || !scroll.canScrollVertically(1)
        timeline.removeAllViews()
        for (message in history) {
            val user = message["user"] == true
            val count = message["images"] as? Int ?: 0
            val body = message["text"] as? String ?: ""
            val content = if (count == 0) body else if (body.isBlank()) "$count 张图片" else body + "\n$count 张图片"
            addMessage(content, user)
        }
        if (running && partial.isNotBlank()) addMessage(partial, false)
        if (processOperations.isNotEmpty() || thinking.isNotEmpty()) {
            addToTimeline(processSummary(processOperations))
        }
        for (operation in operations) {
            val id = operation["id"] as? String ?: continue
            val pendingRequestId = operation["pendingRequestId"] as? String ?: id
            val state = operation["status"]
            if (!AssistantOverlayProcessSummary.shouldShowOperation(operation)) continue
            val label = operation["label"] as? String ?: "操作"
            val detail = (operation["detail"] as? String).orEmpty()
            val preview = (operation["preview"] as? String).orEmpty()
            val status = when (state) { "succeeded" -> if (operation["writes"] == true) "已保存" else "已读取"; "failed" -> "未完成"; "unknown" -> "结果待核对"; else -> "待确认" }
            addToTimeline(textView(listOf("$label · $status", preview, detail).filter(String::isNotBlank).joinToString("\n"), AssistantNativeTheme.textMetadata, p.textPrimary))
            if (state == "waitingConfirmation") {
                val reject = "取消" to { command("reject", mapOf("operation" to id)) }
                val confirmable = operation["confirmable"] == true
                val reviewRequired = AssistantOverlayPendingRules.reviewRequired(state, operation["reviewRequired"])
                val decisions = mutableListOf(reject)
                if (confirmable) decisions.add("确认" to { command("confirm", mapOf("operation" to id, "version" to operation["version"])) })
                if (reviewRequired) decisions.add("查看完整提案" to { onOpenPendingRequest(pendingRequestId) })
                if (!confirmable && !reviewRequired) decisions.add("打开核对" to onOpen)
                addToTimeline(actions(*decisions.toTypedArray()))
            } else if (state == "unknown") {
                addToTimeline(actions("核对结果" to { command("checkOutcome", mapOf("operation" to id)) }))
            } else if (state == "succeeded") {
                (operation["missionId"] as? String)?.let { mission ->
                    addToTimeline(actions("查看日程" to { onMission(mission) }))
                }
            }
        }
        if (deliveries.isNotEmpty()) {
            for (item in deliveries) {
                val fileName = (item["name"] as? String)?.takeIf { it.isNotBlank() } ?: "已交付文件"
                val card = LinearLayout(context).apply {
                    orientation = HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    isClickable = true
                    isFocusable = true
                    background = touchSurface(p.primarySoft, AssistantNativeTheme.radiusMd)
                    setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
                        dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
                    contentDescription = "打开交付文件 $fileName"
                    setOnClickListener { onOpen() }
                    addView(ImageView(context).apply {
                        setImageResource(R.drawable.assistant_attachment)
                        imageTintList = ColorStateList.valueOf(p.primary)
                        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    }, LayoutParams(dp(16), dp(16)))
                    addView(textView(fileName, AssistantNativeTheme.textMetadata, p.textPrimary).apply {
                        maxLines = 1
                        ellipsize = TextUtils.TruncateAt.MIDDLE
                    }, LayoutParams(0, -2, 1f))
                    addView(textView("打开", AssistantNativeTheme.textCaption, p.primary).apply {
                        setTypeface(null, Typeface.BOLD)
                    })
                }
                addToTimeline(card)
            }
        }
        timeline.visibility = if (timeline.childCount == 0) GONE else VISIBLE
        if (atBottom) {
            stickToBottom = false
            scrollToBottom()
        } else {
            scroll.post { scroll.scrollTo(0, priorScroll) }
        }
    }

    private fun processSummary(items: List<Map<*, *>>): View {
        val secondary = p.textSecondary
        val size = dp(AssistantNativeTheme.overlayStatusIcon)
        val x = dp(AssistantNativeTheme.spaceMd)
        val gap = dp(AssistantNativeTheme.spaceXs)
        fun glyph(resource: Int, tint: Int) = ImageView(context).apply {
            setImageResource(resource)
            imageTintList = ColorStateList.valueOf(tint)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        val summary = LinearLayout(context).apply {
            orientation = VERTICAL
            background = AssistantNativeTheme.surface(
                context, p.pageBackground, AssistantNativeTheme.radiusMd,
                p.hairline, 1f,
            )
        }
        val title = AssistantOverlayProcessSummary.title(running, items.size)
        val arrow = glyph(R.drawable.assistant_back, secondary)
        val header = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(AssistantNativeTheme.minTouchDp)
            setPadding(x, 0, x, 0)
            isFocusable = true
            background = RippleDrawable(ColorStateList.valueOf(p.ripple), null,
                shape(p.cardSurface, AssistantNativeTheme.radiusMd))
            addView(glyph(R.drawable.assistant_process, secondary), LayoutParams(size, size))
            addView(textView(title, AssistantNativeTheme.textMetadata, secondary), LayoutParams(0, -2, 1f))
            addView(arrow, LayoutParams(size, size))
        }
        summary.addView(header, LayoutParams(-1, -2))
        arrow.rotation = if (processExpanded) 90f else -90f
        header.contentDescription = "$title，${if (processExpanded) "收起" else "展开"}执行记录"
        header.setOnClickListener {
            processExpanded = !processExpanded
            redrawConversation()
        }
        if (!processExpanded) return summary
        summary.setPadding(0, 0, 0, gap * 2)
        for (item in items) {
            val (icon, tint) = when (item["status"]) {
                "succeeded" -> R.drawable.assistant_complete to p.primary
                "failed" -> R.drawable.assistant_notice to p.error
                "waitingConfirmation", "unknown" -> R.drawable.assistant_notice to p.warning
                else -> R.drawable.assistant_pending to secondary
            }
            val label = AssistantOverlayProcessSummary.operationLabel(item)
            val row = LinearLayout(context).apply {
                gravity = Gravity.CENTER_VERTICAL
                setPadding(x, 0, x, 0)
                contentDescription = label
                addView(glyph(icon, tint), LayoutParams(size, size))
                val visible = AssistantOverlayProcessSummary.operationLabel(item, compact = true)
                addView(textView(visible, AssistantNativeTheme.textMetadata, p.textPrimary).apply {
                    setPadding(gap, gap / 2, 0, gap / 2)
                }, LayoutParams(0, -2, 1f))
            }
            summary.addView(row, LayoutParams(-1, -2))
        }
        if (thinking.isNotEmpty()) {
            summary.addView(textView(thinking, AssistantNativeTheme.textMetadata, secondary).apply {
                setPadding(x, gap, x, gap)
            }, LayoutParams(-1, -2))
        }
        return summary
    }

    private fun addMessage(content: String, user: Boolean) {
        val message = textView("", AssistantNativeTheme.textBody, p.textPrimary).apply {
            setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceSm),
                dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceSm))
            background = shape(
                if (user) p.primarySoft else p.pageBackground,
                AssistantNativeTheme.radiusMd,
            )
        }
        if (user) message.text = content else markdown.setMarkdown(message, content)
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
            background = touchSurface(p.primarySoft, AssistantNativeTheme.radiusMd)
            setPadding(dp(AssistantNativeTheme.spaceSm), 0, dp(AssistantNativeTheme.spaceSm), 0)
            setOnClickListener {
                command("removeImage", mapOf("image" to id))
            }
        }
        chip.addView(ImageView(context).apply {
            setImageResource(R.drawable.assistant_attachment)
            imageTintList = ColorStateList.valueOf(p.primary)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(dp(16), dp(16)))
        chip.addView(textView(name, AssistantNativeTheme.textCaption, p.textPrimary).apply {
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

    private fun actions(vararg items: Pair<String, () -> Unit>) = AssistantRequestActions(context).apply {
        items.forEach { (title, action) ->
            addView(textView(title, AssistantNativeTheme.textMetadata, p.primary).apply {
                AssistantNativeTheme.styleAction(this, "openReview")
                isFocusable = true
                setOnClickListener { action() }
            })
        }
    }

    private fun textView(value: String, size: Float, color: Int) = TextView(context).apply {
        text = value; textSize = size; setTextColor(color)
        setPadding(dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs),
            dp(AssistantNativeTheme.spaceSm), dp(AssistantNativeTheme.spaceXs))
    }

    private fun icon(resource: Int, label: String, fill: Int = p.cardSurface, tint: Int = p.textSecondary, action: () -> Unit) = ImageButton(context).apply {
        layoutParams = LayoutParams(dp(AssistantNativeTheme.minTouchDp), dp(AssistantNativeTheme.minTouchDp))
        setImageResource(resource); imageTintList = ColorStateList.valueOf(tint)
        contentDescription = label
        if (android.os.Build.VERSION.SDK_INT >= 26) tooltipText = label
        AssistantNativeTheme.styleOverlayIcon(this, fill)
        setOnClickListener { action() }
    }

    private fun touchSurface(color: Int, radiusDp: Float): RippleDrawable =
        AssistantNativeTheme.clickableSurface(context, color, radiusDp)

    private fun shape(color: Int, radiusDp: Float): GradientDrawable =
        AssistantNativeTheme.surface(context, color, radiusDp)

    private fun dp(value: Int) = AssistantNativeTheme.dp(context, value)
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
/**
 * 悬浮待处理展示的纯规则：角标文案、摘要裁剪与“查看完整提案”的显示条件。
 * 不依赖 Android View，供面板、服务角标与 JVM 回归共用。
 */
internal object AssistantOverlayPendingRules {
    fun bubbleActions(request: Map<*, *>): List<Map<*, *>> =
        (request["actions"] as? List<*>)?.filterIsInstance<Map<*, *>>().orEmpty()

    const val MAX_VISIBLE = 8

    fun badgeLabel(count: Int): String? = when {
        count <= 0 -> null
        count > 9 -> "9+"
        else -> count.toString()
    }

    fun title(count: Int): String = "待处理 $count"

    fun popupTitle(requests: List<Map<*, *>>): String = "待处理 ${requests.size} 项"

    fun kindLabel(kind: String?): String = when (kind) {
        "question" -> "待回答"
        "operationApproval" -> "待确认"
        "planReview" -> "待审查计划"
        "proactive" -> "主动建议"
        "dshApproval" -> "开发审批"
        "dshQuestion" -> "开发提问"
        "capability" -> "需要权限"
        "recovery" -> "待恢复"
        else -> "待处理"
    }

    fun statusLabel(status: String): String = when (status) {
        "submitting" -> "正在提交"
        "executing" -> "正在执行"
        "succeeded" -> "已完成"
        "failed" -> "未完成"
        "cancelled" -> "已取消"
        "stale" -> "已更新"
        "unknown" -> "待核对"
        else -> "待处理"
    }

    fun visibleActionableRequests(
        requests: List<Map<*, *>>,
        currentOperationIds: Set<String>,
        includeCurrentOperations: Boolean,
    ): List<Map<*, *>> = requests.filter { request ->
        val status = request["status"] as? String
        val active = status == "pending" || status == "submitting" || status == "executing"
        if (!active) return@filter false
        if (includeCurrentOperations) return@filter true
        val target = request["target"] as? Map<*, *>
        val operationId = target?.get("operationId") as? String
        operationId == null || operationId !in currentOperationIds
    }.take(MAX_VISIBLE)

    fun visibleRequests(requests: List<Map<*, *>>): List<Pair<String, String>> = requests
        .mapNotNull { item ->
            val id = (item["id"] as? String)?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val summary = (item["summary"] as? String)?.trim().orEmpty()
            id to summary.ifEmpty { "待处理请求" }
        }
        .take(MAX_VISIBLE)

    fun reviewRequired(status: Any?, reviewRequired: Any?): Boolean =
        status == "waitingConfirmation" && reviewRequired == true
}
