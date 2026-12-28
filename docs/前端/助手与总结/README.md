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

- **负责**：助手对话主流程（上下文组装 → 模型请求 → 工具执行 → 会话提交 → 记忆/总结）、主动规划与提醒编排、长期记忆存取与注入、开发模式（DSH）会话与工作台、助手设置与模型目录、统一待处理请求汇总与工具权限决策。
- **不负责**：任务/目标/记录的领域规则与事务持久（属 `mission`/`goal`/`record` 服务）、模型协议编解码与 Agent 主循环、会话日志的 SQLite 细节（属 `data/` 层）。
- **边界**：应用层（`application/assistant`）装配 `agent_core` 的 `AgentRuntime`/`AgentSession`；业务写入统一调用 `MissionService`/`GoalService`/`RecordService`，不由模型直接改库；记忆与总结分别走 `MemoryRepository` 与 `AnalysisService`；`agent_core` 与 `dsh_client` 两本地内核包详见[智能体内核](../智能体内核/README.md)。
- **涉及端**：Flutter 移动端/桌面端，另含 Windows 悬浮小窗；后端为本地 SQLite（Drift）。

## 文件地图

### 领域契约（`lib/domain/`）

| 文件 | 职责 |
|---|---|
| [interaction_entities.dart](../../../missionbook-flutter/lib/domain/entities/interaction_entities.dart) / [interaction_rules.dart](../../../missionbook-flutter/lib/domain/rules/interaction_rules.dart) | 类型化问题/选项/回答/来源/提案引用与结果状态；助手输出解析、问题版本、答案信封、输入校验与主动待办投影 |
| [pending_request.dart](../../../missionbook-flutter/lib/domain/entities/pending_request.dart) | 统一待处理请求领域模型：公共头部、类型化内容（问题/操作审批/主动待办/DSH 审批/DSH 提问/能力/恢复）、动作规格、快照投影与稳定摘要 |

### 应用层 — 助手核心（`lib/application/assistant/`）

| 文件 | 职责 |
|---|---|
| [assistant_controller.dart](../../../missionbook-flutter/lib/application/assistant/assistant_controller.dart) | 主控制器：持有状态与生命周期，委派会话/配置/操作/模型网关四个子职责 |
| [assistant_sessions.dart](../../../missionbook-flutter/lib/application/assistant/assistant_sessions.dart) / [assistant_interactions.dart](../../../missionbook-flutter/lib/application/assistant/assistant_interactions.dart) | 会话打开/发送/分支、上下文注入、记忆刷新与提交入口；普通聊天与主动待办共用的结构化交互解析、恢复、版本校验与提交 |
| [assistant_configuration.dart](../../../missionbook-flutter/lib/application/assistant/assistant_configuration.dart) / [assistant_model_gateway.dart](../../../missionbook-flutter/lib/application/assistant/assistant_model_gateway.dart) | 服务与模型目录保存/删除、凭据轮换、运行时重建；独立分析/摘要/连接测试请求与输入预算检查 |
| [assistant_provider_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_provider_catalog.dart) / [assistant_model_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_model_catalog.dart) | `ProviderConfig`/`ProviderModel`/`ProviderCatalog`/`ModelSelection` 与配置编译；从自定义服务拉取模型编号列表 |
| [assistant_operations.dart](../../../missionbook-flutter/lib/application/assistant/assistant_operations.dart) / [assistant_permission.dart](../../../missionbook-flutter/lib/application/assistant/assistant_permission.dart) | 工具授权、提案编辑/确认/取消、未知结果核对；`decideAssistantToolPermission` 统一裁决（权限模式 + 规划策略/授权 + 入口 → allow/confirm/requireInformation/missingCapability/reject） |
| [pending_request_service.dart](../../../missionbook-flutter/lib/application/assistant/pending_request_service.dart) / [assistant_pending_adapters.dart](../../../missionbook-flutter/lib/application/assistant/assistant_pending_adapters.dart) / [development_pending_adapters.dart](../../../missionbook-flutter/lib/application/assistant/development_pending_adapters.dart) | 待处理请求汇总：来源合并/去重、版本门禁、单飞提交、状态投影与持久快照对账；聊天/工具操作/主动待办与 DSH 审批/提问来源适配器 |
| [assistant_ports.dart](../../../missionbook-flutter/lib/application/assistant/assistant_ports.dart) / [assistant_settings.dart](../../../missionbook-flutter/lib/application/assistant/assistant_settings.dart) | 端口契约与主提示词 `buildAssistantSystemPrompt`；工具权限、规划策略与授权、`PlanningMessageMode`、`AssistantPersona`、`AssistantExecutionPolicy`、`AssistantSpeechSettings`、`AssistantCallSettings` 与设置存取接口 |
| [planning_queue.dart](../../../missionbook-flutter/lib/application/assistant/planning_queue.dart) / [planning_goal.dart](../../../missionbook-flutter/lib/application/assistant/planning_goal.dart) / [planning_schedule.dart](../../../missionbook-flutter/lib/application/assistant/planning_schedule.dart) | 双队列（轮中引导 steering 与 afterGoal/afterTurn 排队）；持续目标跨轮推进与 `verifyPlanningGoal` 真实文件/字数核验；定时任务（after/at/every/daily/weekly）单定时器合并调度 |
| [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) / [assistant_voice_call.dart](../../../missionbook-flutter/lib/application/assistant/assistant_voice_call.dart) / [assistant_call_words.dart](../../../missionbook-flutter/lib/application/assistant/assistant_call_words.dart) / [assistant_reply_voice_projector.dart](../../../missionbook-flutter/lib/application/assistant/assistant_reply_voice_projector.dart) | 语音转写与录音会话/超时/watchdog/generation 隔离；通话状态、分段识别与分句播报；播报期间附词/停令/接管归类；流式回复与已完成消息去重投影为可朗读文本 |
| [assistant_tts_settings.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tts_settings.dart) / [assistant_tts_text.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tts_text.dart) / [assistant_tts_engine.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tts_engine.dart) | 多引擎 TTS 与扩展音色配置（系统音色、DeepSeek 语音、小米 MiMo / OpenAI / 硅基流动 / 阿里云百炼预设、OpenAI 兼容与自定义 HTTP）；Markdown 朗读清洗与代理对安全分段；`AssistantTtsSynthesizer`（PCM→WAV 封装、魔数校验、JSON 点路径提取）与 `ConfiguredAssistantVoiceOutput`（自动回退系统语音、草稿试听与代次打断） |
| [assistant_supervision.dart](../../../missionbook-flutter/lib/application/assistant/assistant_supervision.dart) / [proactive_orchestrator.dart](../../../missionbook-flutter/lib/application/assistant/proactive_orchestrator.dart) / [proactive_planner.dart](../../../missionbook-flutter/lib/application/assistant/proactive_planner.dart) / [user_planning_profile.dart](../../../missionbook-flutter/lib/application/assistant/user_planning_profile.dart) | 按前台使用与排期决定是否开口提醒（不写业务）；主动待办入箱、串行消费、退避重试与孤儿/过期清理；只读事实驱动的 headless 建议与严格 JSON 校验；近 14 天执行容量画像 + 记忆聚合（纯读） |
| [assistant_media.dart](../../../missionbook-flutter/lib/application/assistant/assistant_media.dart) / [assistant_recent_conversations.dart](../../../missionbook-flutter/lib/application/assistant/assistant_recent_conversations.dart) / [assistant_recovery.dart](../../../missionbook-flutter/lib/application/assistant/assistant_recovery.dart) | 会话附件选择/压缩/头像缩略图；「接续近期会话」摘要采集、生成与失效清理；中断/临时故障/截断后的自动续接（最多 2 次） |

### 应用层 — 工具与规划（`lib/application/assistant/`）

| 文件 | 职责 |
|---|---|
| [assistant_tools.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tools.dart) / [assistant_tool_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_catalog.dart) / [assistant_tool_factory.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_factory.dart) | `AssistantTools` 装配器：准备/校验/执行/恢复四类职责与动态 `isWriteTool(name, input)`；统一资源工具的名称、Schema、`readOnlyWhen` 与处理函数注册；9 个资源工具的共享构造入口 |
| [assistant_tool_router.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_router.dart) | `assistantToolActionLabel` 统一动作标签，并将 9 个 REST 风格资源工具（`goal`/`mission`/`record`/`memory`/`library`/`persona`/`web`/`usage`/`skill`）的 `method`+`scope` 映射到内部规范动作并兼容历史旧名 |
| [assistant_tool_preparation.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_preparation.dart) / [assistant_tool_execution.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_execution.dart) / [assistant_tool_queries.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_queries.dart) / [assistant_tool_result.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tool_result.dart) | 参数校验、原任务快照、计划预览与 END basis 早期检查；业务写入调用、幂等回执读取与 `recoverOutcome`；只读查询实现与结果摘要；结果格式化（时刻白名单转本地时区、`bounded()` 截断） |
| [context_tools.dart](../../../missionbook-flutter/lib/application/assistant/context_tools.dart) / [assistant_schedule.dart](../../../missionbook-flutter/lib/application/assistant/assistant_schedule.dart) / [assistant_planning_scope.dart](../../../missionbook-flutter/lib/application/assistant/assistant_planning_scope.dart) / [assistant_goal_outline.dart](../../../missionbook-flutter/lib/application/assistant/assistant_goal_outline.dart) | 记录/记忆/分析/联网/用量扩展工具及其写保护；计划 Schema、校验、草案→任务提案转换与冲突预览；规划范围（目标/节点/模式/日期窗口）计算；目标大纲到原子导入请求的转换 |
| [planning_library.dart](../../../missionbook-flutter/lib/application/assistant/planning_library.dart) / [planning_library_native.dart](../../../missionbook-flutter/lib/data/assistant/planning_library_native.dart) / [planning_html_preview.dart](../../../missionbook-flutter/lib/application/assistant/planning_html_preview.dart) | 个人资料库流式导入、稳定 UUID + SHA-256 版本、`createdAt`/`updatedAt` 排序、服务端分类筛选、`renameFile`、UTF-16 解码、XLSX 工作表名/稀疏列与 PPTX 备注提取、Windows OCR `zh-*` 优先与状态缓存；HTML 隔离沙箱预览（独立 WebView2/禁用 cookie 与 JS 桥、10 分钟外开宽限期） |

### 应用层 — 开发模式（DSH，`lib/application/assistant/development_*`）

| 文件 | 职责 |
|---|---|
| [development_mode_controller.dart](../../../missionbook-flutter/lib/application/assistant/development_mode_controller.dart) / [development_model_sync.dart](../../../missionbook-flutter/lib/application/assistant/development_model_sync.dart) | 页面与诊断共用 runtimeStatus，发送/命令/目标/审批按连接、会话编号与订阅代次隔离回包；设置、聊天和 DSH 共用 `ProviderCatalog.choices`，按服务分组同步可选模型 |
| [development_runtime.dart](../../../missionbook-flutter/lib/application/assistant/development_runtime.dart) / [native_development_runtime.dart](../../../missionbook-flutter/lib/data/assistant/native_development_runtime.dart) | Android/Linux 与桌面原生后端抽象；Windows/Linux 共用 DSH 进程托管（并发启动共享结果、停止使旧启动失效、控制器销毁时释放、便携 Node.js 隔离安装） |
| [development_session_features.dart](../../../missionbook-flutter/lib/application/assistant/development_session_features.dart) / [development_workbench.dart](../../../missionbook-flutter/lib/application/assistant/development_workbench.dart) / [development_compatibility.dart](../../../missionbook-flutter/lib/application/assistant/development_compatibility.dart) | `/` 指令、技能来源与工作台快照；DSH 版本兼容判定与降级 |

### 记忆与总结应用层（`lib/application/memory/`、`lib/application/analysis/`）

| 文件 | 职责 |
|---|---|
| [memory_service.dart](../../../missionbook-flutter/lib/application/memory/memory_service.dart) / [memory_context.dart](../../../missionbook-flutter/lib/application/memory/memory_context.dart) | `MemoryUsageRecorder` 注入计数与抽取开关接口；`MemoryContextAssembler` 五层记忆按 token 预算装配注入块 |
| [analysis_service.dart](../../../missionbook-flutter/lib/application/analysis/analysis_service.dart) / [analysis_preferences.dart](../../../missionbook-flutter/lib/application/analysis/analysis_preferences.dart) | 分层自动总结队列（任务/目标/记忆抽取/反思考）与 `automaticScopes` 层级偏好 |

### 数据层（`lib/data/`）

| 文件 | 职责 |
|---|---|
| [drift_session_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_session_store.dart) / [drift_unified_reader.dart](../../../missionbook-flutter/lib/data/assistant/drift_unified_reader.dart) / [drift_assistant_reader.dart](../../../missionbook-flutter/lib/data/assistant/drift_assistant_reader.dart) | `AssistantConversationStore` 实现：会话索引、记录追加、摘要缓存；`UnifiedReader` 实现（目标/任务/日程/记录读取） |
| [drift_proactive_inbox_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_proactive_inbox_store.dart) / [drift_pending_request_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_pending_request_store.dart) | `ProactiveInboxStore` 实现；`PendingRequestStore` 实现：复用 `AppSettings` 键 `pending_requests_v1` 保存头部快照，全量替换、最多 100 条 |
| [assistant_settings_store.dart](../../../missionbook-flutter/lib/data/assistant/assistant_settings_store.dart) / [device_state_planning_schedule_store.dart](../../../missionbook-flutter/lib/data/assistant/device_state_planning_schedule_store.dart) | 设置、目录与凭据的安全存储（含 `assistant_call_settings`、`assistant_tts_settings` 与隔离的 `MISSIONBOOK_TTS_*` 音色凭据）；规划定时任务持久化 |
| [drift_memory_repository.dart](../../../missionbook-flutter/lib/data/repositories/drift_memory_repository.dart) / [drift_memory_settings_store.dart](../../../missionbook-flutter/lib/data/memory/drift_memory_settings_store.dart) | `MemoryRepository` 唯一写入入口与打分检索；记忆抽取开关存取 |
| [memory_tables.dart](../../../missionbook-flutter/lib/data/local/tables/memory_tables.dart) / [assistant_tables.dart](../../../missionbook-flutter/lib/data/local/tables/assistant_tables.dart) / [drift_analysis_store.dart](../../../missionbook-flutter/lib/data/analysis/drift_analysis_store.dart) | 记忆表、会话表、操作回执表、主动待办表定义；分析任务队列与结果持久化 |

### 表现层（`lib/presentation/assistant/`）

| 目录/文件 | 职责 |
|---|---|
| [chat/](../../../missionbook-flutter/lib/presentation/assistant/chat/assistant_page.dart) | 主聊天页、输入区、上下文面板、消息气泡、开发模式视图、资料库交付卡与聊天内安全 HTML 预览（[planning_html_preview_page.dart](../../../missionbook-flutter/lib/presentation/assistant/chat/planning_html_preview_page.dart)） |
| [entry/](../../../missionbook-flutter/lib/presentation/assistant/entry/assistant_launcher.dart) | 助手入口 `AssistantSurface` 底部固定操作带与统一右栏路由 `AssistantScope` |
| [operations/](../../../missionbook-flutter/lib/presentation/assistant/operations/assistant_operation_card.dart) | 工具操作卡、计划卡、大纲编辑器、提案编辑与结构化结果摘要 |
| [settings/](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_settings_page.dart) | 助手设置、模型/服务编辑、规划策略与限时授权（[assistant_planning_settings.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_planning_settings.dart)）、执行策略（[assistant_execution_settings_page.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_execution_settings_page.dart)）、人格文本（[assistant_persona_text_page.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_persona_text_page.dart)）、语音输入、朗读与音色（[assistant_voice_output_settings_page.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_voice_output_settings_page.dart)）、语音通话（[assistant_call_settings_page.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_call_settings_page.dart)）、定时任务（[planning_schedules_page.dart](../../../missionbook-flutter/lib/presentation/assistant/settings/planning_schedules_page.dart)）、主动提醒、开发模式设置 |
| [shared/](../../../missionbook-flutter/lib/presentation/assistant/shared/assistant_turn_content.dart) | Markdown/代码块/图表/流程图/公式/思考、聚合工具执行记录、资料库交付卡、结构化交互卡片（[assistant_interaction_card.dart](../../../missionbook-flutter/lib/presentation/assistant/shared/assistant_interaction_card.dart)）与待处理请求中心（[pending_request_center.dart](../../../missionbook-flutter/lib/presentation/assistant/shared/pending_request_center.dart)） |
| [desktop/](../../../missionbook-flutter/lib/presentation/assistant/desktop/windows_assistant_overlay.dart) / [workbench/](../../../missionbook-flutter/lib/presentation/assistant/workbench/development_workbench_page.dart) | Windows 悬浮小窗聊天；开发工作台（插件开关与当前会话技能） |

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

聊天与悬浮助手共用 `AssistantController.sendDraft`。运行中可用 `messageMode` 仅覆盖本条消息的排队或引导方式，发送后恢复已保存偏好。悬浮通话转写经 `sendVoiceMessage` 独立提交，保留当前草稿与附件并沿用规划会话的排队、引导与工具权限规则。会话生命周期、提交持久化与失败恢复细节见[执行工具与会话提交](执行工具与会话提交.md)；上下文预算与模型目录见[上下文与工具预算](上下文与工具预算.md)。

窄窗标题下方显示当前模式，点击标题区切换。Android 朗读开关在右上角，窄屏设置入口在会话侧栏，麦克风仍用于输入。开发会话按视口构建历史行，复用未变化的分组前缀。流式 Markdown 只复用空行确认的独立普通段落，复杂语法沿用完整解析，改写时重算。

## 统一人格、工具权限与待处理请求

- **统一人格与技能**：主会话、悬浮入口、自动总结（`AnalysisService`）、执行监督（`AssistantSupervision`）、主动规划（`ProactivePlanner`/`ProactiveOrchestrator`）和开发模式委托共用 `assistantRoleContext(persona)`。预设角色正文自包含并融入「角色定位」`customRole`（上限 3500 字），移除独立 `customMode`/`roleMarkdown` 双轨开关，旧版 JSON 读取时自动迁入。`SKILLS.md` 独立非空生效（经 `AgentSkill.isAvailable` 动态可见）；`persona` 工具直接读写 `rolePrompt`/`replyStylePrompt`/`skillsMarkdown` 并兼容旧参数名；变更保留最多 30 条带来源（`user`/`assistant`/`rollback`）的历史版本，支持行级差异预览与回滚，修改或回滚后清理过期工具投影。
- **工具权限与四级目标清理**：全部注册写工具纳入 `_knownWriteTools` 并统一遵循 standard（询问）/relaxed（自动）/full（完全）三档；`manageGoal` 支持 `archive`/`restore`/`detach`/`deleteFuture`/`purge`（`app_settings` 键 `goal.archive.<id>`，对 AI 查询返回 `ARCHIVED`）；`createGoalOutline` 返回 `goalNodeId` 与临时 `key`/`parentKey` 映射，`agent_loop` 递归还原顶层与嵌套 JSON 字符串数组。
- **统一待处理请求**：`PendingRequestService` 按 `dedupeKey` 合并同源请求（kind 优先级 `operationApproval > planReview > proactive > question`），`act` 先按 `id`+`version` 版本门禁、再按请求 `id` 单飞提交；稳定保留实时请求 `createdAt`，持久化采用单飞串行队列 + 不含 `updatedAt` 的快照指纹差异跳过（避免重复写库）；重启后对账缺失请求转为 `stale` 恢复项。`ProactiveOrchestrator` 改为事件驱动 `kick()` + 仅在主会话忙时挂单次退避重试，不再 2 秒空轮询；`outcome_unknown` 操作支持手动核对解锁（`acknowledgeUnknownOutcome`），`devExecute` 复用 `DshTurnRunner` 并接入 `PlanningExecutionPendingAdapter`。
