# MissionBook Flutter 1.0 重构任务清单

> 基线：`1e244d9`（工作树另有方案与审查材料未跟踪）。客户端根：`missionbook-flutter/`。所有任务按 `design.md` §2.2 冻结契约实现；`Deliverable` 只陈述产物，不写验证语句。

## T1: 应用装配与导航重构

- **Objective**: 把 `main.dart → app.dart → app_services.dart → AppShell` 收敛为单一装配与导航所有权链，删除重复生命周期处理、多份停止清单和语音设置轮询定位。
- **Requirements**: R6, R7, R9
- **Write set**: `lib/main.dart`, `lib/app.dart`, `lib/app_services.dart`, `lib/presentation/shell/app_shell.dart`, `lib/presentation/launch/launch_page.dart`, `lib/application/lifecycle/close_resources.dart`, `test/application/close_resources_test.dart`, `test/presentation/shell/**`, `docs/前端/应用装配与导航/**`, `docs/README.md`
- **Provides**: C-RESTORE@1（消费侧行为）, C-NAV@1（消费侧行为）
- **Consumes**: C-SCHEMA@1, C-ASSISTANT-API@1, C-DEV-API@1, C-EDIT@1, C-SYNC@1
- **Blocked by**: none
- **Deliverable**: `bootstrapMissionBook` 单入口与 `_AppServices` 单装配图；`closeResources` 单有序释放；`_AppRuntime.reload()` 恢复重建；`AppShell` 以 `AssistantSettingsPage(initialSection: AssistantSettingsSection.speech)` 一次性定位并删除 `_revealVoiceSettingsRow`、`_findElementByKey`、`_voiceSettingsRowKey`、`_openingVoiceSettings`。

## T2: 数据库 1.0 基线

- **Objective**: 把主库收敛为 `schemaVersion = 21` 直接建库，删除 19→20→21 历史迁移与旧结构适配。
- **Requirements**: R1, R9
- **Write set**: `lib/data/local/app_database.dart`, `lib/data/local/app_database.g.dart`, `lib/data/local/database_schema_helpers.dart`, `lib/data/local/tables/**`, `lib/data/local/mission_ownership_guards.drift`, `test/data/local/**`
- **Provides**: C-SCHEMA@1
- **Consumes**: C-TEST@1
- **Blocked by**: none
- **Deliverable**: `AppDatabase.initialSchemaVersion = 21`；`onUpgrade` 仅接受 21；删除 `_migrateV19ToV20`、`_migrateV20ToV21`；26 张表结构保持不变。

## T3: 备份与恢复重构

- **Objective**: 收敛备份导出与恢复为唯一 ZIP v3 基线，删除 v2 解码与恢复页旧分支，改为一致快照逐项流式导出。
- **Requirements**: R1
- **Write set**: `lib/application/backup/**`, `lib/data/backup/**`（除 `backup_file_picker.dart`）, `lib/presentation/me/data_backup_page.dart`, `lib/presentation/me/backup_scope_page.dart`, `lib/presentation/me/backup_restore_card.dart`, `lib/presentation/me/restore_scope_page.dart`, `test/application/backup/**`, `test/application/backup_restore_test.dart`, `test/application/backup_service_test.dart`, `test/data/backup/**`, `test/presentation/me/backup_*.dart`, `test/presentation/me/restore_scope_page_test.dart`, `docs/前端/数据备份与恢复/**`
- **Provides**: C-RESTORE@1, C-BACKUP-FORMAT@1
- **Consumes**: C-SCHEMA@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `backupFormatVersion = 3` 唯一路径；`prepareBackupArchive` 仅接受 v3；删除 `lib/data/backup/backup_archive.dart`；`DatabaseBackupService` 按一致快照逐项流式写出附件；`DatabaseBackupRestorer` 保留分区原子替换与预览一次性语义。

## T4: 任务编辑与仓储事务

- **Objective**: 把任务创建、编辑、执行、材料、维护链路的参数重复组装收敛为单一业务请求与唯一幂等指纹。
- **Requirements**: R2, R9
- **Write set**: `lib/domain/entities/mission_entities.dart`, `lib/domain/entities/execution_entities.dart`, `lib/domain/rules/execution_event_rules.dart`, `lib/domain/rules/mission_misc_rules.dart`, `lib/domain/rules/mission_history_summary_rules.dart`, `lib/domain/repositories/repositories.dart`, `lib/application/missions/**`, `lib/data/repositories/drift_mission_repository.dart`, `lib/data/repositories/mission_commands.dart`, `lib/data/repositories/mission_queries.dart`, `lib/data/repositories/mission_scheduling.dart`, `lib/data/repositories/mission_execution.dart`, `lib/data/repositories/mission_evidence.dart`, `lib/data/repositories/mission_maintenance.dart`, `lib/data/repositories/mission_mapping.dart`, `lib/data/repositories/drift_mappers.dart`, `lib/data/repositories/drift_repository_support.dart`, `test/domain/**`, `test/data/repositories/**`, `test/application/create_mission_test.dart`, `test/application/mission_location_test.dart`, `test/application/evidence_deadline_scheduler_test.dart`, `test/application/missions/**`, `docs/前端/任务与材料/调度与执行事务.md`, `docs/术语.md`
- **Provides**: C-EDIT@1, C-MISSION-SERVICE@1
- **Consumes**: C-SCHEMA@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `EditValue<T>` 与 `MissionEditInput`；`MissionService.edit({required MissionDetail original, required MissionEditInput input})`；`MissionRepository.edit` 同签名；唯一 `_editFingerprint(MissionDetail original, MissionEditInput input)`；任务 commands/queries/scheduling/execution/evidence/maintenance 内部不再重复组装 13/14/17/18 参数。

## T5: 记录、材料与附件

- **Objective**: 精简记录、材料快照与附件链路，保持来源记录独立维护与证据不可篡改。
- **Requirements**: R2
- **Write set**: `lib/domain/entities/record_entities.dart`, `lib/domain/rules/record_rules.dart`, `lib/application/records/**`, `lib/application/attachments/**`, `lib/data/repositories/drift_record_repository.dart`, `lib/presentation/records/list/**`, `lib/presentation/records/shared/**`, `lib/presentation/attachments/**`, `test/application/records/**`, `test/application/evidence_storage_safety_test.dart`, `test/data/attachments/**`, `test/presentation/records/list/**`, `test/presentation/records/shared/**`, `test/presentation/attachments/**`, `docs/前端/任务与材料/记录独立维护与材料快照.md`
- **Provides**: -
- **Consumes**: C-SCHEMA@1, C-MISSION-SERVICE@1, C-EDIT@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `RecordService` 与 `AttachmentCoordinator` 的职责收敛；记录正文/归属独立维护；材料提交快照、修正链、引用关系与失败清理保持；记录列表与附件面板删除重复统计和解释文字。

## T6: 目标、节点与目录

- **Objective**: 重构目标、节点与目录，按可见窗口构建 100/500 节点，保留进度、排序、归档与归属能力。
- **Requirements**: R3
- **Write set**: `lib/domain/entities/goal_entities.dart`, `lib/application/goals/goal_service.dart`, `lib/data/repositories/drift_goal_repository.dart`, `lib/presentation/goals/list/**`, `lib/presentation/goals/detail/**`, `lib/presentation/goals/form/**`（除 `goal_import_page.dart`、`goal_import_section.dart`、`goal_package_import_section.dart`）, `lib/presentation/goals/outline/**`, `lib/presentation/goals/shared/**`, `test/data/repositories/goal_repository_test.dart`, `test/data/repositories/goal_nodes_test.dart`, `test/presentation/goals/**`（除 `form/goal_package_import_flow_test.dart`）
- **Provides**: -
- **Consumes**: C-SCHEMA@1, C-MISSION-SERVICE@1, C-THEME@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `GoalService` 与 `DriftGoalRepository` 简化；`goal_outline_section.dart` 使用可见窗口构建；目标/节点创建、编辑、排序、放弃/恢复、归属与进度派生保持；目标页面统一设计令牌与 AdaptiveColumns。

## T7: 目标与计划导入

- **Objective**: 收敛两条导入协议为流式暂存、预览、复核与原子提交，并接入两份合成样例。
- **Requirements**: R3
- **Write set**: `lib/domain/rules/goal_package_rules.dart`, `lib/application/goals/goal_package_import_service.dart`, `lib/application/goals/goal_package_parser.dart`, `lib/application/goals/goal_outline_parser.dart`, `lib/application/goals/goal_file_picker.dart`, `lib/data/goal_import/**`, `lib/data/repositories/drift_goal_package_repository.dart`, `lib/presentation/goals/form/goal_import_page.dart`, `lib/presentation/goals/form/goal_import_section.dart`, `lib/presentation/goals/form/goal_package_import_section.dart`, `test/fixtures/goal_import/**`, `test/application/goal_package_import_test.dart`, `test/application/goal_outline_import_test.dart`, `test/presentation/goals/form/goal_import_flow_test.dart`, `test/presentation/goals/form/goal_package_import_flow_test.dart`, `docs/前端/目标计划导入/README.md`, `docs/前端/目标计划导入/协议与校验.md`, `docs/前端/目标计划导入/暂存事务与规模.md`
- **Provides**: C-IMPORT@1
- **Consumes**: C-MISSION-SERVICE@1, C-SCHEMA@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `mission-book.goal-outline` v1 与 `mission-book.goal-package` v1 的解析、校验、暂存、分页预览与单事务提交；`test/fixtures/goal_import/课标试运行.goal-package.v1.json`（6 节点/5 任务/255 分钟/第四任务默认截止 `2026-11-05T16:00:00.000Z`）与 `test/fixtures/goal_import/仅大纲.goal-outline.v1.json`（6 节点/0 任务）；确认前业务库零写入。

## T8: 助手会话控制器与记忆

- **Objective**: 重建助手会话的事实所有权，删除 `_AssistantSessions` 对父控制器的反向访问与 73 字段混杂聚合，保留记忆与总结能力。
- **Requirements**: R4, R9
- **Write set**: `lib/application/assistant/assistant_controller.dart`, `lib/application/assistant/assistant_sessions.dart`, `lib/application/assistant/assistant_configuration.dart`, `lib/application/assistant/assistant_operations.dart`, `lib/application/assistant/assistant_model_gateway.dart`, `lib/application/assistant/assistant_recent_conversations.dart`, `lib/application/assistant/assistant_settings.dart`, `lib/application/assistant/assistant_provider_catalog.dart`, `lib/application/assistant/assistant_model_catalog.dart`, `lib/application/assistant/assistant_ports.dart`, `lib/application/assistant/assistant_media.dart`, `lib/application/assistant/assistant_supervision.dart`, `lib/application/assistant/proactive_orchestrator.dart`, `lib/application/assistant/proactive_planner.dart`, `lib/application/assistant/user_planning_profile.dart`, `lib/application/memory/**`, `lib/application/analysis/**`, `lib/data/analysis/**`, `lib/data/memory/**`, `lib/data/repositories/drift_memory_repository.dart`, `lib/domain/entities/proactive_inbox.dart`, `lib/data/assistant/drift_session_store.dart`, `lib/data/assistant/drift_unified_reader.dart`, `lib/data/assistant/drift_assistant_reader.dart`, `lib/data/assistant/assistant_settings_store.dart`, `lib/data/assistant/drift_proactive_inbox_store.dart`, `lib/presentation/records/settings/memory_page.dart`, `lib/presentation/records/analysis/**`, `test/application/assistant/**`（除 `development_*` 与工具测试）, `test/application/analysis/**`, `test/application/analysis_preferences_test.dart`, `test/application/analysis_service_test.dart`, `test/application/memory_settings_test.dart`, `test/application/memory_usage_recorder_test.dart`, `test/data/analysis/**`, `test/data/assistant/drift_session_store_test.dart`, `test/data/assistant/drift_assistant_reader_test.dart`, `test/data/assistant/drift_proactive_inbox_store_test.dart`, `test/data/assistant/assistant_settings_store_test.dart`, `test/data/assistant/memory_selection_recovery_test.dart`, `test/presentation/records/settings/**`, `test/presentation/records/analysis/**`, `docs/前端/助手与总结/**`
- **Provides**: C-ASSISTANT-API@1
- **Consumes**: C-EDIT@1, C-MISSION-SERVICE@1, C-TOOL@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: 会话日志、会话选择、输入草稿、模型配置、执行动作各自单一写入者；`AssistantController` 实例字段与构造参数显著减少；`_AssistantSessions` 不再持有并随意修改父控制器；长期记忆与分层总结保持。

## T9: 助手页面与展示

- **Objective**: 精简助手聊天页与展示层，只保留焦点、选区、滚动和草稿等视图状态，消除输入子模块对页面私有成员的反查。
- **Requirements**: R4, R7, R9
- **Write set**: `lib/presentation/assistant/chat/assistant_page.dart`, `lib/presentation/assistant/chat/assistant_composer.dart`, `lib/presentation/assistant/chat/assistant_context_sheet.dart`, `lib/presentation/assistant/chat/assistant_conversation_banners.dart`, `lib/presentation/assistant/chat/assistant_message_bubble.dart`, `lib/presentation/assistant/chat/assistant_chat_helpers.dart`, `lib/presentation/assistant/chat/chat_composer_tools.dart`, `lib/presentation/assistant/operations/**`, `lib/presentation/assistant/shared/**`, `lib/presentation/assistant/entry/**`, `test/presentation/assistant/**`（除 `development_*`、`assistant_model_settings_test.dart`、`assistant_proactive_settings_test.dart`、`offline_speech_model_section_test.dart`、`windows_assistant_overlay_test.dart`）
- **Provides**: -
- **Consumes**: C-ASSISTANT-API@1, C-EDIT@1, C-THEME@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `AssistantPage` 及 parts 精简；输入区不再反向访问页面私有成员；流式文字与思考、消息气泡、工具摘要、操作卡、复制与长 Markdown 保持。

## T10: 助手工具与 agent_core

- **Objective**: 收敛助手工具执行链与 `agent_core`，保证准备、授权、开始记录、执行、回执与恢复语义。
- **Requirements**: R4
- **Write set**: `lib/application/assistant/assistant_tools.dart`, `lib/application/assistant/assistant_tool_catalog.dart`, `lib/application/assistant/assistant_tool_preparation.dart`, `lib/application/assistant/assistant_tool_queries.dart`, `lib/application/assistant/assistant_tool_execution.dart`, `lib/application/assistant/assistant_tool_result.dart`, `lib/application/assistant/context_tools.dart`, `lib/application/assistant/assistant_schedule.dart`, `lib/application/assistant/assistant_planning_scope.dart`, `lib/application/assistant/assistant_goal_outline.dart`, `packages/agent_core/**`, `test/application/assistant/assistant_tool_result_test.dart`, `test/application/assistant/assistant_plan_test.dart`, `test/application/assistant/assistant_record_tools_test.dart`, `test/application/assistant/context_memory_tools_test.dart`, `test/application/assistant/assistant_execute_mission_test.dart`, `test/application/assistant/assistant_goal_outline_next_step_test.dart`, `docs/前端/智能体内核/**`
- **Provides**: C-TOOL@1
- **Consumes**: C-EDIT@1, C-MISSION-SERVICE@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `AssistantTools` 公开面保持；写工具先落盘开始记录再执行；`recoverOutcome` 先查 `OperationReceipt`；`agent_core` 保持模型循环、会话日志、上下文压缩与工具协议。

## T11: 开发模式控制器

- **Objective**: 拆分 `DevelopmentModeController` 的 101 个字段，使连接、工作区、激活、会话代次、模型同步与审批各自有明确事实、所有者与有效期。
- **Requirements**: R5, R9
- **Write set**: `lib/application/assistant/development_mode_controller.dart`, `lib/application/assistant/development_mode_controller_model_sync.dart`, `lib/application/assistant/development_model_sync.dart`, `lib/application/assistant/development_session_features.dart`, `lib/application/assistant/development_workbench.dart`, `lib/application/assistant/development_compatibility.dart`, `lib/application/assistant/development_runtime.dart`, `test/application/assistant/development_carrier_test.dart`, `test/application/assistant/development_compatibility_test.dart`, `test/application/assistant/development_mode_controller_test.dart`, `test/application/assistant/development_model_sync_test.dart`, `test/application/assistant/development_runtime_test.dart`, `test/application/assistant/development_session_features_test.dart`, `test/application/assistant/development_web_view_and_sync_test.dart`, `test/application/assistant/development_workbench_test.dart`
- **Provides**: C-DEV-API@1
- **Consumes**: C-ASSISTANT-API@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: 控制器实例字段与构造参数显著减少；旧连接/旧会话结果按代次丢弃；公开 getter 与动作名称保持；连接、工作区、模型同步、审批各自独立生命周期。

## T12: 开发模式视图与平台资源

- **Objective**: 重构开发模式视图与平台资源，恢复 DSH、语音、通知、小组件、使用感知与悬浮入口的单一生命周期。
- **Requirements**: R5, R7
- **Write set**: `lib/presentation/assistant/chat/development_*.dart`, `lib/presentation/assistant/chat/assistant_page_development.dart`, `lib/presentation/assistant/workbench/**`, `lib/presentation/assistant/desktop/**`, `lib/presentation/assistant/settings/development_mode_settings_page.dart`, `lib/data/assistant/development_runtime_platform.dart`, `lib/data/assistant/development_runtime_platform_stub.dart`, `lib/data/assistant/windows_development_runtime.dart`, `lib/data/assistant/configured_assistant_speech.dart`, `lib/data/assistant/assistant_workspace_bridge.dart`, `lib/data/assistant/assistant_overlay_appearance.dart`, `lib/data/assistant/assistant_voice_ticket.dart`, `lib/application/notifications/**`, `lib/data/notifications/**`, `lib/application/usage/**`, `lib/data/usage/**`, `lib/application/assistant/assistant_speech.dart`, `android/app/src/main/kotlin/**`, `windows/runner/**`, `test/presentation/assistant/development_*.dart`, `test/presentation/assistant/windows_assistant_overlay_test.dart`, `test/presentation/assistant/offline_speech_model_section_test.dart`, `test/application/notifications/**`, `test/application/usage/**`, `test/application/app_notification_service_test.dart`, `test/application/notification_regression_test.dart`, `test/data/notifications/**`, `test/data/assistant/windows_development_runtime_test.dart`, `test/data/assistant/configured_speech_preflight_test.dart`, `test/data/assistant/recorded_assistant_speech_test.dart`, `test/data/assistant/voice_bridge_test.dart`, `test/data/assistant/voice_ticket_test.dart`, `docs/前端/平台资源/**`
- **Provides**: -
- **Consumes**: C-DEV-API@1, C-THEME@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `DevelopmentComposer` 构造参数显著减少；开发视图只消费控制器公开状态；DSH 重连/能力协商/工作区切换、Android 通知/小组件/使用感知/悬浮/离线语音与 Web 降级保持；原生通道注册与事件回传一致。

## T13: 今天、全部、历史、详情与执行页面

- **Objective**: 重构任务相关页面，修复分页缩页后无效页码与重复读取，删除重复统计、同义副标题和解释性文字。
- **Requirements**: R6, R7
- **Write set**: `lib/presentation/today/**`, `lib/presentation/missions/all/**`, `lib/presentation/missions/detail/**`, `lib/presentation/missions/execution/**`, `lib/presentation/missions/evidence/**`, `lib/presentation/missions/history/**`, `lib/presentation/missions/record/**`, `lib/presentation/missions/shared/**`, `test/presentation/today/**`, `test/presentation/missions/**`（除 `form/**`）
- **Provides**: -
- **Consumes**: C-MISSION-SERVICE@1, C-THEME@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: 分页列表在外部提交缩页后回到有效页且每项只出现一次；服务通知与生命周期刷新按事件来源去重；今天/全部/历史/详情/执行页面使用统一令牌与 AdaptiveColumns、删除冗余文案。

## T14: 表单、设置、引导、公共组件与设计令牌

- **Objective**: 重构任务表单、设置、引导与公共组件，统一设计令牌、AdaptiveColumns 与 100% 宽度，并接入三态编辑输入与语音设置定位意图。
- **Requirements**: R7, R2, R6
- **Write set**: `lib/presentation/missions/form/**`, `lib/presentation/me/**`（除 `data_backup_page.dart`、`backup_scope_page.dart`、`backup_restore_card.dart`、`restore_scope_page.dart`、`mission_sync_sheet.dart`）, `lib/presentation/onboarding/**`, `lib/presentation/widgets/**`, `lib/presentation/theme/**`, `lib/presentation/assistant/settings/**`（除 `development_mode_settings_page.dart`）, `lib/core/theme/**`, `lib/core/layout/**`, `lib/core/brand/**`, `test/presentation/missions/form/**`, `test/presentation/me/**`（除 `backup_*.dart`、`restore_scope_page_test.dart`）, `test/presentation/onboarding/**`, `test/presentation/widgets/**`, `test/presentation/motion/**`, `test/presentation/assistant/assistant_model_settings_test.dart`, `test/presentation/assistant/assistant_proactive_settings_test.dart`, `test/core/design_token_contract_test.dart`, `test/core/app_layout_test.dart`, `docs/设计/全局样式/**`
- **Provides**: C-NAV@1, C-THEME@1
- **Consumes**: C-EDIT@1, C-MISSION-SERVICE@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `MissionFormPage` 的 45 个字段与 18 个 `_initial*` 收敛为单一原始快照与一份可编辑输入；`MissionEditInput` 的三态语义接入表单；`AssistantSettingsPage.initialSection`；所有页面改用设计令牌、AdaptiveColumns 与 `pageContentMaxWidth`，无固定单列限宽与裸色值。

## T15: 远端、设置存储、诊断与平台端口

- **Objective**: 收敛远端服务、设置持久化、诊断与平台端口，消除五个 `application/platform` 转导出例外。
- **Requirements**: R8
- **Write set**: `lib/application/cloud/**`, `lib/data/cloud/**`, `lib/application/settings/**`, `lib/data/settings/**`, `lib/application/web/**`, `lib/data/web/**`, `lib/application/platform/**`, `lib/data/platform/**`, `lib/data/assistant/assistant_attachment_picker.dart`, `lib/data/backup/backup_file_picker.dart`, `lib/data/speech/**`, `lib/core/diagnostics/**`, `lib/application/errors/**`, `lib/presentation/me/mission_sync_sheet.dart`, `lib/presentation/records/settings/web_settings_page.dart`, `test/core/diagnostics/**`, `test/application/user_error_message_test.dart`, `test/application/web_service_test.dart`, `test/application/settings/**`, `test/data/speech/**`, `test/data/settings/**`, `test/data/assistant/assistant_attachment_picker_test.dart`, `docs/前端/远端服务/**`, `docs/前端/设置与诊断/**`
- **Provides**: C-SYNC@1, C-PORTS@1
- **Consumes**: C-SCHEMA@1, C-EDIT@1, C-TEST@1
- **Blocked by**: none
- **Deliverable**: `lib/application/platform` 五个文件只定义抽象端口不再导出 `data` 实现；`MissionSyncService` v1 冲突/基线/未确认写入语义保持；诊断脱敏与启动不阻塞保持；设置存储与设备端口简化。

## T16: 测试基础设施、性能与开发约定

- **Objective**: 恢复跨模块测试基础设施与性能套件，建立长期开发约定和零例外的分层约束。
- **Requirements**: R8, R9
- **Write set**: `test/core/presentation_layering_test.dart`, `test/support/**`, `test/performance/**`, `test_driver/**`, `integration_test/**`, `tool/**`, `docs/运维/**`, `docs/开发/开发约定.md`
- **Provides**: C-TEST@1
- **Consumes**: C-SCHEMA@1, C-EDIT@1, C-ASSISTANT-API@1, C-DEV-API@1, C-THEME@1
- **Blocked by**: none
- **Deliverable**: `presentation_layering_test.dart` 断言零 `application → data` 转导出与各层依赖方向；`project_performance_audit_test.dart` 使用明确就绪条件；`docs/开发/开发约定.md` 固化模块职责、事实唯一来源、页面状态、参数对象、事务、异步、中文注释、测试与反模式；测试支持工具统一。