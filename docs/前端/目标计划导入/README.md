# 目标计划导入架构

> 把外部 JSON 目标包流式解析、校验、暂存为草稿，用户确认后在同一事务内原子创建目标、节点树与已排期任务；确认前不写正式业务库。

## 目录

| 文档 | 内容 |
|---|---|
| [协议与校验](协议与校验.md) | 两条 JSON 协议的字段与类型、版本策略、`GoalImportLimits` 上限、必填/范围/引用完整性校验、错误报告结构 |
| [暂存事务与规模](暂存事务与规模.md) | 独立暂存库与作业状态机、内存暂存与分批、原子导入事务与回滚、批量上限、幂等去重、失败恢复 |

## 模块职责

负责：

- 流式读取用户选取或粘贴的 JSON（`GoalFilePicker` / `GoalImportSource`），解析后落盘到独立暂存库，形成一份可恢复的导入草稿。
- 完整协议校验、默认值展开、预览统计、幂等回执与内容查重。
- 用户确认后，在**一次**业务库事务内创建 `Goal`、`GoalNode` 树、`Mission`、`ExecutionPlan`、`MissionScheduleRevision`（`revisionNumber=1`）与 `ImportReceipt`。

不负责：

- 任务执行与事实：不写 START/END 事件、材料、失败或取消；导入只建"计划"，执行仍由真实操作产生。
- 目标的日常管理（展开、进度、单节点建任务、归档、同级调序）；本模块只负责"从文件创建"，日常 CRUD 见 [goal_service.dart](../../../missionbook-flutter/lib/application/goals/goal_service.dart)。
- 调度：FIXED 任务落在当前时段且允许自动开始时，提交后既有调度器可能立即 START，不在导入内触发。

端与边界：仅 Flutter 客户端（application / data / domain / presentation 四层）。无独立后端服务；暂存库与正式业务库都是本机 Drift/SQLite，二者物理分离。

## 文件地图

**application/goals（编排与解析）**

| 文件 | 职责 |
|---|---|
| [goal_package_import_service.dart](../../../missionbook-flutter/lib/application/goals/goal_package_import_service.dart) | 编排：流读 → 暂存 → 校验 → 预览 → 复核 → 提交；含 `prepare`/`recover`/`review`/`commit`/`discard`/`page`/`nodePaths`，确认前零写业务库 |
| [goal_package_parser.dart](../../../missionbook-flutter/lib/application/goals/goal_package_parser.dart) | 逐块 JSON 解析，不建整包 AST，只保留单条 NODE/MISSION；强制字段集合与规模上限 |
| [goal_outline_parser.dart](../../../missionbook-flutter/lib/application/goals/goal_outline_parser.dart) | 仅大纲 v1 内存严格解析（2 MiB / 500 节点 / `maxGoalNodeDepth` 层） |
| [goal_file_picker.dart](../../../missionbook-flutter/lib/application/goals/goal_file_picker.dart) | `GoalFilePicker` 契约，返回可流读的 `GoalImportSource` |
| [goal_service.dart](../../../missionbook-flutter/lib/application/goals/goal_service.dart) | 目标管理入口；暴露可空 `packages`（`GoalPackageImportService`）与 `pickImportSource`/`pickOutlineText`，大纲经 `prepareOutlineImport` + `importOutline` 提交 |

**domain（协议规则与实体）**

| 文件 | 职责 |
|---|---|
| [goal_package_rules.dart](../../../missionbook-flutter/lib/domain/rules/goal_package_rules.dart) | 协议校验与默认值展开；`validateRoot`/`validateNode`/`resolveMission`/`creation`；不写库、不判定可执行性 |
| [goal_entities.dart](../../../missionbook-flutter/lib/domain/entities/goal_entities.dart) | `GoalImportLimits`、`GoalImportEntry`、`GoalImportPreview`、`GoalImportSource`、`GoalImportOptions`、`GoalImportException`、`GoalImportCancellation` 及大纲导入实体 |
| [repositories.dart](../../../missionbook-flutter/lib/domain/repositories/repositories.dart) | `GoalImportStage` 暂存边界与 `GoalPackageRepository` 回执/查重/复核/导入契约 |

**data（暂存、仓储与表）**

| 文件 | 职责 |
|---|---|
| [goal_import/goal_import_database.dart](../../../missionbook-flutter/lib/data/goal_import/goal_import_database.dart) | 独立持久暂存库 `mission_book_goal_import`：单作业、分页、封存与体积预算 |
| [goal_import/goal_file_picker.dart](../../../missionbook-flutter/lib/data/goal_import/goal_file_picker.dart) | 平台文件选择器实现（限 `.json`、`fileBytes` 上限） |
| [repositories/drift_goal_package_repository.dart](../../../missionbook-flutter/lib/data/repositories/drift_goal_package_repository.dart) | 业务库写锁内重查回执与排期，目标/节点/任务/回执单事务提交 |
| [local/tables/goal_tables.dart](../../../missionbook-flutter/lib/data/local/tables/goal_tables.dart) | `Goals`、`GoalNodes`、`ImportReceipts` 表结构 |
| [local/tables/mission_tables.dart](../../../missionbook-flutter/lib/data/local/tables/mission_tables.dart) | `Missions`、`ExecutionPlans`、`MissionScheduleRevisions` 表（导入落库目标） |

**装配与 UI**

| 文件 | 职责 |
|---|---|
| [app_services.dart](../../../missionbook-flutter/lib/app_services.dart) | 装配 `GoalPackageImportService(stage: GoalImportDatabase(), repository: DriftGoalPackageRepository(_database), onCommitted: ...)` 并注入 `GoalService.packages` |
| [presentation/goals/form/goal_import_page.dart](../../../missionbook-flutter/lib/presentation/goals/form/goal_import_page.dart) / [goal_import_section.dart](../../../missionbook-flutter/lib/presentation/goals/form/goal_import_section.dart) | 导入工作区入口：原位粘贴/选文件、预览、确认；大纲本地处理，目标包委托下一行 |
| [presentation/goals/form/goal_package_import_section.dart](../../../missionbook-flutter/lib/presentation/goals/form/goal_package_import_section.dart) | 目标包 UI：`prepare → preview → review → commit`、导入选项与分页预览、草稿恢复 |

## 数据流概览

仅大纲（小文件，内存解析）：

```text
GoalImportSection
  → GoalOutlineParser.parseText/parseBytes（2 MiB / 500 节点 / 12 层）
  → GoalOutlineImport 树预览 → 用户确认 → GoalService.prepareOutlineImport → GoalOutlineCreation
  → GoalService.importOutline → GoalRepository 单事务创建 Goal + GoalNode（不建任务）
```

完整目标包（万级任务，流读 + 磁盘暂存）：

```text
选文件/粘贴 → GoalImportSource（流，不预分配整包字节）
  → GoalPackageImportService.prepare
    → GoalImportDatabase.begin（独立暂存库，READING）
    → 65536B 块流读 → GoalPackageParser.add（字段/规模上限）→ stage.append（≤100/批）
    → parser.finish → GoalPackageRules.validateRoot → stage.setRoot（VALIDATING）
    → 按源序分页，validateNode 检查重复键，同时向 payloadHash 和 contentHash 写入规范 JSON，后者排除 packageId
    → repository.receipt（packageId 幂等）→ 分页 resolveMission + creation → stage.resolveBatch
    → repository.duplicateContent（内容查重）→ stage.seal（READY）→ GoalImportPreview
  → 用户选项 → service.review → repository.review（截止/过期/自动开始/冲突）
  → service.commit → repository.importPackage
    → AppDatabase.transaction → 写锁 → 重查 receipt → assertReady → 预览一致性
    → Goal → 分页 GoalNode → 分页 Mission/ExecutionPlan/Schedule → 最终复核 → ImportReceipt
    → onCommitted 刷新目标/任务 → stage.discard
```

字段与校验细节见[协议与校验](协议与校验.md)；暂存库、状态机、原子事务、回执去重、复核门槛与恢复见[暂存事务与规模](暂存事务与规模.md)。
节点在解析器进入对象时按前序编号。摘要按编号分页，栈只保存尚未闭合的祖先。当前节点字段中 children 按 ASCII 排第一，扩展协议时需同步核对规范字段顺序。普通创建、大纲及计划导入共用 newGoalRow 和 newNodeRow。
