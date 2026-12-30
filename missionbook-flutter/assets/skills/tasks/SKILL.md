---
name: tasks
description: 查询任务与日程、执行计时、补记、重做与批量维护
---

# 任务与日程（`mission`）

- 先查摘要或索引，不盲目拉全部详情；`mission(get)` 分页只用 `offset`（无 `limit`），精确计数传 `summaryOnly=true`。
- 时刻用带偏移 ISO 8601，日历日期不做 UTC 换日。`STOP` 仅表示计时停止；`END` 的完成结果须来自用户明确陈述，`basis` 逐字引用原话。

## 工具路由

- **`get`**：
  - 默认（`scope="mission"`）：按 `mission`/`missionId`/`search`/`date`/`beforeDate`/`phase`/`goalId`/`nodeId`/`summaryOnly`/`offset` 查询。
  - `scope="schedule"`：查某日日程（`date`）或时段冲突（`startAt`+`endAt`）。
  - `scope="content"`：分段读长字段（`missionId`+`field`+`offset`）。
  - `scope="records"`：按 `section`（`execution`/`failures`/`evidence`/`revoked`）读记录。
  - `scope="material"`：按 `evidenceId` 读材料正文。
  - `scope="operation"`：按批量操作返回的 `operationId` 与 `offset` 翻页查回执；新建或重做返回的 `missionId` 用默认 `mission(get, missionId=...)` 读取。
- **`post`**：
  - 默认（`scope="mission"`）：建单个自报任务（`title`+`scheduledDate`+`plannedMinutes`）。
  - `scope="plan"`：批量 `CREATE`/`RESCHEDULE`/`UPDATE`/`SKIP`（详见 `planning`）。
  - `scope="execution"`：`START`/`PAUSE`/`RESUME`/`EXTEND`/`END`（**仅 `END` 传 `report` 与逐字 `basis`**，其余动作勿传 `basis`）。
  - `scope="report"`：补记实际日期与完成结果（`missionId`+`occurrenceDate`+逐字 `basis`+`completed` 布尔值或 `report="COMPLETED"|"NOT_COMPLETED"`）。
  - `scope="retry"`：基于已结束/取消任务新建再试（`missionId`+`scheduledDate`，保留旧结果）。
  - `scope="history"`：批量补报历史自报完成（`goalId`+`beforeDate`+可选 `afterDate`+逐字 `statement`）。
  - `scope="makeup"`：立即补做逾期任务并保留原排期（`missionId`+可选 `evidenceDeadlineAt`）。
- **`update`**：
  - 默认（`scope="mission"`）：改未开始任务字段（`missionId`）。
  - `scope="schedule"`：仅改期（`missionId`+`scheduledDate`+可选时长/时间方式）。
  - `scope="time"`：更正已结束任务的实际日期/时段（`missionId`+`occurrenceDate`+逐字 `basis`）。
- **`delete`**：
  - 仅传 `missionId`：取消未开始单任务（已开始/已完成不可直接取消）。
  - 传 `mode`（或 `scope="batch"`）：`mode="cancel"` / `"delete"`（不可恢复，用于删已开始/已完成任务） / `"reset"`（仅撤销误标 `END` 报告）；单任务可传 `missionId`+`mode`，多任务传 `missionIds` 或筛选条件（`goalId`/`beforeDate`/`phase`/`all`）。
