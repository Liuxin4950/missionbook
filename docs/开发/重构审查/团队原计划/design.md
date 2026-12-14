# 1. Requirements

## 1.1 Requirement Areas

### R1: 数据基线与备份恢复
以当前功能模型建立唯一的 1.0 数据基线，同时保证备份恢复的事务与失败语义。
- The system shall use `schemaVersion = 21` with the current 26 tables as the only 1.0 baseline; a new database shall be created directly in this structure and an existing v21 database shall reopen without any migration step.
- When a database file older than v21 is opened, the system shall reject it with a clear error and preserve the original file unchanged.
- If a backup archive is not current ZIP v3 / current schema, the system shall reject it before any business write and keep the original file and existing data unchanged.
- When exporting a backup, the system shall read attachment entries from one consistent snapshot without collecting the whole archive in memory first.
- When restoring, the system shall stop all background writers before replacement, rebuild the workspace from a fresh `AppDatabase` on success, and report a committed-with-resource-failure result without claiming total success when local resource write-back fails.

### R2: 任务、排期、执行、记录、材料与附件
保持全部任务业务能力，把编辑输入收敛为一次形成意图、一次校验、一次指纹。
- The system shall accept one normalized edit input for every task edit, where an omitted field keeps the original value, an explicit clear clears it, and a provided value replaces it; the same normalized input shall drive dirty checking, validation, persistence and idempotency fingerprint generation.
- When the same edit is retried with the same operation identity and same input, the system shall return success without writing duplicate facts; if the original snapshot is stale, the system shall reject the edit and preserve the other writer's change.
- The system shall keep fixed/flexible scheduling, timezone and DST handling, pause/extend/stop/end, retroactive completion, cancellation, maintenance/undo, evidence snapshots, record-independent maintenance and attachment cleanup behavior unchanged.
- When a source record is edited or deleted, the system shall not rewrite an existing evidence snapshot; attachment drafts, committed references, shared files, failure cleanup, export and restore shall remain mutually exclusive and correct.

### R3: 目标、节点、目录、进度与计划导入
- The system shall keep `mission-book.goal-outline` v1 (goals and nodes only) and `mission-book.goal-package` v1 (goals, nodes, tasks, schedules and plans) with atomic, idempotent commits, zero business writes before confirmation, streaming preparation and isolated staging.
- When a goal outline contains 100 or 500 nodes, the system shall mount only the visible row window; tree indentation, horizontal scrolling, collapse, locate, selection, editing, keyboard access and last-row reachability shall remain correct.
- The system shall ship the two synthetic fixtures under `missionbook-flutter/test/fixtures/goal_import/`; the full package fixture shall contain 6 nodes, 5 tasks, 255 planned minutes in total, with the fourth task's default evidence deadline `2026-11-05T16:00:00.000Z`; the outline fixture shall contain 6 nodes and 0 tasks.

### R4: 助手会话、工具、记忆与智能体内核
- The system shall establish exactly one owner for assistant session facts (session log, session selection, input draft, model configuration, execution actions); pages shall keep only focus, selection, scroll and view-interaction state.
- When a write tool starts, the system shall persist its start record before executing; if start persistence fails it shall not execute; if the outcome is unknown it shall read the original receipt and shall not blindly replay.
- The system shall preserve streaming text and thinking, tool records, branch regeneration, cancellation, background continuation, re-entry, manual scroll not being抢回, long Markdown, copy and voice, context budgets with full tool groups, proactive planning and undo, long-term memory forgetting and layered summaries.
- The `agent_core` package shall keep its public protocol and pass its own analyze and test suite; `dsh_client` shall only receive proven integration fixes and retain upstream provenance.

### R5: 开发模式与平台资源
- The system shall separate development-mode connection, workspace, activation, session generation, model-sync and approval facts, each with an explicit owner and validity; a late result from an old connection shall never write into a new session.
- The system shall preserve DSH reconnect and capability negotiation, workspace switch, desktop overlay entry, Android reminders/widgets/usage perception/overlay/offline speech, Web degradation, and native channel contracts.
- The system shall keep all platform capability differences explicit and shall not present unsupported capabilities as available.

### R6: 应用装配、导航与跨页面交互
- When the app starts, the system shall build one workspace service graph and release it through a single ordered shutdown: stop external intake, drain in-flight work, release subscriptions and timers, close the database.
- The system shall route compact/wide layouts, detail-pane stacks, backup-restore reload, notification actions, deep links and overlay entries through one navigation owner.
- When the voice-settings entry is requested, the system shall pass a target intent to the settings page and scroll to it once after content is ready, without repeated subtree scans.
- When a paged list shrinks after an external commit, the system shall page back to a valid page so all current items appear exactly once.

### R7: 页面、设计令牌、响应式与文案
- Every page shall use `context.appColors`, `AppMotion`, `AppLayout`, `AppMetrics`, `AppTypography`, `AdaptiveColumns` and `pageContentMaxWidth`; page content shall fill 100% of available width with multi-column adaptive layout on wide screens, and no page shall keep an un-filled constrained container.
- The system shall remove duplicated statistics, same-meaning subtitles, explanatory paragraphs restating buttons, duplicated empty-state actions, debug information and card-external repeated summaries, while preserving required risk notices, permission rationale, error recovery, destructive confirmation, evidence scope and accessibility semantics.
- While text scale is at normal or 2x, the system shall avoid unintended line breaks and text overflow on 320/390/768/1106/1280 width layouts.

### R8: 远端服务、设置、诊断与测试基础设施
- The system shall keep local-first operation: with no `MISSIONBOOK_API_BASE_URL`, every local feature works; release check and mission sync v1 shall keep pagination, version baseline, unconfirmed writes, conflict preservation and credential redaction.
- The system shall keep diagnostic logs redacted and shall never block startup or business flow on log-write failure.
- The test infrastructure shall provide the restored goal-import fixtures, deterministic performance readiness conditions, and a layering guard that allows zero `application -> data` re-export exceptions after migration.

### R9: 代码规模、文档与长期约定
- The hand-written Dart effective lines of the main app shall move toward `55,841` (50% of the measured `111,682` baseline) using the same AST measurement script; every reduction shall preserve behavior and tests.
- All architecture documents under `docs/前端/**`, `docs/设计/**`, `docs/README.md`, `docs/开发/重构进度.md` and the project conventions document shall describe the final code accurately.
- The final workspace shall contain an acceptance report with exact commands, raw outputs, deviations and remaining unverified platform items.

# 2. Technical Design

## 2.1 Architecture and Implementation Boundaries

**技术栈与基线**：Flutter 3.47.4 / Dart 3.13.3；Drift + SQLite，`schemaVersion = 21`、26 张表；本地优先，后端与官网只核对契约。应用版本保持 `0.2.32+2034`，不升级 SDK 与依赖。

**分层方向**：`domain`（纯规则与契约，不依赖 Flutter/Drift）→ `application`（用例编排与端口）→ `data`（Drift/平台实现）→ `presentation`（交互与渲染）；装配只在 `lib/app.dart` / `lib/app_services.dart` 连接具体实现。严禁 application → presentation、data → presentation/theme、domain → 外层。现有五个 `lib/application/platform/*` 转导出例外在本轮全部消除：端口契约迁到 `domain`/`application`，具体实现只在装配点注入。

**状态与参数治理**：
- 每个业务事实只有一个权威来源；派生值即时计算，不存副本；页面只保留焦点、选区、滚动、草稿与视图交互状态；互斥状态用有限状态或单一枚举表达，不用多个布尔并存。
- 参数 ≥10 的声明、实例字段 ≥20 的类、>1000 行文件进入人工复核；优先复用具有业务语义的既有类型（`MissionCreation`、`MissionEditInput`、`BackupScope`、`ExecutionCommand`），禁止 Map/万能 Context/全局定位器藏复杂度。
- 中间层不用的依赖不得原样转发；子模块不得反查父页面/父控制器私有状态。

**数据基线**：本轮不做 schema 结构变更；`initialSchemaVersion` 提升为 21，删除 19→20→21 历史迁移、旧备份行转换、旧指纹构造、ZIP v2 解码与恢复页旧分支。`backupFormatVersion = 3` 仅接受当前库版本；旧格式明确拒绝且原文件与业务数据不变。目标导入、同步 v1、小组件外观 v2、DSH 能力协商、独立导入暂存库 v1 等仍在使用的协议必须保留。

**删除范围**：已无当前读写者的旧设置键/别名、动效别名、旧小组件偏好迁移、旧 UI 状态迁移、legacy parser、历史兼容 adapter/facade/bridge、被新实现替代的旧入口，连同调用方、测试、注释、设置入口、文案与文档一并删除。

**性能边界**：目录 100/500 节点只挂载可见窗口；历史分页保持现有 8 次 SELECT、151 行读取水平；备份导出改为一致快照逐项流式读取；聊天、长 Markdown、频繁切页、批量导入、附件恢复均保留可复测基线。

**明确不做**：不修改后端 9 个 Maven 模块与官网代码（只核对 API 契约）；不修改生成文件 `.g.dart` 的业务内容（仅通过 `dart run build_runner build` 重新生成）；不升级依赖；不提交、不推送、不发布、不清理真实数据库。

## 2.2 Interface Contracts

### C-SCHEMA@1: 1.0 数据库基线
- Provider / Consumers: T2 提供；T4、T5、T6、T7、T8、T10、T11、T12、T15 的数据层实现消费。Requirements: R1, R9
- Public surface (exact):
  - `class AppDatabase extends _$AppDatabase { @override int get schemaVersion => 21; static const int initialSchemaVersion = 21; }`，文件 `lib/data/local/app_database.dart`。
  - 26 张表及列保持当前定义，`lib/data/local/tables/*.dart` 不新增、不删除、不改名。
  - `MigrationStrategy.onUpgrade`: `from == 21` 时不做任何事；`from < 21` 抛 `StateError('不支持从 v$from 升级：v21 是 1.0 初始数据基座，请备份后重新安装')`；其它情况抛 `StateError('缺少 v$from → v$to 的数据库迁移')`。删除 `_migrateV19ToV20`、`_migrateV20ToV21` 及其常量。
- Ownership: T2 写 `lib/data/local/**`；其它任务不得修改 `app_database.dart` 或表定义。
- Failure semantics: 打开低于 v21 的库失败后原文件保持不变，不执行任何删表/重建。
- Interaction semantics / status: 新建库直接 `createAll + installAnalysisTriggers`；重开 v21 无迁移；`beforeOpen` 保留 `busy_timeout = 5000`、`foreign_keys = ON`；事务包装只对 `BEGIN` 竞争重试，正文/COMMIT 后绝不重放。READY

### C-EDIT@1: 任务编辑三态输入与幂等指纹
- Provider / Consumers: T4 提供；T14（表单）、T10（助手工具）、T8（助手编辑提案）、T15（同步副本）消费。Requirements: R2, R9
- Public surface (exact):
  - 在 `lib/domain/entities/mission_entities.dart` 增加：
    ```dart
    sealed class EditValue<T> {
      const EditValue();
      const factory EditValue.keep() = KeepValue<T>;
      const factory EditValue.clear() = ClearValue<T>;
      const factory EditValue.set(T value) = SetValue<T>;
    }
    final class KeepValue<T> extends EditValue<T> { const KeepValue(); }
    final class ClearValue<T> extends EditValue<T> { const ClearValue(); }
    final class SetValue<T> extends EditValue<T> { const SetValue(this.value); final T value; }

    class MissionEditInput {
      const MissionEditInput({
        required this.title,
        required this.objective,
        required this.scheduledDate,
        required this.plannedDurationMinutes,
        required this.timePolicy,
        this.fixedStartAt,
        this.content,
        this.verificationPolicy,
        this.verificationCriteria = const KeepValue<String>(),
        this.ownership = const KeepValue<MissionOwnership>(),
        this.description = const KeepValue<String>(),
        this.location = const KeepValue<String>(),
        this.why = const KeepValue<String>(),
        this.evidenceDeadlineAt = const KeepValue<DateTime>(),
        this.operationId,
      });
      final String title;
      final String objective;
      final String scheduledDate;
      final int plannedDurationMinutes;
      final TimePolicy timePolicy;
      final DateTime? fixedStartAt; // flexible 时必须为 null
      final ExecutionPlanContent? content; // null = 保留原执行方案
      final VerificationPolicy? verificationPolicy; // null = 保留原策略与截止
      final EditValue<String> verificationCriteria;
      final EditValue<MissionOwnership> ownership;
      final EditValue<String> description;
      final EditValue<String> location;
      final EditValue<String> why;
      final EditValue<DateTime> evidenceDeadlineAt;
      final String? operationId;
    }
    ```
  - `Future<void> MissionService.edit({required MissionDetail original, required MissionEditInput input})`（`lib/application/missions/mission_service.dart`）。
  - `Future<void> MissionRepository.edit({required MissionDetail original, required MissionEditInput input})`（`lib/domain/repositories/repositories.dart`），`DriftMissionRepository.edit` 与 `_MissionCommands.edit` 同签名（`lib/data/repositories/drift_mission_repository.dart`、`mission_commands.dart`）。
  - 指纹函数唯一：`String _editFingerprint(MissionDetail original, MissionEditInput input)`；使用 `operationId` 时 `kind == 'mission_edit'`、`entityId == original.mission.id`。
- Ownership: T4 写 `lib/domain/entities/mission_entities.dart`、`lib/domain/repositories/repositories.dart`、`lib/application/missions/mission_service.dart`、`lib/data/repositories/mission_commands.dart`、`drift_mission_repository.dart`、`mission_scheduling.dart`、`mission_execution.dart`、`mission_mapping.dart`、`mission_queries.dart`、`mission_evidence.dart`、`mission_maintenance.dart`、`drift_repository_support.dart`、`drift_mappers.dart`。T14 写 `lib/presentation/missions/form/**`；T10 写 `lib/application/assistant/assistant_tool_execution.dart`；T8 写 `lib/application/assistant/assistant_controller.dart` 中的编辑提案；T15 写 `lib/data/cloud/drift_mission_sync_replica.dart`。
- Failure semantics: 旧快照、已开始、已取消、任务不存在 → `MissionEditConflict`；结构非法 → `ArgumentError`；重复 `operationId` 且指纹不同 → `StateError('同一编辑身份已用于其他内容，请重新核对任务')`。任何失败不得产生部分写入。
- Interaction semantics: `KeepValue` 不写该列；`ClearValue` 写 null（文本先 trim，空串按 clear）；`SetValue` 写值。`verificationPolicy == null` 时 `evidenceDeadlineAt` 必须为 `KeepValue`，否则 `ArgumentError`；非 null 时按三态生效。`content == null` 保留 steps/notes；提供时整体替换。重复同 `operationId`+同指纹直接成功且不追加回执/事实。READY

### C-MISSION-SERVICE@1: 任务服务公开入口与创建契约
- Provider / Consumers: T4 提供；T7（导入构造 `MissionCreation`）、T10、T13、T14、T1（装配）消费。Requirements: R2, R3
- Public surface (exact): `MissionService` 现有公开方法除 `edit` 按 C-EDIT@1 外保持名称与语义：`create`、`prepareCreation`、`createPrepared`、`cancel`、`execute`、`reportExecution`、`completeHistory`、`findDetail`、`findDetailAndReconcile`、`findScheduledOn`、`refreshAfterExternalCommit`、`prepareMaintenance`、`applyMaintenance`、`submitEvidence`、`correctEvidence`、`skipOptionalEvidence`、`createTextEvidence`、`previewPlan`、`applyPlan`。
- `class MissionCreation { const MissionCreation({required this.mission, required this.schedule, required this.plan}); final Mission mission; final MissionScheduleRevision schedule; final ExecutionPlan plan; }` 与 `void validateMissionCreation(MissionCreation request)` 保持不变，文件 `lib/domain/entities/mission_entities.dart`。
- Ownership: T4 写 `lib/application/missions/**`（除 `mission_schedulers.dart` 由本任务一并负责）、`lib/domain/entities/mission_entities.dart`、`lib/domain/entities/execution_entities.dart`、`lib/domain/rules/execution_event_rules.dart`、`mission_misc_rules.dart`、`mission_history_summary_rules.dart`、`lib/data/repositories/**` 中任务相关文件（见 C-EDIT@1）。T7 只写导入规则与仓储；T13/T14 只调用服务。
- Failure semantics: 创建/编辑失败向调用方抛出原始异常；成功返回即三表事务已提交。表单与助手同一业务操作必须走同一 `MissionService` 入口，结果一致。
- Interaction semantics: 导入使用 `MissionCreation` 一次构造；表单创建复用 `prepareCreation` 稳定请求；助手工具使用 `operationId` 保证重复提交幂等。READY

### C-RESTORE@1: 备份恢复与工作区重建
- Provider / Consumers: T3 提供；T1 消费。Requirements: R1, R6
- Public surface (exact):
  ```dart
  abstract interface class BackupRestorer {
    Future<RestorePreview> prepareRestore(Uint8List bytes);
    Future<BackupRestoreResult> restore(RestorePreview preview, Set<BackupSection> selection);
  }
  class ManagedBackupService implements BackupExporter, BackupRestorer {
    const ManagedBackupService({required this.exporter, required this.restorer, required this.runRestore});
    final Future<BackupRestoreResult> Function(Future<BackupRestoreResult> Function()) runRestore;
  }
  ```
  文件 `lib/application/backup/backup_service.dart`；`backupFormatVersion = 3`，`RestorePreview.formatVersion` 只接受 3。
- Ownership: T3 写 `lib/application/backup/**`、`lib/data/backup/**`、`lib/presentation/me/data_backup_page.dart`、`backup_scope_page.dart`、`backup_restore_card.dart`、`restore_scope_page.dart`。T1 写 `lib/app.dart` 的 `_runRestore`、`_stopForRestore` 与 `_AppRuntime.reload`。
- Failure semantics: `prepareRestore` 校验失败时不得写库；`restore` 前 T1 必须等待 `_stopForRestore()` 完成；`BackupRestoreCommittedException` 表示业务数据已提交但本机资源失败，T1 不得重建工作区，必须提示 `backupRestoreCommittedMessage` 并要求重启；普通失败保留旧工作区。`RestorePreview` 只能消费一次，重复调用抛 `StateError('请重新选择备份并校验')`。
- Interaction semantics: 成功后 T1 通过 `runtime.reload()` 创建全新 `_AppServices`（新 `AppDatabase` 连接）；T3 不 import `app.dart`。READY

### C-IMPORT@1: 目标导入协议与原子提交
- Provider / Consumers: T4 提供 `MissionCreation`；T7 提供导入服务与仓储；T1 装配。Requirements: R3
- Public surface (exact): `GoalImportStage` 与 `GoalPackageRepository` 保持 `lib/domain/repositories/repositories.dart` 中现有方法签名不变；`GoalPackageRules.creation(...) → MissionCreation`；`GoalPackageImportService.prepare/recover/review/commit/discard/page/nodePaths` 保持现有签名；`DriftGoalPackageRepository.importPackage` 保持现有签名。
- Ownership: T7 写 `lib/domain/entities/goal_entities.dart`、`lib/domain/rules/goal_package_rules.dart`、`lib/application/goals/goal_package_import_service.dart`、`goal_package_parser.dart`、`goal_outline_parser.dart`、`goal_file_picker.dart`、`lib/data/goal_import/**`、`lib/data/repositories/drift_goal_package_repository.dart`、`lib/presentation/goals/form/goal_import_page.dart`、`goal_import_section.dart`、`goal_package_import_section.dart`、`test/fixtures/goal_import/**`、`test/application/goal_package_import_test.dart`、`test/presentation/goals/form/goal_package_import_flow_test.dart`。T4 不得修改这些文件。
- Failure semantics: 确认前业务库零写入；提交事务失败回滚整包并保留同一预览可重试；重复 `packageId` 返回原回执；内容哈希相同拒绝重复导入。
- Interaction semantics: `MissionCreation.schedule.revisionNumber == 1`；所有 id 由暂存阶段预分配；导入不写执行事件、材料、失败或取消。READY

### C-NAV@1: 语音设置定位意图
- Provider / Consumers: T14 提供；T1 消费。Requirements: R6, R7
- Public surface (exact):
  ```dart
  enum AssistantSettingsSection { general, speech }
  class AssistantSettingsPage extends StatefulWidget {
    const AssistantSettingsPage({super.key, required this.controller, this.pickAvatar, this.development, this.initialSection});
    final AssistantSettingsSection? initialSection;
  }
  ```
- Ownership: T14 写 `lib/presentation/assistant/settings/**`；T1 写 `lib/presentation/shell/app_shell.dart`。
- Failure semantics: `controller == null` 时 T1 显示现有提示，不崩溃；定位行不存在时停在页面顶部。
- Interaction semantics: `initialSection == AssistantSettingsSection.speech` 时页面在内容就绪后对 `Key('assistant-speech-settings-entry')` 执行一次 `Scrollable.ensureVisible`；T1 删除 `_revealVoiceSettingsRow` / `_findElementByKey` / `_voiceSettingsRowKey` / `_openingVoiceSettings`，不再轮询或递归扫描。READY

### C-ASSISTANT-API@1: 助手控制器公开边界
- Provider / Consumers: T8 提供；T9、T10、T1 消费。Requirements: R4
- Public surface (exact): 以当前 `lib/application/assistant/assistant_controller.dart` 中 `AssistantController` 的公开成员为冻结面：构造参数（可新增可选参数）、`ChangeNotifier`、以及页面已使用的公开动作 `send`/`sendMessage`、`stop`、`selectSession`、`newSession`、`openMissionReference`、`openGoalReference`、`clearReference`、`resolveUnknownOutcome`、`approveOperation`、`rejectOperation`、`saveConfiguration`、`loadModelCatalog` 等现有公开名称与语义。T8 可以删除私有字段、拆分 `_AssistantSessions` 的反向访问，但不得删除上述公开成员。
- Ownership: T8 写 `lib/application/assistant/assistant_controller.dart` 及其 `part`：`assistant_sessions.dart`、`assistant_configuration.dart`、`assistant_operations.dart`、`assistant_model_gateway.dart`、`assistant_recent_conversations.dart`，以及 `assistant_settings.dart`、`assistant_provider_catalog.dart`、`assistant_model_catalog.dart`、`assistant_ports.dart`、`assistant_media.dart`、`assistant_supervision.dart`、`proactive_orchestrator.dart`、`proactive_planner.dart`、`user_planning_profile.dart`、`lib/application/memory/**`、`lib/application/analysis/**`、`lib/data/analysis/**`、`lib/data/memory/**`、`lib/data/repositories/drift_memory_repository.dart`、`lib/domain/entities/proactive_inbox.dart`。T9 写 `lib/presentation/assistant/chat/assistant_page.dart` 及其 `part` 与 `lib/presentation/assistant/operations/**`、`shared/**`、`entry/**`；`lib/presentation/assistant/settings/**` 归 T14（其中 `development_mode_settings_page.dart` 归 T12）。T10 写 `assistant_tools.dart` 及 4 个 part、`assistant_tool_result.dart`、`context_tools.dart`、`assistant_schedule.dart`、`assistant_planning_scope.dart`、`assistant_goal_outline.dart`、`packages/agent_core/**`。
- Failure semantics: 页面不得访问 `controller._...`；控制器动作以 `errorMessage`/`userErrorMessage` 报告失败，不向 UI 抛未声明异常。
- Interaction semantics: 页面只保存焦点、选区、滚动、草稿等视图状态；会话日志/选择/模型配置/执行动作由 T8 的单一所有者维护。READY

### C-TOOL@1: 助手工具执行边界
- Provider / Consumers: T10 提供；T8 消费。Requirements: R4
- Public surface (exact): 保持当前 `AssistantTools` 公开成员：
  `AssistantTools({required UnifiedReader unifiedReader, required MissionService missions, required GoalService goals, required AssistantCallResolver resolveCall, List<AgentTool> extraTools = const [], MemoryService? memory, String Function()? userStatement, DateTime Function()? clock, String timeZone = defaultScheduleTimeZone, AssistantPlanningScope? planningScope, AssistantPlanningScope? Function()? resolvePlanningScope, void Function(String goalId)? onGoalOutlineCreated})`；
  `List<AgentTool> get tools`、`bool isWriteTool(String name)`、`AssistantPlanningScope? get planningScope`、`Future<PreparedToolCall> prepare(...)`、`Future<ToolOutput?> recoverOutcome({required String toolName, required String idempotencyKey, required Map<String,Object?> input})`、`Future<List<ScheduleConflict>> previewPlan(PreparedToolCall prepared)`、`Future<ToolOutput> applyPreparedPlan(String callId, Map<String, Object?> input, {String? sessionId})`。
- Ownership: T10 写 `lib/application/assistant/assistant_tools.dart`、`assistant_tool_catalog.dart`、`assistant_tool_preparation.dart`、`assistant_tool_queries.dart`、`assistant_tool_execution.dart`、`assistant_tool_result.dart`、`context_tools.dart`、`assistant_schedule.dart`、`assistant_planning_scope.dart`、`assistant_goal_outline.dart`、`packages/agent_core/**`、`test/application/assistant/tool*_test.dart`。T8 只调用公开成员。
- Failure semantics: 开始记录落盘失败不得执行工具；结果未知时 `recoverOutcome` 先查 `OperationReceipt`，查不到返回 null；禁止盲目重放；所有写工具使用 `operationId = idempotencyKey`（`'${session.id}:$callId'`）。
- Interaction semantics: `prepare` 形成原任务/规划范围快照；`applyPreparedPlan` 只能消费同一 `PreparedToolCall` 实例的 `snapshot`，不得信任调用时重新读取的可变状态。READY

### C-DEV-API@1: 开发模式控制器公开边界
- Provider / Consumers: T11 提供；T12 消费。Requirements: R5
- Public surface (exact): 以当前 `DevelopmentModeController`（`lib/application/assistant/development_mode_controller.dart`）的公开成员为冻结面；T11 只允许删除私有字段/私有方法、增加私有实现和可选构造参数。公开 getter/action 名称保持：连接状态、`connect`/`disconnect`、会话列表/选择/新建、`send`、`stop`、审批动作、模型目录/同步、工作区动作、`ChangeNotifier`。T12 只调用公开成员。
- Ownership: T11 写 `lib/application/assistant/development_mode_controller.dart`、`development_mode_controller_model_sync.dart`、`development_model_sync.dart`、`development_session_features.dart`、`development_workbench.dart`、`development_compatibility.dart`、`development_runtime.dart`。T12 写 `lib/presentation/assistant/chat/development_*.dart`、`assistant_page_development.dart`、`lib/presentation/assistant/workbench/**`、`desktop/**`、`lib/presentation/assistant/settings/development_mode_settings_page.dart`、`lib/data/assistant/**`、`lib/application/notifications/**`、`lib/data/notifications/**`、`lib/application/usage/**`、`lib/data/usage/**`、`lib/data/speech/**`、`lib/application/assistant/assistant_speech.dart`、`android/**`（平台桥相关）、`windows/**`（平台桥相关）、`packages/dsh_client/**`（仅已证实集成修复）。
- Failure semantics: 旧连接返回结果必须校验会话代次后丢弃；取消/超时/传输错误不得写入新会话；工作区切换时先停旧工作区。
- Interaction semantics: 连接、工作区、激活、会话代次、模型同步、审批各自独立事实与有效期；页面只消费状态并调用动作。READY

### C-THEME@1: 设计令牌与响应式布局
- Provider / Consumers: T14 提供；T1、T3、T6、T9、T12、T13 消费。Requirements: R7
- Public surface (exact): 保持 `lib/core/theme/colors.dart` 的 `context.appColors` 与 `AppColors` 字段；`lib/core/theme/app_tokens.dart` 的 `AppMetrics`、`AppMotion`、`AppTypography`；`lib/core/layout/app_layout.dart` 的 `AppLayout`；`lib/presentation/widgets/adaptive_columns.dart` 的 `AdaptiveColumns`、`AdaptiveColumnsFlow`；`lib/presentation/widgets/app_chrome.dart` 的 `pageContentMaxWidth`。
- Ownership: T14 写 `lib/core/theme/**`、`lib/core/layout/**`、`lib/core/brand/**`、`lib/presentation/theme/**`、`lib/presentation/widgets/**`。其它任务不得修改这些文件，只能消费。
- Failure semantics: 无令牌可用时不得自造裸色值/裸字号；确需新增令牌由 T14 在本轮补充并同步所有使用方。
- Interaction semantics: 页面内容 100% 可用宽度；宽屏用 `AdaptiveColumns` 多列；设置页 `useDashboardWidthWhenFullScreen=false` 保留 `settingsMaxWidth`；表单双列按面板 560 判定。READY

### C-SYNC@1: 同步 v1 契约保持
- Provider / Consumers: T15 提供；T4 消费（经 `MissionRepository` 接口）。Requirements: R8
- Public surface (exact): `MissionSyncService.sync(String token)`、`MissionSyncRemote`、`MissionSyncReplica` 现有签名保持；`DriftMissionSyncReplica` 写回时调用 `MissionRepository.edit({required MissionDetail original, required MissionEditInput input})`，`operationId = 'sync:${mission.id}:${revision}'`。
- Ownership: T15 写 `lib/application/cloud/**`、`lib/data/cloud/**`；T4 只提供仓储接口。
- Failure semantics: 冲突保留本机并计入 conflicts；未确认写入不覆盖；token 原文不落盘；日志脱敏。
- Interaction semantics: 同步只处理未执行的自选计划（可含未执行即取消）；固定排期、强制材料、执行事件、材料/记录/附件、目标关联、撤销归档不进入 v1。READY

### C-PORTS@1: 平台端口契约与实现分离
- Provider / Consumers: T15 提供；T1 装配；T3、T8、T9、T12、T14 消费。Requirements: R8, R9
- Public surface (exact):
  - 新增 `lib/application/platform/platform_ports.dart`：
    ```dart
    class PlatformPorts {
      const PlatformPorts({required this.attachments, required this.backupFiles, required this.speechModels, required this.todayWidgetAppearance, required this.usageWidgetAppearance});
      final AssistantAttachmentPicker attachments;
      final BackupFilePicker backupFiles;
      final SpeechModelStore speechModels;
      final TodayWidgetAppearanceStore todayWidgetAppearance;
      final UsageWidgetAppearanceStore usageWidgetAppearance;
    }
    class PlatformPortsScope extends InheritedWidget {
      const PlatformPortsScope({super.key, required this.ports, required super.child});
      final PlatformPorts ports;
      static PlatformPorts of(BuildContext context);
      @override bool updateShouldNotify(PlatformPortsScope oldWidget);
    }
    ```
  - `lib/application/platform/assistant_attachment_picker.dart` 只定义 `abstract interface class AssistantAttachmentPicker`，方法为 `Future<AssistantAttachment?> pickImage({String confirmButtonText = '添加到对话', Future<AssistantAttachment?> Function(String name, Uint8List bytes)? onOversizedImage})`、`Future<List<AssistantAttachment>> pickAttachments({required bool image, int maxCount = AssistantAttachment.maxCount, String confirmButtonText = '添加到对话', Future<AssistantAttachment?> Function(String name, Uint8List bytes)? onOversizedImage})`、`Future<List<({String name, Uint8List bytes})>> pickDevelopmentFiles({int maxCount = AssistantAttachment.maxCount, int maxFileBytes = 20 * 1024 * 1024, String confirmButtonText = '添加到对话'})`。
  - `lib/application/platform/backup_file_picker.dart` 只定义 `typedef BackupFileSource = PickedFileSource` 与 `abstract interface class BackupFilePicker { Future<BackupFileSource?> pickBackupFileSource(); }`；`PickedFileSource` 纯类型移到 `lib/application/platform/file_source.dart`。
  - `lib/application/platform/speech_model_store.dart` 只定义 `SpeechModelStore`、`LocalSpeechBackend` 纯契约（声明位置从 `lib/data/speech/local_speech_types.dart` 移入 application，成员名与签名保持不变）。
  - `lib/application/platform/today_widget_appearance.dart` 与 `usage_widget_appearance.dart` 只定义外观模型、枚举、Limits、读取/保存/预览结果与 `TodayWidgetAppearanceStore` / `UsageWidgetAppearanceStore` 抽象端口；具体通道实现留在 `lib/data/settings/*`。
  - 五个 application 文件禁止 `import`/`export` 任何 `lib/data/**`。
- Ownership: T15 写 `lib/application/platform/**`、`lib/data/platform/**`、`lib/data/assistant/assistant_attachment_picker.dart`、`lib/data/backup/backup_file_picker.dart`、`lib/data/speech/**`、`lib/data/settings/today_widget_appearance.dart`、`lib/data/settings/usage_widget_appearance.dart`。T1 写装配注入 `PlatformPorts`；T3 写 `backup_restore_card.dart` 调用；T9 写 `assistant_composer.dart` 调用；T14 写 `assistant_settings_page.dart`、`assistant_speech_settings_page.dart` 与小组件外观页调用；T12 写 `assistant_page_development.dart` 与 `configured_assistant_speech.dart` 调用。
- Failure semantics: 未安装 `PlatformPortsScope` 时 `PlatformPorts.of(context)` 抛 `StateError('PlatformPorts 未装配')`；端口实现失败按现有异常语义传播。
- Interaction semantics: 所有页面通过 `PlatformPortsScope.of(context)` 或构造参数获取端口，不直接 import `data`；具体实现只在 `lib/app_services.dart` 构造。READY

### C-TEST@1: 分层约束与测试基础设施
- Provider / Consumers: T16 提供；全部任务消费。Requirements: R8, R9
- Public surface (exact): `test/core/presentation_layering_test.dart` 中 `facadeExports` 必须为空集合，并断言：`application` 不依赖 `presentation`、不 `export` 任何 `data`；`data` 不依赖 `presentation` 或 `core/theme`；`presentation` 不直接依赖 `data`；`domain` 纯 Dart。
- `test/fixtures/goal_import/课标试运行.goal-package.v1.json`、`test/fixtures/goal_import/仅大纲.goal-outline.v1.json` 必须存在且满足 R3 数量。
- `test/performance/project_performance_audit_test.dart` 使用明确就绪条件，禁止无限等待。
- Ownership: T16 写 `test/core/presentation_layering_test.dart`、`test/support/**`、`test/performance/**`、`test_driver/**`、`integration_test/**`、`tool/**`、`docs/运维/**`、`docs/开发/开发约定.md`。其它 `test/**` 按模块归属写入，见 task.md 写集。
- Failure semantics: 分层测试失败即失败，不扩大例外集；性能测试不得降低阈值掩盖退化。
- Interaction semantics: 各模块测试文件由各自任务写；T16 只写跨模块基础设施与性能套件。READY

### C-BACKUP-FORMAT@1: 备份格式 v3 基线
- Provider / Consumers: T3 提供；T1、T15 消费。Requirements: R1
- Public surface (exact): `const backupFormatVersion = 3;` `BackupManifestV3` 保持 `lib/data/backup/backup_manifest.dart`；`prepareBackupArchive({required AppDatabase database, required Uint8List bytes})` 只接受 v3；删除 `lib/data/backup/backup_archive.dart`（v2 解码入口）及其调用；`RestorePreview.formatVersion` 只能为 3。
- Ownership: T3 写 `lib/data/backup/**`、`lib/application/backup/**`、备份页面。
- Failure semantics: 非 v3 包在解析阶段抛出明确 `FormatException`/`StateError`，不写目标库；旧文件保持原样。
- Interaction semantics: `BackupManifestV3` 的条目白名单、单条目/总量大小与校验值约束保持；分区选择、凭据排除、本机队列排除、快照指纹、附件换键、预览后冲突、提交前回滚、提交后资源部分失败与工作区重建保持。READY
## 2.3 Service Interaction Matrix & Open Decisions

| Caller | Callee | Method | Transaction boundary | Lock order | Idempotency |
| ------ | ------ | ------ | -------------------- | ---------- | ----------- |
| T1 App 装配 | T3 BackupRestorer | `ManagedBackupService.restore(preview, selection)` → `runRestore` | 恢复器自持分段事务；调用前 T1 已释放旧工作区 | 先停外部入口/后台写入 → AttachmentCoordinator 串行 → 目标库写事务 | `RestorePreview` 一次性；重复消费抛 StateError |
| T1 App 装配 | T8 AssistantController | 构造/释放、生命周期回调 | 无事务 | 先创建依赖服务，再创建控制器；释放时先停再释放 | 无（生命周期唯一） |
| T1 App 装配 | T11 DevelopmentModeController | 构造/释放、前后台切换 | 无事务 | 与 AssistantController 同序 | 会话代次内部隔离 |
| T1 AppShell | T14 AssistantSettingsPage | `initialSection` 构造参数与一次性滚动 | 无事务 | 无 | 每次打开只定位一次 |
| T8 Controller | T10 AssistantTools | `prepare` → `applyPreparedPlan` / `recoverOutcome` | 每次写操作在 MissionService/GoalService 内单事务 | `prepare` 只读；`applyPreparedPlan` 先写锁再重读后写 | `operationId = '${session.id}:$callId'` |
| T10 Tools | T4 MissionService | `edit` / `createPrepared` / `execute` / `cancel` / `submitEvidence` | 服务调用仓储单事务（任务写锁 + 回执同事务） | 按 `missionId` 写锁；维护类全局写锁不得与单任务写锁反向获取 | `operationId`/`operationId` 指纹；重复同指纹 no-op |
| T10 Tools | T6 GoalService | `create` / `updateGoal` / `createNode` / `updateNode` | 目标仓储单事务 | 按 `goalId` 写锁 | `operationId` |
| T7 导入 | T4 MissionCreation 类型 | `GoalPackageRules.creation` | 仅构造，不写库 | 无 | 预览对象复用；重复提交按 packageId 回执 |
| T7 导入仓储 | T2 AppDatabase | `importPackage` 单事务 | 单事务写 Goal/Node/Mission/Plan/Schedule/Receipt | 全局导入写锁 → 目标/任务表写入（不与单任务写锁交叉） | `packageId + hash` 回执；内容哈希查重 |
| T15 同步副本 | T4 MissionRepository | `edit(original, MissionEditInput)` | 同步事务内重读版本后写 | 按 `missionId` 写锁 | `operationId = 'sync:${missionId}:${revision}'` |
| T13/T14 页面 | T4 MissionService | 查询与命令 | 查询只读；命令单事务 | 页面不持锁；写锁由仓储获取 | 页面重复点击使用稳定 `operationId` |
| T3 备份导出 | T2 AppDatabase | `transaction` 捕获快照 | 单事务捕获行/会话/附件引用，事务外编码 | 只读事务 → AttachmentCoordinator → ZIP 写出 | 快照指纹；导出只读 |
| T9 页面 | T8 AssistantController | 公开动作 | 无事务（控制器内部编排） | 无 | 会话代次 + 操作回执 |
| T12 视图 | T11 DevelopmentModeController | 公开动作 | 无事务 | 无 | 会话代次 + 请求 id |

**Open Decisions**：无。所有跨任务契约均已在 §2.2 冻结为 READY；实现过程中如发现契约缺口，由 Leader 修订并同步受影响任务，不允许自行以读取对端实现替代契约。