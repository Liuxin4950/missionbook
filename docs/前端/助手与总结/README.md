# 助手与总结架构

> Flutter 客户端的目标督促与规划助手：组装上下文、驱动模型与工具、提交会话，并维护长期记忆与执行总结。

## 目录

| 文档 | 内容 |
|---|---|
| [产品方向](../../产品方向.md) | 目标确定前后的责任、反向引导、主动监督与计划调整的设计依据 |
| [上下文与工具预算.md](上下文与工具预算.md) | 上下文组装来源与裁剪、token/工具预算、模型目录与超限降级 |
| [执行工具与会话提交.md](执行工具与会话提交.md) | 工具注册与准备-执行-结果链路、会话生命周期、提交持久化与失败恢复 |
| [主动规划与表达策略.md](主动规划与表达策略.md) | 主动编排/规划器、目标级自主检查、单设备归属、结构化回答隔离与用户画像 |
| [长期记忆.md](长期记忆.md) | Markdown 个人/目标笔记与独立可复用技能（`assistant_notes`/`assistant_skills`/`assistant_skill_applications`）的读写、版本、遗忘与同步规则 |

## 模块职责

- 用户持续目标由用户启动与恢复。AI 自建执行计划不自动续轮，也不能覆盖未结束的用户目标或改写其验收标准。
- 会话工具对笔记遗忘沿用写入权限，执行时复核原笔记编号与版本。待处理中心在最后一个请求退出列表后关闭。
- `mission(post, plan)` 在保存前核对声明的技能版本与条目，成功后通过 `skillApplications[]` 返回条目、任务和采纳编号。排期已保存但登记不完整时返回 `skillWarning`，禁止重复排期。
- `usage(get)` 的分组明细统一放在 `items`，亮屏分时数组 `screen_on_by_hour` 每项包含 `hour`、`label`、`seconds`。

任务验收触发复盘。学习与主动联系分别控制，决定依赖的知识版本由应用核对。详见[长期记忆](长期记忆.md)与[主动规划](主动规划与表达策略.md)。

- **负责**：助手对话主流程（上下文组装 → 模型请求 → 工具执行 → 会话提交 → 记忆/总结）、主动规划与提醒编排、长期记忆存取与注入、开发模式（DSH）会话与工作台、助手设置与模型目录、统一待处理请求汇总与工具权限决策。
- **不负责**：任务/目标/记录的领域规则与事务持久（属 `mission`/`goal`/`record` 服务）、模型协议编解码与 Agent 主循环、会话日志的 SQLite 细节（属 `data/` 层）。
- **边界**：应用层（`application/assistant`）装配 `agent_core` 的 `AgentRuntime`/`AgentSession`；业务写入统一调用 `MissionService`/`GoalService`/`RecordService`，不由模型直接改库；笔记与独立技能走统一写入口 `AssistantKnowledgeService`（`AssistantKnowledgeRepository`），总结走 `AnalysisService`；`agent_core` 与 `dsh_client` 两本地内核包详见[智能体内核](../智能体内核/README.md)。
- **涉及端**：Flutter 移动端/桌面端，另含 Windows 悬浮小窗；后端为本地 SQLite（Drift）。

## 文件地图

### 领域契约（`lib/domain/`）

| 文件 | 职责 |
|---|---|
| [assistant_knowledge.dart](../../../missionbook-flutter/lib/domain/entities/assistant_knowledge.dart) / [assistant_knowledge_repository.dart](../../../missionbook-flutter/lib/domain/repositories/assistant_knowledge_repository.dart) | Markdown 笔记（`AssistantNote`）、独立技能（`AssistantSkill`）、技能实测采纳记录（`SkillApplicationRecord`）与权威/锁定/墓碑契约 |
| [interaction_entities.dart](../../../missionbook-flutter/lib/domain/entities/interaction_entities.dart) / [interaction_rules.dart](../../../missionbook-flutter/lib/domain/rules/interaction_rules.dart) | 类型化问题/选项/回答/来源/提案引用与结果状态；`encodeInteractionAnswer` / `extractUserStatementText` 严格隔离 AI 问题上下文与用户真实陈述 |
| [mission_evaluation.dart](../../../missionbook-flutter/lib/domain/entities/mission_evaluation.dart) / [effective_execution_record.dart](../../../missionbook-flutter/lib/domain/rules/effective_execution_record.dart) | 同轮结构化任务评价契约（`MissionEvaluation`/`CriterionVerification`，引用边界校验与识别失败保护）；复盘与画像共用的有效执行记录与同目标估时汇总 |
| [pending_request.dart](../../../missionbook-flutter/lib/domain/entities/pending_request.dart) | 统一待处理请求领域模型：公共头部、类型化内容（问题/操作审批/主动待办/DSH 审批/DSH 提问/能力/恢复）、动作规格、快照投影与稳定摘要 |

### 应用层 — 助手核心（`lib/application/assistant/`）

| 文件 | 职责 |
|---|---|
| [assistant_controller.dart](../../../missionbook-flutter/lib/application/assistant/assistant_controller.dart) | 主控制器：持有状态与生命周期，委派会话/配置/操作/模型网关四个子职责 |
| [assistant_sessions.dart](../../../missionbook-flutter/lib/application/assistant/assistant_sessions.dart) / [assistant_interactions.dart](../../../missionbook-flutter/lib/application/assistant/assistant_interactions.dart) | 会话打开/发送/分支、上下文注入、记忆刷新与提交入口；普通聊天与主动待办共用的结构化交互解析、恢复、版本校验与提交 |
| [assistant_configuration.dart](../../../missionbook-flutter/lib/application/assistant/assistant_configuration.dart) / [assistant_model_gateway.dart](../../../missionbook-flutter/lib/application/assistant/assistant_model_gateway.dart) | 生成中调整思考档位时按模型保存，会话只标记待刷新，下一轮按最终选定的模型读取档位。服务与模型目录保存/删除、凭据轮换、运行时重建；独立分析/摘要/连接测试请求与输入预算检查 |
| [assistant_provider_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_provider_catalog.dart) / [assistant_model_catalog.dart](../../../missionbook-flutter/lib/application/assistant/assistant_model_catalog.dart) | `ProviderConfig`/`ProviderModel`/`ProviderCatalog`/`ModelSelection` 与配置编译；从自定义服务拉取模型编号列表 |
| [assistant_operations.dart](../../../missionbook-flutter/lib/application/assistant/assistant_operations.dart) / [assistant_permission.dart](../../../missionbook-flutter/lib/application/assistant/assistant_permission.dart) | 工具授权、提案编辑/确认/取消、未知结果核对；`decideAssistantToolPermission` 统一裁决（权限模式 + 规划策略/授权 + 入口 → allow/confirm/requireInformation/missingCapability/reject） |
| [pending_request_service.dart](../../../missionbook-flutter/lib/application/assistant/pending_request_service.dart) / [assistant_pending_adapters.dart](../../../missionbook-flutter/lib/application/assistant/assistant_pending_adapters.dart) / [development_pending_adapters.dart](../../../missionbook-flutter/lib/application/assistant/development_pending_adapters.dart) | 待处理请求汇总：来源合并/去重、版本门禁、单飞提交、状态投影与持久快照对账；工具操作、主动待办与 DSH 审批/提问来源适配器 |
| [assistant_ports.dart](../../../missionbook-flutter/lib/application/assistant/assistant_ports.dart) / [assistant_settings.dart](../../../missionbook-flutter/lib/application/assistant/assistant_settings.dart) | 端口契约与主提示词 `buildAssistantSystemPrompt`；工具权限、规划策略与授权、`PlanningMessageMode`、`AssistantPersona`、`AssistantExecutionPolicy`、`AssistantSpeechSettings`、`AssistantCallSettings` 与设置存取接口 |
| [planning_queue.dart](../../../missionbook-flutter/lib/application/assistant/planning_queue.dart) / [planning_goal.dart](../../../missionbook-flutter/lib/application/assistant/planning_goal.dart) / [planning_schedule.dart](../../../missionbook-flutter/lib/application/assistant/planning_schedule.dart) | 双队列（轮中引导 steering 与 afterGoal/afterTurn 排队）；持续目标跨轮推进与 `verifyPlanningGoal` 真实文件/字数核验；定时任务（after/at/every/daily/weekly）单定时器合并调度 |
| [assistant_speech.dart](../../../missionbook-flutter/lib/application/assistant/assistant_speech.dart) / [assistant_voice_call.dart](../../../missionbook-flutter/lib/application/assistant/assistant_voice_call.dart) / [assistant_call_words.dart](../../../missionbook-flutter/lib/application/assistant/assistant_call_words.dart) / [assistant_reply_voice_projector.dart](../../../missionbook-flutter/lib/application/assistant/assistant_reply_voice_projector.dart) | 语音转写与录音会话/超时/watchdog/generation 隔离；通话状态、分段识别与分句播报；播报期间附词/停令/接管归类；流式回复与已完成消息去重投影为可朗读文本 |
| [assistant_tts_settings.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tts_settings.dart) / [assistant_tts_text.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tts_text.dart) / [assistant_tts_engine.dart](../../../missionbook-flutter/lib/application/assistant/assistant_tts_engine.dart) | 多引擎 TTS 与扩展音色配置（系统音色、DeepSeek 语音、小米 MiMo / OpenAI / 硅基流动 / 阿里云百炼预设、OpenAI 兼容与自定义 HTTP）；Markdown 朗读清洗与代理对安全分段；`AssistantTtsSynthesizer`（PCM→WAV 封装、魔数校验、JSON 点路径提取）与 `ConfiguredAssistantVoiceOutput`（自动回退系统语音、草稿试听与代次打断） |
| [assistant_supervision.dart](../../../missionbook-flutter/lib/application/assistant/assistant_supervision.dart) / [proactive_orchestrator.dart](../../../missionbook-flutter/lib/application/assistant/proactive_orchestrator.dart) / [proactive_planner.dart](../../../missionbook-flutter/lib/application/assistant/proactive_planner.dart) / [proactive_device_ownership.dart](../../../missionbook-flutter/lib/application/assistant/proactive_device_ownership.dart) / [proactive_diagnostics.dart](../../../missionbook-flutter/lib/application/assistant/proactive_diagnostics.dart) / [user_planning_profile.dart](../../../missionbook-flutter/lib/application/assistant/user_planning_profile.dart) | 执行期间提醒；事件驱动主动编排、无任务目标检查、`nextCheckIn` 定时唤醒与回前台合并；单设备主动跟进归属与同步未确认降级；严格匿名计数诊断；只读事实驱动 headless 规划与单轮 `requestSkills` 补读；近 14 天执行画像与相近工作量估时（纯读） |
| [assistant_media.dart](../../../missionbook-flutter/lib/application/assistant/assistant_media.dart) / [assistant_recent_conversations.dart](../../../missionbook-flutter/lib/application/assistant/assistant_recent_conversations.dart) / [assistant_recovery.dart](../../../missionbook-flutter/lib/application/assistant/assistant_recovery.dart) | 会话附件选择/压缩/头像缩略图；「接续近期会话」摘要采集、生成与失效清理；临时故障与截断最多自动续接 2 次，协议错误不重发整轮。中断片段只供折叠回看 |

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

### 笔记、技能与总结应用层（`lib/application/memory/`、`lib/application/analysis/`）

| 文件 | 职责 |
|---|---|
| [assistant_knowledge_service.dart](../../../missionbook-flutter/lib/application/memory/assistant_knowledge_service.dart) | 个人/目标 Markdown 笔记与独立技能的唯一读写与上下文装配入口（主会话、后台规划与设置页共用），受自动学习与允许模型读取两开关控制 |
| [analysis_service.dart](../../../missionbook-flutter/lib/application/analysis/analysis_service.dart) / [analysis_preferences.dart](../../../missionbook-flutter/lib/application/analysis/analysis_preferences.dart) | 分层任务/节点/目标自动评价与总结队列（已移除逐条消息记忆抽取与周期反思），任务级同轮输出 `MissionEvaluation` |

### 数据层（`lib/data/`）

| 文件 | 职责 |
|---|---|
| [drift_session_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_session_store.dart) / [drift_unified_reader.dart](../../../missionbook-flutter/lib/data/assistant/drift_unified_reader.dart) / [drift_assistant_reader.dart](../../../missionbook-flutter/lib/data/assistant/drift_assistant_reader.dart) | `AssistantConversationStore` 实现：会话索引、记录追加、摘要缓存；`UnifiedReader` 实现（目标/任务/日程/记录读取） |
| [drift_proactive_inbox_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_proactive_inbox_store.dart) / [drift_proactive_device_ownership_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_proactive_device_ownership_store.dart) / [drift_pending_request_store.dart](../../../missionbook-flutter/lib/data/assistant/drift_pending_request_store.dart) | `ProactiveInboxStore` 实现（目标级 `check_in` 调度/合并/取消、部分失效保兄弟任务、目标版本校验）；主设备归属键值存取；`PendingRequestStore` 实现 |
| [assistant_settings_store.dart](../../../missionbook-flutter/lib/data/assistant/assistant_settings_store.dart) / [device_state_planning_schedule_store.dart](../../../missionbook-flutter/lib/data/assistant/device_state_planning_schedule_store.dart) | 设置、目录与凭据的安全存储（角色设置仅含名称/称呼/定位/风格，不再存 `skillsMarkdown`）；规划定时任务持久化 |
| [drift_assistant_knowledge_repository.dart](../../../missionbook-flutter/lib/data/repositories/drift_assistant_knowledge_repository.dart) | `AssistantKnowledgeRepository` 唯一事务写入入口：笔记权威保护与无正文墓碑级联失效、技能试用/修订/回退/停用防改名复活与实测记录、仅含 `{id,revision,status}` 的脱敏回执 |
| [memory_tables.dart](../../../missionbook-flutter/lib/data/local/tables/memory_tables.dart) / [assistant_tables.dart](../../../missionbook-flutter/lib/data/local/tables/assistant_tables.dart) / [drift_analysis_store.dart](../../../missionbook-flutter/lib/data/analysis/drift_analysis_store.dart) | `assistant_notes`/`assistant_skills`/`assistant_skill_applications`/`app_settings`、会话表、回执表与主动待办表定义；分析队列、结构化 `analysis_versions.structured_json` 与发布同事务主动复查入箱/合并并取消冗余 `check_in` |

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
  → 会话上下文替换（执行计划与入口 → 引用任务方案 → 个人笔记与技能 → 时间、引用、权限和读取状态 → 首轮近期摘要）
  → AgentRuntime 发起模型请求（systemPrompt + 历史 + 工具定义）
  → 模型返回文本 / 工具调用
     → 工具：prepare（快照/校验/预览）→ 按权限确认 → execute（业务服务 + 幂等回执）→ 结果 bounded()
     → 结果写回会话记录（message_added / tool_execution_started / turn_ended）
  → 会话提交：SessionState 暂存分支校验 → DriftSessionStore.append → 公布新状态
  → 笔记/技能与评价：`AssistantKnowledgeService` 按作用域与预算注入笔记/技能；`AnalysisService` 产出结构化任务评价与目标汇总（不再逐条抽取消息）
  → UI 快照刷新（transcript / 操作卡 / 会话列表）
```

聊天与悬浮助手共用 `AssistantController.sendDraft`。运行中可用 `messageMode` 仅覆盖本条消息的排队或引导方式，发送后恢复已保存偏好。悬浮通话转写经 `sendVoiceMessage` 独立提交，保留当前草稿与附件并沿用规划会话的排队、引导与工具权限规则。会话生命周期、提交持久化与失败恢复细节见[执行工具与会话提交](执行工具与会话提交.md)；上下文预算与模型目录见[上下文与工具预算](上下文与工具预算.md)。

窄窗标题下方显示当前模式，点击标题区切换。Android 朗读开关在右上角，窄屏设置入口在会话侧栏，麦克风仍用于输入。开发会话按视口构建历史行，复用未变化的分组前缀。流式 Markdown 只复用空行确认的独立普通段落，复杂语法沿用完整解析，改写时重算。

## 角色头像与定时跟进

- [角色设置](../../../missionbook-flutter/lib/presentation/assistant/settings/assistant_settings_page.dart)从 `AssistantAvatar.presets` 生成书祺、大肥鱼、Gemini、ChatGPT 和 Claude。自定义入口的相机插画只用于选图，用户选择的照片仍保存在原缩略图字段中。旧书页和指南针标识继续支持历史回显。换头像保留名称、角色、表达方式和模型。
- 设置预览、应用内入口和 Windows 悬浮窗共用 `AssistantPersonaAvatar`。Android 按[跨应用悬浮协议](../平台资源/README.md)接收同一资源路径。Linux 安全存储不可读时提示检查默认密钥环，解锁后重试，避免建立可覆盖旧设置的默认表单。
- 规划会话用 `planningSchedule` 处理定时跟进。只在有对应服务时向模型提供[内置定时指南](../../../missionbook-flutter/assets/skills/planning-schedule/SKILL.md)，触发条件和限制见[会话定时任务](主动规划与表达策略.md#会话定时任务)。

## 统一人格、工具权限与待处理请求

- 角色设置的“预览提示词”和主会话调用同一个 `AssistantController.systemPromptFor`。预览使用编辑中的角色，不包含动态笔记、会话内容和工具参数。运行时、预算估算和提示词共用 `_effectiveRuntimeTools`。单独问候的模型请求不携带工具。
- 默认角色优先核对实际进度，按当前委托推进。日程选择与计时见 [tasks](../../../missionbook-flutter/assets/skills/tasks/SKILL.md)，续办与遇阻见 [planning](../../../missionbook-flutter/assets/skills/planning/SKILL.md)，偏好和可复用方法见 [memory](../../../missionbook-flutter/assets/skills/memory/SKILL.md)。

- **统一人格与独立技能**：主会话、悬浮入口、自动总结（`AnalysisService`）、执行监督（`AssistantSupervision`）、主动规划（`ProactivePlanner`/`ProactiveOrchestrator`）和开发模式委托共用 `assistantRoleContext(persona)`。角色设置保存名称、头像、称呼、定位（`customRole`）与风格（`customReplyStyle`），不再保存单篇 `skillsMarkdown`；可复用方法统一由 `assistant_skills` 独立表与内置只读指南经 `skill` 工具与 `PlanningSkillsPage` 管理。开发桥接默认 `exposePrivateKnowledge: false`，不暴露私人笔记与个人技能。
- **工具权限与四级目标清理**：全部注册写工具纳入 `_knownWriteTools` 并统一遵循 standard（询问）/relaxed（自动）/full（完全）三档；`manageGoal` 支持 `archive`/`restore`/`detach`/`deleteFuture`/`purge`（`app_settings` 键 `goal.archive.<id>`，对 AI 查询返回 `ARCHIVED`）；带 `nodes` 的目标写入必须明确指定 `post/outline`，避免丢弃大纲后只创建目标。`createGoalOutline` 返回 `goalNodeId` 与临时 `key`/`parentKey` 映射，`agent_loop` 递归还原顶层与嵌套 JSON 字符串数组。
- **统一待处理请求**：`PendingRequestService` 按 `dedupeKey` 合并同源请求（kind 优先级 `operationApproval > planReview > proactive > question`），`act` 先按 `id`+`version` 版本门禁、再按请求 `id` 单飞提交；稳定保留实时请求 `createdAt`，持久化采用单飞串行队列 + 不含 `updatedAt` 的快照指纹差异跳过（避免重复写库）；重启后对账缺失请求转为 `stale` 恢复项。聊天澄清只在原回复内处理，普通模型选项不再进入全局队列，见[会话交互与通知边界](主动规划与表达策略.md#会话结构化交互与通知边界)。`ProactiveOrchestrator` 改为事件驱动 `kick()` + 仅在主会话忙时挂单次退避重试，不再 2 秒空轮询；`outcome_unknown` 操作支持手动核对解锁（`acknowledgeUnknownOutcome`），`devExecute` 复用 `DshTurnRunner` 并接入 `PlanningExecutionPendingAdapter`。
