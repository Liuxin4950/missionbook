# 助手与总结架构

> Flutter 客户端的目标督促与规划助手：组装上下文、驱动模型与工具、提交会话，并维护长期记忆与执行总结。

## 目录

| 文档 | 内容 |
|---|---|
| [上下文与工具预算.md](上下文与工具预算.md) | 上下文组装来源与裁剪、token/工具预算、模型目录与超限降级 |
| [执行工具与会话提交.md](执行工具与会话提交.md) | 工具注册与准备-执行-结果链路、会话生命周期、提交持久化与失败恢复 |
| [主动规划与表达策略.md](主动规划与表达策略.md) | 主动编排/规划器触发条件、规划范围、表达风格与用户画像 |
| [长期记忆.md](长期记忆.md) | 五层记忆的写入、检索、淘汰、存储表与总结关系 |

## 模块职责

- **负责**：助手对话主流程（上下文组装 → 模型请求 → 工具执行 → 会话提交 → 记忆/总结）、主动规划与提醒编排、长期记忆的存取与注入、开发模式（DSH）会话与工作台、助手设置与模型目录、统一待处理请求的汇总与工具权限决策。
- **不负责**：任务/目标/记录的领域规则与事务持久（属 `mission`/`goal`/`record` 服务）、模型协议编解码与 Agent 主循环、会话日志的 SQLite 细节（属 `data/` 层）。
- **边界**：应用层（`application/assistant`）装配 `agent_core` 的 `AgentRuntime`/`AgentSession`，所有业务写入统一调用 `MissionService`/`GoalService`/`RecordService`，不由模型直接改库；记忆与总结分别走 `MemoryRepository` 与 `AnalysisService`；`agent_core` 与 `dsh_client` 两本地内核包详见[智能体内核](../智能体内核/README.md)。
- **涉及端**：Flutter 移动端/桌面端，另含 Windows 悬浮小窗；后端为本地 SQLite（Drift）。

## 文件地图

### 交互领域契约（`lib/domain/`）

| 文件 | 职责 |
|---|---|
| [interaction_entities.dart](../../../missionbook-flutter/lib/domain/entities/interaction_entities.dart) | 类型化问题、选项、回答、来源、提案引用及结果状态 |
| [interaction_rules.dart](../../../missionbook-flutter/lib/domain/rules/interaction_rules.dart) | 助手输出解析、问题版本、答案信封、输入校验及主动待办投影 |
| [pending_request.dart](../../../missionbook-flutter/lib/domain/entities/pending_request.dart) | 统一待处理请求领域模型：公共头部、类型化内容（问题/操作审批/主动待办/DSH 审批/DSH 提问/能力/恢复）、动作规格、快照投影与稳定摘要 |

### 应用层 — 助手核心（`lib/application/assistant/`）

| 文件 | 职责 |
|---|---|
| [assistant_controller.dart](../../../missionbook-flutter/lib/application/assistant/assistant_controller.dart) | 主控制器：持有状态与生命周期，委派会话/配置/操作/模型网关四个子职责 |
| [assistant_interactions.dart](../../../missionbook-flutter/lib/application/assistant/assistant_interactions.dart) | 普通聊天与主动待办共用的结构化交互解析、恢复、版本校验和提交 |
| [assistant_sessions.dart](../../../missionbook-flutter/lib/application/assistant/assistant_sessions.dart) | 会话打开/发送/分支、上下文注入、记忆刷新、提交入口 |
| [assistant_configuration.dart](../../../missionbook-flutter/lib/application/assistant/assistant_configuration.dart) | 服务与模型目录保存/删除、凭据轮换、运行时重建 |
| [assistant_model_gateway.dart](../../../missionbook-flutter/lib/application/assistant/assistant_model_gateway.dart) | 独立分析/摘要/连接测试请求与输入预算检查 |
| [assistant_operations.dart](../../../missionbook-flutter/lib/application/assistant/assistant_operations.dart) | 工具授权、提案编辑/确认/取消、未知结果核对 |
| [assistant_permission.dart](../../../missionbook-flutter/lib/application/assistant/assistant_permission.dart) | 统一工具权限决策函数：权限模式 + 规划策略/授权 + 入口 → allow/confirm/requireInformation/missingCapability/reject |
| [pending_request_service.dart](../../../missionbook-flutter/lib/application/assistant/pending_request_service.dart) | 待处理请求汇总服务：来源适配器合并/去重、版本门禁、单飞提交、状态投影与持久快照对账 |
| [assistant_pending_adapters.dart](../../../missionbook-flutter/lib/application/assistant/assistant_pending_adapters.dart) | 聊天问题、工具操作、主动待办三类来源适配器 |
| [development_pending_adapters.dart](../../../missionbook-flutter/lib/application/assistant/development_pending_adapters.dart) | DSH 审批/提问来源适配器与可区分提交结果映射 |
| [assistant_ports.dart](../../../missionbook-flutter/lib/application/assistant/assistant_ports.dart) | 端口契约（会话/主动待办/统一读取）与主提示词 `buildAssistantSystemPrompt` |
| [assistant_settings.dart](../../../missionbook-flutter/lib/application/assistant/assistant_settings.dart) | 工具权限、规划策略与授权、生成期间消息模式 `PlanningMessageMode`、角色/风格/画像 `AssistantPersona`、执行循环与压缩策略 `AssistantExecutionPolicy`、语音输入 `AssistantSpeechSettings`、通话行为 `AssistantCallSettings`（判停档位/插话/口语提示/免提/语速）、设置存取接口 |
| [planning_queue.dart](../../../missionbook-flutter/lib/application/assistant/planning_queue.dart) | 规划模式双队列：轮中引导（steering）与后续排队（支持 `afterGoal` / `afterTurn` 时机切换、编辑、排序与转引导） |
| [planning_goal.dart](../../../missionbook-flutter/lib/application/assistant/planning_goal.dart) | 规划对话持续目标（独立于个人 `Goal` 实体）：跨轮自动推进、真实文件与字数核验（`verifyPlanningGoal`）、自动返工与重启后未武装保护 |
| [planning_html_preview.dart](../../../missionbook-flutter/lib/application/assistant/planning_html_preview.dart) / [本地预览服务](../../../missionbook-flutter/lib/data/assistant/local_html_preview_server_io.dart) | 规划资料库 HTML 沙箱预览：随机 loopback 令牌路由、CSP 响应头、安全交互/纯静态/源码三模式切换 |
| [planning_schedule.dart](../../../missionbook-flutter/lib/application/assistant/planning_schedule.dart) / [持久化](../../../missionbook-flutter/lib/data/assistant/device_state_planning_schedule_store.dart) | 规划模式定时任务（`after`/`at`/`every`/`daily`/`weekly`）：单定时器合并调度、停机错过合并投递、最近 50 条记录与 `planningSchedule` 工具 |
| [assistant_provider_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_provider_catalog.dart) | `ProviderConfig`/`ProviderModel`/`ProviderCatalog`/`ModelSelection` 与配置编译 |
| [assistant_model_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_model_catalog.dart) | 从自定义服务拉取模型编号列表 |
| [assistant_recent_conversations.dart](../../../missionbook-flutter/lib/application/assistant/assistant_recent_conversations.dart) | 「接续近期会话」摘要的采集、生成与失效清理 |
| [assistant_media.dart](../../../missionbook-flutter/lib/application/assistant/assistant_media.dart) | 会话附件选择、压缩与头像缩略图 |
| [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) | 语音转写，只产出文字交给控制器 |
| [assistant_voice_call.dart](../../../missionbook-flutter/lib/application/assistant/assistant_voice_call.dart) | 通话状态、分段识别与分句播报：按设置判停/插话/免提/语速；首条消息附口语提示，接管时附打断说明，附词与停令不发送；插话停止播报且不停止规划任务 |
| [assistant_call_words.dart](../../../missionbook-flutter/lib/application/assistant/assistant_call_words.dart) | 播报期间插话归类：附词/停令/接管，用于避免把「嗯」「好的」「停」当作新消息发送 |
| [assistant_reply_voice_projector.dart](../../../missionbook-flutter/lib/application/assistant/assistant_reply_voice_projector.dart) | 将当前会话的流式回复和已完成消息去重后投影为可朗读文本 |
| [assistant_supervision.dart](../../../missionbook-flutter/lib/application/assistant/assistant_supervision.dart) | 按前台使用与当前排期决定是否开口提醒（不写业务） |
| [proactive_orchestrator.dart](../../../missionbook-flutter/lib/application/assistant/proactive_orchestrator.dart) | 主动待办入箱、串行消费、退避重试、孤儿/过期清理 |
| [proactive_planner.dart](../../../missionbook-flutter/lib/application/assistant/proactive_planner.dart) | 只读事实驱动的 headless 建议/草案生成与严格 JSON 校验 |
| [user_planning_profile.dart](../../../missionbook-flutter/lib/application/assistant/user_planning_profile.dart) | 近 14 天执行容量画像 + 记忆上下文聚合（纯读） |

### 应用层 — 工具与规划（`lib/application/assistant/`）

| 文件 | 职责 |
|---|---|
| [assistant_tools.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tools.dart) | `AssistantTools` 装配器：准备/校验/执行/恢复四类职责与动态 `isWriteTool(name, input)` 入口 |
| [assistant_tool_router.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_router.dart) | 统一资源工具路由：将 9 个 REST 风格资源工具（`goal`/`mission`/`record`/`memory`/`library`/`persona`/`web`/`usage`/`skill`）的 `method`+`scope` 映射到内部规范动作并兼容历史旧名 |
| [assistant_tool_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_catalog.dart) | 统一资源工具的名称、Schema、`readOnlyWhen` 与处理函数注册 |
| [assistant_tool_preparation.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_preparation.dart) | 参数校验、原任务快照、计划预览与 END basis 早期检查 |
| [assistant_tool_execution.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_execution.dart) | 业务写入调用、幂等回执读取与 `recoverOutcome` |
| [assistant_tool_queries.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_queries.dart) | 只读查询工具实现与结果摘要 |
| [assistant_tool_result.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_result.dart) | 结果格式化（时刻白名单转本地时区、`bounded()` 截断） |
| [context_tools.dart](../../../missionbook-flutter/lib/application/assistant/context_tools.dart) | 记录/记忆/分析/联网/用量等扩展工具及其写保护 |
| [assistant_schedule.dart](../../../missionbook-flutter/lib/application/assistant/assistant_schedule.dart) | 计划 Schema、校验、草案→任务提案转换、冲突预览 |
| [assistant_planning_scope.dart](../../../missionbook-flutter/lib/application/assistant/assistant_planning_scope.dart) | 规划范围（目标/节点/模式/日期窗口）计算 |
| [assistant_goal_outline.dart](../../../missionbook-flutter/lib/application/assistant/assistant_goal_outline.dart) | 目标大纲到原子导入请求的转换 |

### 应用层 — 开发模式（DSH，`lib/application/assistant/development_*`）

| 文件 | 职责 |
|---|---|
| [development_mode_controller.dart](../../../missionbook-flutter/lib/application/assistant/development_mode_controller.dart) | 页面与诊断共用 runtimeStatus。发送、命令、目标和审批按连接、会话编号与订阅代次隔离回包 |
| [development_mode_controller_model_sync.dart](../../../missionbook-flutter/lib/application/assistant/development_mode_controller_model_sync.dart) / [development_model_sync.dart](../../../missionbook-flutter/lib/application/assistant/development_model_sync.dart) | 设置、聊天和 DSH 共用 ProviderCatalog.choices，按服务分组同步可选模型 |
| [development_runtime.dart](../../../missionbook-flutter/lib/application/assistant/development_runtime.dart) | Android Linux 与桌面原生后端抽象 |
| [native_development_runtime.dart](../../../missionbook-flutter/lib/data/assistant/native_development_runtime.dart) | Windows/Linux 共用 DSH 进程托管。并发启动共享结果，停止使旧启动失效并回收迟到进程；控制器销毁时释放，关闭设置页不停止 |
| [development_session_features.dart](../../../missionbook-flutter/lib/application/assistant/development_session_features.dart) / [development_workbench.dart](../../../missionbook-flutter/lib/application/assistant/development_workbench.dart) | `/` 指令、技能来源与工作台快照 |
| [development_compatibility.dart](../../../missionbook-flutter/lib/application/assistant/development_compatibility.dart) | DSH 版本兼容判定与降级 |

### 记忆与总结应用层（`lib/application/memory/`、`lib/application/analysis/`）

| 文件 | 职责 |
|---|---|
| [memory_service.dart](../../../missionbook-flutter/lib/application/memory/memory_service.dart) | `MemoryUsageRecorder` 注入计数、抽取开关接口 |
| [memory_context.dart](../../../missionbook-flutter/lib/application/memory/memory_context.dart) | `MemoryContextAssembler` 五层记忆按 token 预算装配注入块 |
| [analysis_service.dart](../../../missionbook-flutter/lib/application/analysis/analysis_service.dart) | 分层自动总结队列：任务/目标/记忆抽取/反思考 |
| [analysis_preferences.dart](../../../missionbook-flutter/lib/application/analysis/analysis_preferences.dart) | 自动总结层级偏好 |

### 数据层（`lib/data/`）

| 文件 | 职责 |
|---|---|
| [drift_session_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_session_store.dart) | `AssistantConversationStore` 实现：会话索引、记录追加、摘要缓存 |
| [drift_unified_reader.dart](../../../missionbook-flutter/lib/data/assistant/drift_unified_reader.dart) / [drift_assistant_reader.dart](../../../missionbook-flutter/lib/data/assistant/drift_assistant_reader.dart) | `UnifiedReader` 实现（目标/任务/日程/记录读取） |
| [drift_proactive_inbox_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_proactive_inbox_store.dart) | `ProactiveInboxStore` 实现 |
| [drift_pending_request_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_pending_request_store.dart) | `PendingRequestStore` 实现：复用 `AppSettings` 键 `pending_requests_v1` 保存头部快照，全量替换、最多 100 条 |
| [assistant_settings_store.dart](../../../missionbook-flutter/lib/data/assistant/assistant_settings_store.dart) | 设置、目录与凭据的安全存储 |
| [drift_memory_repository.dart](../../../missionbook-flutter/lib/data/repositories/drift_memory_repository.dart) | `MemoryRepository` 唯一写入入口与打分检索 |
| [drift_memory_settings_store.dart](../../../missionbook-flutter/lib/data/memory/drift_memory_settings_store.dart) | 记忆抽取开关存取 |
| [memory_tables.dart](../../../missionbook-flutter/lib/data/local/tables/memory_tables.dart) / [assistant_tables.dart](../../../missionbook-flutter/lib/data/local/tables/assistant_tables.dart) | 记忆表、会话表、操作回执表、主动待办表定义 |
| [drift_analysis_store.dart](../../../missionbook-flutter/lib/data/analysis/drift_analysis_store.dart) | 分析任务队列与结果持久化 |

### 表现层（`lib/presentation/assistant/`）

| 目录 | 职责 |
|---|---|
| [chat/](../../../missionbook-flutter/lib/presentation/assistant/chat/assistant_page.dart) | 主聊天页、输入区、上下文面板、消息气泡、开发模式视图、资料库交付卡与聊天内安全 HTML 预览 |
| [entry/](../../../missionbook-flutter/lib/presentation/assistant/entry/assistant_launcher.dart) | 助手入口与统一右栏路由 `AssistantScope` |
| [operations/](../../../missionbook-flutter/lib/presentation/assistant/operations/assistant_operation_card.dart) | 工具操作卡、计划卡、大纲编辑器、提案编辑与结构化结果摘要 |
| [settings/](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_settings_page.dart) | 助手设置、模型/服务编辑（统一展示与能力控件 [assistant_model_presentation.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_model_presentation.dart)）、规划策略与限时授权、语音输入、语音通话（[assistant_call_settings_page.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_call_settings_page.dart)）、主动提醒、开发模式设置 |
| [shared/](../../../missionbook-flutter/lib/presentation/assistant/shared/assistant_turn_content.dart) | Markdown/代码块/图表/流程图/公式/思考、聚合工具执行记录、资料库交付卡与结构化交互卡片 |
| [planning_html_preview_page.dart](../../../missionbook-flutter/lib/presentation/assistant/chat/planning_html_preview_page.dart) | 共用的全屏与聊天内 HTML 沙箱预览、静态/交互/源码切换及平台回退 |
| [assistant_interaction_card.dart](../../../missionbook-flutter/lib/presentation/assistant/shared/assistant_interaction_card.dart) | 普通与主动问题共用的选项、日期时间、时长与自由输入控件 |
| [shared/pending_request_center.dart](../../../missionbook-flutter/lib/presentation/assistant/shared/pending_request_center.dart) | 待处理请求角标 `PendingRequestBadge`、摘要条 `PendingRequestStrip`、列表 `PendingRequestSheet` 与动作分发 |
| [assistant_planning_settings.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_planning_settings.dart) | 建议/协作/自主管理策略及范围、到期日、每日负荷、禁止时段授权管理 |
| [desktop/](../../../missionbook-flutter/lib/presentation/assistant/desktop/windows_assistant_overlay.dart) | Windows 悬浮小窗聊天 |
| [workbench/](../../../missionbook-flutter/lib/presentation/assistant/workbench/development_workbench_page.dart) | 开发工作台（插件开关与当前会话技能） |

## 数据流概览

```text
用户输入
  → 会话上下文替换（宿主时间/引用/规划窗口 → 引用任务方案 → 记忆块 → 首轮近期摘要）
  → AgentRuntime 发起模型请求（systemPrompt + 历史 + 工具定义）
  → 模型返回文本 / 工具调用
     → 工具：prepare（快照/校验/预览）→ 按权限确认 → execute（业务服务 + 幂等回执）→ 结果 bounded()
     → 结果写回会话记录（message_added / tool_execution_started / turn_ended）
  → 会话提交：SessionState 暂存分支校验 → DriftSessionStore.append → 公布新状态
  → 记忆/总结：MemoryContextAssembler 注入；AnalysisService 分层总结 + 抽取记忆
  → UI 快照刷新（transcript / 操作卡 / 会话列表）
```
聊天与悬浮助手共用 `AssistantController.sendDraft`。控制器按会话保存文字和不可变附件列表，发送失败且消息未出现在会话记录时恢复草稿，已有新输入时将原稿排队。页面管理焦点、光标和语音状态。聊天页面与桌面浮窗都从跟随状态和未读输出推导跳转按钮。

悬浮通话的转写结果使用 `AssistantController.sendVoiceMessage` 独立提交，保留当前草稿与附件，并沿用规划会话的排队、引导和工具权限规则。通话设置（`AssistantCallSettings`，持久化在 `assistant_call_settings`）在开始通话时读取并在通话中随保存同步：判停档位决定静音多久算说完，插话开关决定播报期间是否打断，口语提示仅随首条语音消息发送，免提与朗读语速下发原生音频层，识别方式沿用「语音输入」的离线模型或转写服务。

`AssistantVoiceCall` 同时维护麦克风阶段、独立的助手运行标志、免提/静音状态和本轮通话消息投影。每条识别结果和助手语音回复都有稳定编号、角色和流式完成状态；工作区桥只传递投影，不从原生端推断或拼接历史。播报期间插话先停止朗读，转写结果按 `assistant_call_words.dart` 归类：附词/停令不作为消息发送，接管才提交并附上被打断前完整播完的片段说明。Android 通话小窗分开展示阶段/处理提示、错误与左右角色消息，标题与角色名跟随助手人格，消息区支持折叠和滚动；对话记录只保留在当前通话对象中，开始新通话时重置。通话结束事件（通知栏挂断、划掉任务）由原生回流挂断并释放资源，续接中的通知栏静音同步到通话状态。

助手设置、语音与模型管理共用加载器。设置读取成功才创建表单，服务模型在编辑期间按 profileId 保存初始和当前索引，提交时计算删除集合。

结构化问题附在完整助手消息正文下。常驻提示要求模型在需要用户从少量候选中作答时输出交互块，宿主校验格式并生成问题身份。模型未输出交互块时，宿主仅对单个明确的“你是……吗”身份问题补充“是 / 不是”，不从代码、引用或多个问题推测选项。普通回答写入同一会话消息，问题身份、版本和选项含义随日志恢复；主动待办则以队列记录为准。聊天、Android 悬浮气泡和 Windows 悬浮气泡复用同一请求及动作，按请求身份和版本提交，普通问题只向模型表达选择。其他无法确定选项的问题仍可文本输入。确认排期通过既有提案与事务入口，不能用回答文字提升工具权限。

`mission(post, scope="plan", intent="PLAN")` 在准备和预览阶段不写入任务。模型的工具调用等待用户审查，用户确认后才提交整份计划并返回保存回执。回执的 `phase` 与 `dataChangesCommitted` 表明是否保存，成功后的取消其他提案不会撤销已提交的修改。取消只作用于当前调用，回执使用 `proposal_cancelled` 并允许按新要求重新提案。`EXECUTE` 仍按用户明确委托与当前权限执行。批量 `UPDATE` 可同时修改时间和说明，省略说明表示保留，空字符串表示清空。存在冲突时整批不写入，`issues` 为直接冲突和受整批阻塞的条目分别提供原因。

- **统一人格与技能（角色定位 / 回答风格 / `SKILLS.md`）**：主会话、悬浮入口、自动总结（`AnalysisService`）、执行监督（`AssistantSupervision`）、主动规划（`ProactivePlanner` / `ProactiveOrchestrator`）和开发模式委托（`PlanningDevelopment`）共用 `assistantRoleContext(persona)`。预设角色正文已自包含并融入「角色定位」（`customRole`，上限 3500 字，支持 Markdown），移除独立 `customMode` / `roleMarkdown` 双轨开关；旧版 JSON 读取时自动迁入 `customRole`。`SKILLS.md` 独立非空生效（通过 `AgentSkill.isAvailable` 动态可见）。`persona` 工具直接读/写 `rolePrompt`、`replyStylePrompt`、`skillsMarkdown` 并兼容旧参数名；设置页通过统一子页 `AssistantPersonaTextPage` 编辑三项内容，并提供「生效提示词预览」弹窗。变更保留最多 30 条带来源（`user`/`assistant`/`rollback`）的历史版本，支持五字段行级差异预览与回滚；修改或回滚后自动清理过期 `getAssistantPersona` / `loadSkill` 工具投影，且在宿主轮次未关闭时延迟 `setSystemPrompt`。
- **工具回执与记忆**：计划缺少顶层字段在执行前返回 `missingFields`。记忆更正绑定原清单、条目和版本，缺省分层沿用原值。接入会话先清理旧记忆投影，发送与续接时结合事实版本和查询版本判断是否失效。历史投影 `stale`、查询失败 `error` 与空命中 `ok` 分开表达。
- **大文件读取**：模型用 `library(get, info)` 看元信息，用 `outline` 按 `offset/limit` 读取目录。超出预览时按版本扫描并缓存有界目录。正文回执以实际交付范围为准，优先按 `nextStartLine` 翻页，长行按 `nextStartChar` 续读。同版本同范围短时复用并提示重复，写入后重新定位。
- **个人资料库与通用工作空间（`planning_library.dart` / `planning_library_native.dart` / `planning_library_page.dart`）**：流式导入任意格式文件（最高 4 GiB，仅拒非法路径字符）、稳定 UUID + SHA-256 版本号；按类型自动分类（`pdf` / `image` / `office_docx` / `office_xlsx` / `office_pptx` / `ebook_epub` / `text` 含 UTF-8 探测 / `binary`）。`library(update)` 严格校验 `scope`（`append`/`replace`/`mark`）禁止写入参数误落入书签分支，`appendTextFile` 采用增量字数/行数/大纲更新消除大文件 $O(N^2)$ 重扫。支持 PDF 文字层提取、本地 OCR（Android ML Kit / Windows WinRT 离线 OCR + Tesseract 备选）、XLSX/PPTX/EPUB 原生提取、HTML 文件点击预览（`PlanningHtmlPreviewPage` 复用 `DevelopmentWebSurface` 提供安全交互/纯静态/源码与外部打开）、多模态视觉解读（`inspectPlanningPage`）与开发模式委托（`PlanningDevelopment` / `PlanningExecutionOrchestrator`）；`library` 工具支持 `post/create` 与 `get/list(query)`，UI 支持多选导入、搜索、快捷引用及 Windows 拖放批量导入。页缓存按文档版本与解析版本隔离（`dv_<ver>_v2`），区分 `readPages`、`processedPages` 与 `failedPages`，`processBook` 复用单个 `PdfDocument` 句柄并支持续传/重试失败页。
- **规划稳定性、持续目标、双队列与定时任务**：
  - **可配置执行策略**：[AssistantExecutionSettingsPage](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_execution_settings_page.dart) 提供预设与细项配置单轮步数（默认不限）、整轮时限、重复分级提醒/熔断阈值、持续目标续轮预算、自动压缩触发/目标水位、摘要输出预算、后台分析输出预算与历史工具输出前置裁剪，并同步应用于主会话与桌面小窗。主回复被输出预算截断（`maxTokens`）时保留思考记录并展示失败原因与「继续本轮」入口，不再静默停止。
  - **排队与引导 + 持续目标**：运行中输入区提供「引导 / 排队 / 停止」，有持续目标时排队默认 `afterGoal`（目标验收完成后执行）并可切换为 `afterTurn`；窄屏在输入区上方折叠展示 `PlanningGoalCard` / `PlanningQueueBar`，宽屏（`>=1040px`）自动切为右侧可收起任务栏。[会话恢复](../../../missionbook-flutter/lib/application/assistant/assistant_recovery.dart) 对当前普通会话和已武装的持续目标按原用户输入最多自动续接两次，覆盖看门狗中断、临时模型故障、无正文、截断与步数/时长上限。退避遵循 Retry-After，成功后再推进目标轮次。用户停止、暂停和会话切换取消待恢复任务，冷启动不自动武装持续目标。写入结果未知、持久化失败、拒绝或恢复耗尽时显示阻塞原因。`planningGoal` / `devExecute` / `planningSchedule` 等规划专属路由工具在授权准备与提案编辑中与统一资源工具一致保留 `method`/`scope`/`mode`，避免执行前丢失路由参数。
  - **定时任务与桌面托盘保活**：[PlanningSchedulesPage](../../../missionbook-flutter/lib/presentation/assistant/settings/planning_schedules_page.dart) 统一管理规划定时任务与已连接 DSH 的 `schedule/*` 目录；Windows 端开启 `minimizeToTrayWhenActive` 且存在活动目标/开发委托/启用定时任务时，点窗口关闭经 `DeviceWindowBridge.hideToTray` 隐藏至托盘并发气泡提示，托盘菜单“退出”仍走真正退出。
- **统一上传、拖放与硬件键盘交互（`assistant_composer.dart` / `chat_composer_tools.dart` / `development_mode_view.dart` / `development_question_card.dart`）**：输入区 `+` 菜单与拖放共用智能分流（支持的图片与小 UTF-8 文本直附，其余大文件/PDF/Office/任意格式自动存入资料库并附 `parseLibraryReference` 引用芯片）。`handleComposerHardwareKey` 挂在 `FocusNode.onKeyEvent` 上，统一兼容 Windows 桌面端与 Android/iOS 平板外接物理键盘：`Enter`/`Ctrl+Enter` 发送或确认高亮浮层项、`Shift/Alt+Enter` 换行、`↑↓` 导航 `/` 指令、`@` 引用、`+` 面板与问题卡片选项（含自动滚动与视觉顺序一致）、`→` 进入 `@` 目录、`Tab` 接受、`Esc` 关闭浮层/取消语音/停止生成、问题卡片 `1–9` 快选与 `Ctrl+Enter` 提交、空框 `↑`/`Alt+↑` 召回上条消息、`Ctrl+V`/`Ctrl+Shift+V` 智能剪贴板粘贴（Windows）、页面级 `Ctrl+U`/`Ctrl+L`/`Ctrl+N`/`Ctrl+B`/`Ctrl+/`。
- **四级目标清理与工具权限**：`manageGoal` 支持 `archive`、`restore`、`detach`、`deleteFuture`、`purge`（`app_settings` `goal.archive.<id>`，对 AI 查询返回 `ARCHIVED`），区分执行中/暂停/逾期/今日/未来任务与跨目标共用材料保护。补齐 `manageGoalNode`、`updateRecord`、`deleteRecord`、`rollbackAssistantPersona`。全部注册写工具均纳入 `_knownWriteTools` 并统一遵循询问（`standard`）、自动（`relaxed`）、完全（`full`）三档权限；`createGoalOutline` 返回 `goalNodeId` 与临时 `key`/`parentKey` 映射，`agent_loop` 递归还原顶层与嵌套 JSON 字符串数组，失败计划卡不再展示“0 项任务”。
- **自动总结全层级状态**：`AnalysisPanel` 在 `mission`、`node`、`goal` 统一展示未触发/关闭/排队/不定进度生成中/完成时间/失败重试/缺模型（`blocked`）、过期结果横幅、Markdown 渲染及长文折叠展开；保存模型/凭据经 `onAnalysisResumed` 立即唤醒 `AnalysisService.resumeBlocked()`。

[会话用量面板](../../../missionbook-flutter/lib/presentation/assistant/chat/assistant_context_sheet.dart) 共用弹层、占用环和累计用量。普通助手显示输入估算、输出预留和缺报提示，开发模式显示 DSH 上报的占用与轮次。压缩命令分别遵循各自的运行状态。

开发模式的权限预设切换走 DSH 的 `permissionPresets/set`（`dsh_client` 的 `setPermissionPreset`），直接写会话的 `permission/preset` 与沙箱/审批开关。不要改走 `/permission` 斜杠命令：会话空闲（没有打开的 turn）时它会向模型注入策略变更通知并失败，返回 `current turn no longer accepts steering`——此时策略其实已写入，但 UI 会误报错误。

[AssistantSurface](../../../missionbook-flutter/lib/presentation/assistant/entry/assistant_launcher.dart) 在页面底部固定一条带：宽屏左侧是助手入口与任务快捷操作、右侧是页面操作按钮（`bottomActions`），窄屏操作按钮换到入口上方；正文用 `Expanded` 让出这一条。任务快捷操作只保留「我需要帮助」，页面可通过 `extraQuickActions` 追加（如结束后的复盘），点击一律只把提示词预填进输入框并打开会话，不自动发送。
## 统一待处理请求

统一待处理请求把聊天问题、工具操作审批、主动待办、DSH 审批/提问聚合为同一领域模型与服务。`PendingRequestService` 按 `dedupeKey` 合并同源请求（kind 优先级 `operationApproval > planReview > proactive > question`），对外暴露 `requests`/`summaries`/`pendingCount`；`act` 先按 `id`+`version` 做版本门禁，再按请求 `id` 单飞提交（同一请求的相反动作不能并发）；动作身份由 `actionId`/`optionId` 区分，主动待办的每个选项独立保留并明确回传。持久化仅保存 `pending|submitting|executing` 的头部投影，`attach` 在 `start` 完成快照读取前不写库，重启后对账缺失请求转为 `stale` 恢复项。工具权限由 [assistant_permission.dart](../../../missionbook-flutter/lib/application/assistant/assistant_permission.dart) 的 `decideAssistantToolPermission` 统一裁决，悬浮/通知入口不再无条件确认。悬浮桥、Android 角标与 Windows 小窗、系统通知均只消费 `summaries`。

工具提案动作从 `assistantOperationPendingActions` 生成，合并请求时保留不可用动作，并优先采用同身份的可用动作。冲突计划保留调整入口并显示冲突原因。“查看完整提案”直接打开同一操作卡的审查弹窗，主会话已打开时也可查看和编辑。Windows 自动投递携带请求身份与版本，仅在悬浮球旁展示对应的紧凑气泡；用户主动打开待处理中心时仍可查看全部请求。
