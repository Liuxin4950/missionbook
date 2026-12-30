# 任务与材料架构

> 应用服务表达意图，任务仓储在同一数据库连接内统一提供查询、命令、材料与排期能力，所有写入先取写锁、重读事实再原子提交。

## 目录

| 文档 | 内容 |
| --- | --- |
| [调度与执行事务](调度与执行事务.md) | 任务调度规则、阶段状态机与派生、执行/报告事务边界、失败恢复 |
| [跨日待安排任务](跨日待安排任务.md) | 逾期自选任务只读查询、今天页入口与主动跟进边界 |
| [记录独立维护与材料快照](记录独立维护与材料快照.md) | 记录独立维护机制、材料快照的生成/绑定/引用与清理 |

## 模块职责

记录转材料由提交事务返回 `RecordEvidenceReceipt`。幂等回执保存真实 `evidenceId` 和提交时的截止状态，避免撤回后重交时根据来源编号猜测材料编号。

负责：任务的创建、编辑、取消、执行（开始/暂停/继续/延长/停止/结束）、补记、材料提交与修正、排期版本、批量维护与撤销归档，以及上述链路涉及的领域规则和持久化。任务的阶段是**派生结果**，由完整事实即时计算，不落库。

不负责：目标/节点的树结构与导入（见目标相关文档）、独立记录的内容与归属管理本身（本模块只处理“记录作为任务材料”的引用与快照）、AI 总结的内容生成（只读取材料快照）、数据备份与远端同步（各自独立模块）。

边界：任务、目标和记录的纯查询经服务的 `reader` 访问只读契约，写入和截止补算由服务协调；领域规则不依赖 Flutter 或 Drift；数据层 `DriftMissionRepository` 是唯一任务仓储实现。查询、命令、执行、排期、材料和维护在六个私有 mixin 中直接实现接口，共用同一连接与写锁。

## 文件地图

**领域层（`lib/domain/`）**

| 文件 | 职责 |
| --- | --- |
| [entities/mission_entities.dart](../../../missionbook-flutter/lib/domain/entities/mission_entities.dart) | `Mission`、`MissionScheduleRevision`、`MissionPhase` 枚举、`MissionDetail`、`ScheduleProposal`、`OperationReceiptInfo` 等 |
| [entities/execution_entities.dart](../../../missionbook-flutter/lib/domain/entities/execution_entities.dart) | `ExecutionCommand`、`ExecutionEvent`、`ExecutionPlan`、`FailureRecord`、`UserExecutionReport` |
| [entities/record_entities.dart](../../../missionbook-flutter/lib/domain/entities/record_entities.dart) | `RecordDraft`、`SavedRecord`、`Evidence`/`EvidenceDraft`/`EvidenceSubmission`、`AnalysisScope` |
| [rules/execution_event_rules.dart](../../../missionbook-flutter/lib/domain/rules/execution_event_rules.dart) | 事件校验、时间线重放、`deriveMissionPhase`/`derivePreEndMissionPhase`、`calculateExecutionTimes` |
| [rules/mission_misc_rules.dart](../../../missionbook-flutter/lib/domain/rules/mission_misc_rules.dart) | 创建/排期校验、计划冲突、`missionAttention`、`fixedTimeSlotEnd`、补记资格 |
| [rules/mission_history_summary_rules.dart](../../../missionbook-flutter/lib/domain/rules/mission_history_summary_rules.dart) | 有效报告、完成日期、累计统计与活跃周汇总 |
| [rules/record_rules.dart](../../../missionbook-flutter/lib/domain/rules/record_rules.dart) | 内容字段校验、材料要求校验、节点状态与目标进度 |
| [repositories/repositories.dart](../../../missionbook-flutter/lib/domain/repositories/repositories.dart) | `MissionRepository`、`MissionEvidenceRepository` 两项契约，含 `MissionReader.findOverdueSummary` / `findOverdueFlexible` 批量逾期读取。记录只依赖材料能力，任务服务在编译期获得完整能力 |

**应用层（`lib/application/`）**

| 文件 | 职责 |
| --- | --- |
| [missions/mission_service.dart](../../../missionbook-flutter/lib/application/missions/mission_service.dart) | 任务业务入口：准备/执行命令、补记、编辑、取消、材料、查询与维护提案；纯查询与显式维护分名 |
| [missions/mission_schedulers.dart](../../../missionbook-flutter/lib/application/missions/mission_schedulers.dart) | `PlannedMissionScheduler`（计划到点）与 `EvidenceDeadlineScheduler`（材料截止）及任务投影 |
| [records/record_service.dart](../../../missionbook-flutter/lib/application/records/record_service.dart) | 记录内容与归属入口，委托材料提交；与任务共用附件协调器 |
| [attachments/attachment_coordinator.dart](../../../missionbook-flutter/lib/application/attachments/attachment_coordinator.dart) | 记录与材料共用的附件准备、引用校验、草稿清理与提交互斥 |

**数据层（`lib/data/`）**

| 文件 | 职责 |
| --- | --- |
| [local/app_database.dart](../../../missionbook-flutter/lib/data/local/app_database.dart) | 连接、`schemaVersion = 22`、旧版拒绝打开、BUSY 重试事务包装 |
| [local/tables/mission_tables.dart](../../../missionbook-flutter/lib/data/local/tables/mission_tables.dart) | 任务六表：`missions`、`mission_schedule_revisions`、`execution_plans`、`execution_events`、`failure_records`、`evidence_records` |
| [repositories/drift_mission_repository.dart](../../../missionbook-flutter/lib/data/repositories/drift_mission_repository.dart) | 仓储外观：连接、`clock`、`_acquireWrite`/`_acquireGlobalWrite`，组合各业务方法 |
| [repositories/mission_queries.dart](../../../missionbook-flutter/lib/data/repositories/mission_queries.dart) | 查询装配、`findDetail`、分页、统计事实、候选筛选 |
| [repositories/mission_commands.dart](../../../missionbook-flutter/lib/data/repositories/mission_commands.dart) | 创建、编辑、取消、归属与编辑回执 |
| [repositories/mission_scheduling.dart](../../../missionbook-flutter/lib/data/repositories/mission_scheduling.dart) | 自动开始/停止、整份计划提案的事务提交 |
| [repositories/mission_execution.dart](../../../missionbook-flutter/lib/data/repositories/mission_execution.dart) | 执行事件、历史补记、执行报告事务 |
| [repositories/mission_evidence.dart](../../../missionbook-flutter/lib/data/repositories/mission_evidence.dart) | 材料提交、记录关联、修正与截止补算 |
| [repositories/mission_maintenance.dart](../../../missionbook-flutter/lib/data/repositories/mission_maintenance.dart) | 取消/删除/重置与撤销归档事务 |
| [repositories/mission_mapping.dart](../../../missionbook-flutter/lib/data/repositories/mission_mapping.dart) | 数据库行与领域对象的双向映射 |
| [repositories/drift_record_repository.dart](../../../missionbook-flutter/lib/data/repositories/drift_record_repository.dart) | 独立记录的内容、归属与分页读取 |

## 数据流概览

```text
MissionService.prepareCreation → createPrepared / edit / cancel
  → DriftMissionRepository.create(MissionCreation) / edit / cancel 事务：取写锁 → 重读/校验 → 写 missions + 排期 + 方案

MissionDetail.phase = deriveMissionPhase(mission, events, failures, evidence, schedule)
  ├─ _replayExecutionHistory：校验并推演 start/pause/resume/extend/stop/end
  └─ 结合失败 / 材料 / 放弃事实 → 七态 MissionPhase（不入库，每次查询重算）

执行：ExecutionCommand → execute 事务 → execution_events(+failure_records / 超时材料失败)
报告/补记：reconcileScheduledEnds（独立 STOP）→ reportExecution / completeHistory 事务

材料：RecordService.useAsMaterial / submitEvidence
  → evidence_records 内容快照（submissionId 批次、supersedes 修正链）→ 阶段与评价重算

附件：AttachmentCoordinator 串行化准备/提交/清理，引用集合 = records ∪ evidence_records ∪ 撤销归档
```

## 任务读取与写入

固定开始与材料截止共用 [时分输入](../../../missionbook-flutter/lib/presentation/missions/form/mission_schedule_fields.dart)，保存时与助手单任务、整份计划共用 `missionInstant`，拒绝不存在的本地时刻，编辑时钟面未变则保留原秒数与时区偏移。表单重试复用一份 `MissionCreation`，同步和计划提交使用同一个仓储入口。编辑先解析保留、清空和替换意图，再在写锁内检查操作回执、当前阶段与旧快照。相同毫秒内的修改仍需比较实际字段。

归属选择联查活跃目标和节点，批量装配已有任务时按页查询缺少的目标，保留已归档路径。助手按页批量读取详情与最新分析，复盘只查有 END 的任务分析，按 END 的实报结果区分已完成和未完成。

今天页把已加载日期、分组与跨日待补材料一起替换。新请求使旧结果失效，切换日期期间旧卡片不可操作。历史分页统一处理刷新与追加，失败保留上次成功的数据。逾期「待重新安排」摘要有界读取，展开才分页载入任务条目。详情和列表按任务阶段决定是否进入执行页。

逾期自选任务仍是原任务，只通过 `MissionAttention.overdue` 派生并由仓储按当前排期批量查询；今天页独立显示，按需分页，不计入今天负荷。编辑、补做和补记复用任务现有入口。无模型时依旧可处理。

批量维护按任务编号排序，每 200 个编号分表读取快照，表内按行编号排序。执行时在写锁内重算指纹，撤销归档直接采用本次复核快照。

表单、计划包和同步下载通过 MissionCreation 绑定任务、首版排期与方案。表单检查保存结果与仓储幂等重试共用 matchesSavedCreation。助手恢复没有首次提交时刻，使用 matchesCreation 核对业务内容。单任务和列表复用任务详情装配，联表已读取的排期与方案直接复用。日期键由 calendarDate 生成，调用方先选择业务时区。

[日周时间表](../../../missionbook-flutter/lib/presentation/missions/all/timetable_layout.dart) 共用时段裁切与重叠分组。固定任务计入已保存的加时，隐藏的固定任务仍可与可见任务冲突。自选任务实际时段仅参与排布。全部任务列表按日期一次分组，周视图先算区间再分配到各日。今天页的来源仍按排期日期查询。

日周时间表、今天日程、实时状态和执行页共用 VisibleClockState 管理前后台与页面可见性。今天日程仅在分钟或时段边界变化时触发时钟重绘，执行页恢复时另外重读业务事实。

### 执行快照与报告

详情页使用最近一次成功读取的 MissionActionController.detail 展示任务和准备命令。刷新期间暂停开始操作，切换任务后旧查询不能替换新快照。执行页的报告保留打开时的任务快照与专注时长，END 从该快照准备。原时间线紧接一个 STOP 时更新确认依据，外部恢复、结束或撤销后保留草稿并要求用户重新核对。同一个 STOP 选择稍后确认后，普通刷新不会重开报告。

MissionDetail.timesAt 首次使用时汇总当前不可变事件列表，此后只按传入时刻更新未结束区间。暂停、固定时段上限、系统时间回拨和 STOP 优先冻结均由 execution_event_rules.dart 处理。任务列表、执行页、记录页、通知及助手共用该计算。

### 执行页与报告页的材料入口

执行中不在本页堆材料：执行页只保留 [RecordsEntry](../../../missionbook-flutter/lib/presentation/records/list/records_page.dart) 的「添加记录或附件」入口，点进记录页新增记录或附件。报告确认态与结束后的工作区共用同一个 [MissionEvidenceSection](../../../missionbook-flutter/lib/presentation/missions/evidence/mission_evidence_section.dart) 实例（同一 GlobalKey，草稿跨形态保留）：报告确认页对必选与自报任务常开，可选材料仍由「提交文本或图片」选择后展开，「确认结束」先提交草稿再写 END；材料区右上角可收起，草稿保留并在入口行提示「有未提交的草稿」，展开态与收起态同为标准卡片表面。报告页的离开守卫与返回拦截都先确认材料草稿。

草稿与正式材料都按内容高度流入 [AdaptiveColumns](../../../missionbook-flutter/lib/presentation/widgets/adaptive_columns.dart) 的 masonry（宽屏最多 3 列，列数不超过卡片数），不再一条占一整行；超过 3 条默认只显示前 3 条并给出「展开全部 N 份」，新添加的草稿与刚提交的材料会自动展开，避免刚做的操作被折叠藏起来。

正式材料卡片以内容为主：图片预览按自身宽高比收紧（高度不超过 180/120，宽度不超过卡片），不再用整行空框包住小图；修正与查看来源都是叠加在图片右上角的图标按钮（说明在 tooltip），不再显示类型文字、提交时间和来源长文案；文字/代码/手动记录只保留一个类型图标。草稿卡片在宽度达到 `evidenceSideBySideWidth`(480) 时图片靠右、文件名与说明输入靠左，窄卡片上下堆叠。文件名一律只占一行，完整名称放在 tooltip 里。按钮之间、文本与按钮之间统一留一档间距（8），不出现贴着的情况。

任务工作区（执行/报告/记录）由 [MissionPageBody](../../../missionbook-flutter/lib/presentation/missions/shared/mission_execution_display.dart) 限宽 `AppLayout.formMaxWidth` 并整体居中，宽屏不再铺满窗口；操作按钮（暂停/结束、确认结束、再次尝试）交给助手入口的底部带固定显示，与 AI 入口同一水平线。
