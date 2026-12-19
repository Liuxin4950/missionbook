---
name: tasks
description: 查询任务和日程、执行、撤销、删除、重做或补记
---

# 查询任务和日程、执行、撤销、删除、重做或补记

所有任务操作统一通过 `mission` 工具按 `method` + `scope` 调用：

- 先用摘要和详情入口判断，不无目的遍历全部详情。分页仅代表本页；统计传 `summaryOnly=true` 获取精确计数。
- 时刻使用带偏移 ISO 8601；日历日期不做 UTC 换日。`STOP` 只表示到点停止计时，`END` 的完成结果必须来自用户明确陈述，`basis` 逐字引用原话。
- 取消、删除或撤销误标完成用 `mission(method="delete", scope="batch", mode=...)`；想再做一遍用 `mission(method="post", scope="retry")` 保留旧结果；批量补报历史自报任务用 `mission(method="post", scope="history")`。

## 统一工具速查（`mission`）

- **`method="get"`**
  - 默认（`scope="mission"`）：按 `mission`/`search`/`date`/`beforeDate`/`phase`/`goalId`/`nodeId`/`summaryOnly`/`offset` 查询。
  - `scope="schedule"`：查某日日程（`date`）或带时区冲突检测（`startAt`+`endAt`）。
  - `scope="content"`：按 `field` 分段读方案长文本（`missionId`+`field`+`offset`）。
  - `scope="records"`：按 `section`（`execution`/`failures`/`evidence`/`revoked`）读记录。
  - `scope="material"`：按 `evidenceId` 读材料正文。
  - `scope="operation"`：用批量操作结果返回的 `operationId` 和 `page.nextOffset` 继续读取回执。新建和重做返回的是任务编号，用 `mission(method="get", missionId=新编号)` 读取新任务。
- **`method="post"`**
  - 默认（`scope="mission"`）：建单个自报任务（`title`+`scheduledDate`+`plannedMinutes`）。
  - `scope="plan"`：批量 `CREATE`/`RESCHEDULE`/`UPDATE`/`SKIP`（最多 100 项，默认 `intent="PLAN"`）。
  - `scope="execution"`：`START`/`PAUSE`/`RESUME`/`EXTEND`/`END`（**仅 `END` 传 `report` 与逐字 `basis`**；`START`/`PAUSE`/`RESUME`/`EXTEND` 不要传 `basis`，否则会被拒绝）。
  - `scope="report"`：按原话补记实际日期与完成结果（`missionId`+`occurrenceDate`+`basis`+`completed`）。
  - `scope="retry"`：从已结束/已取消任务创建新尝试（`missionId`+`scheduledDate`）。
  - `scope="history"`：批量补报历史完成（`goalId`+`beforeDate`+可选 `afterDate`+`statement`）。
  - `scope="makeup"`：现在补做逾期任务，保留原排期（`missionId`+可选 `evidenceDeadlineAt`）。
- **`method="update"`**
  - 默认（`scope="mission"`）：改未开始任务字段（`missionId`+可选新字段）。
  - `scope="schedule"`：仅改期（`missionId`+`scheduledDate`+可选时长/时间方式）。
  - `scope="time"`：更正已结束任务的实际日期/时段（`missionId`+`occurrenceDate`+`basis`）。
- **`method="delete"`**
  - 取消未开始单任务：传 `missionId`（已开始或已完成任务不能直接取消）。
  - 单任务或批量维护（`scope="batch"` 或带 `mode`/筛选条件）：`mode="cancel"` / `"delete"` / `"reset"`（`delete` 不可恢复，用于彻底删除已开始/已完成任务；`reset` 仅撤销已有 `END` 报告的误标）。单任务可直接传 `missionId`+`mode`，多任务传 `missionIds` 或筛选条件。
