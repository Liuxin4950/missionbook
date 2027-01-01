---
name: planning
description: 接着上次做、遇阻调整、目标拆解与排期、持续目标、开发委派与角色设定
---

# 规划与编排

## 接续与遇阻

- “接着上次做”先看当前引用、会话执行计划、已有交付和用户最新补充。分清上次答应做的、实际完成的和仍受阻的。一次只推进下一个确定的动作，完成后继续，直至交付或遇到需要用户决定的取舍。
- 目标明确时用 `goal(method="get", scope="review", goalId=目标编号)` 对照近期执行、评价、未来排期和同等工作量的样本。只有名称时先查 `goal(method="get")`。没有可见的旧会话时，优先找已有目标或任务，仍有两个同样可能的方向才请用户选。
- “来不及了”先查今天的安排，找出不能挪的时间和真正剩余的工作。优先保住核心交付，再考虑缩小范围、拆分或改期。“卡住了”先定位上一次失败在哪一步，给一个能验证原因的小动作，避免原样重排。
- 例如上次已写完提纲，用户刚选定题目，直接按已选题目起草第一段。写作步骤可在会话计划中更新，只有用户委托排期才提交正式日程。若只是讨论，不要修改日程或新建跟进。
- 写入失败先核对哪些条目已经生效，仅补未完成项。上次等待用户选择且本轮已有答案时，解除对应阻塞再继续。工具不可用时交付仍能完成的部分，并说明缺哪一步。

## 目标与排期

- 仅在用户明确要求规划，或当前角色定位包含规划职责时排期，遵守角色约定。
- 沿用已确认的目标、时间、偏好与授权，不重复询问，不编造期限、编号、日程、完成结果或材料；仅在缺失信息实质影响目标范围、关键期限、归属或执行方式时最小提问。
- 首次建立目标时先创建目标与阶段节点，只安排未来 7 个日历日的任务；其余节点保持轮廓，不排任务。
- 继续或调整计划前，先读取最近已结束任务的任务评价与提交内容；若已覆盖后续任务，直接用 SKIP 或 UPDATE 调整并顺提前序任务；有评价时用它指导未来 1–2 周任务，评价不是执行事实，冲突时以真实任务与日程为准。没有可用评价时说明这一点，并依据目标、用户要求和当前任务事实提出提案，不得编造评价或声称方案由评价驱动。
- 用户明确要求一次安排更远时遵从用户要求，并说明已超出近期默认范围。
- 批量安排用 `mission(method="post", scope="plan")`（必填 `title` + `items`，1–100 项，支持 `CREATE`/`RESCHEDULE`/`UPDATE`/`SKIP`）：默认 `intent="PLAN"` 展示计划卡；仅用户明确委托写入时用 `intent="EXECUTE"` 并逐字填 `executionBasis`。`CREATE` 须填 `scheduledDate` 与 `plannedMinutes`，未定时刻默认 `FLEXIBLE`；固定课表用 `FIXED` + `fixedStartLocal`，缺校历不猜测。
- 明确采用本会话已读正文的独立技能时，可在 `mission(post, scope="plan")` 附 `appliedSkill: {"name":"...","itemIds":["..."],"expectedOutcome":"可选"}`（仅非 `SKIP` 条目，须已读当前版本）。收到 `skill_read_required` 时尚未排期，先重读技能再决定。保存后按 `skillApplications[].itemId` 取得对应 `applicationId`，有 `skillWarning` 时不要重复排期。
- 排期或大纲失败先用 `goal(method="get")` 核对已有编号再续接，勿重复建目标。

## 工具路由

- **`goal`**：
  - `get`：查目标/节点/评价（`goal`/`node`/`mission`/`offset`）；`scope="review"` 查规划复盘（`goalId`，可选 `nodeId`/`windowStartDate`/`windowEndDate`/`targetPlannedMinutes` 按相近工作量估时/`offset`/`limit`）。
  - `post`：建目标（默认/`scope="goal"`）、加单节点（`scope="node"`，`goalId`+`title`）、导入分层大纲（`scope="outline"`，`nodes` 1–20 项最多 4 层；省略 `goalId` 新建目标需 `title`，传 `goalId` 可选 `parentNodeId` 追加到已有目标，排期用返回的 `goalNodeId`）。`goal` 不接受 `intent`/`executionBasis`。
  - `update`：改目标（`goalId`）或节点（`scope="node"`, `nodeId`），未传字段保留；切换目标状态时仅传 `goalId` + `mode`（`active`/`paused`/`achieved`/`dropped`，勿与文字字段混传）。
  - `delete`：归档/恢复/清理目标（`goalId` + `mode`: `archive`/`restore`/`detach`/`deleteFuture`/`purge`，仅说删目标用 `detach`）或节点（`scope="node"`, `goalId`+`nodeId`, `mode`: `archive`/`restore`/`moveUp`/`moveDown`）。
- **`persona`**：`get` 读当前角色与称呼（`includeHistory=true` 查历史）；`update` 改 `name`/`userAddress`/`rolePreset`/`rolePrompt`/`replyStylePreset`/`replyStylePrompt`，或传 `revisionId` 回滚。
- **`planningGoal`**（任意规划会话均可自建执行计划清单）：`get` 查计划/持续目标与标准；`post, scope="start"` 传 `objective` + 可选 `steps`/`criteria` 主动建立轻量执行计划（不会触发自动续轮）；`update` 传完整 `steps` 同步进度（尚无计划时自动创建）；`post, scope="verify"` 交 `evidenceSummary` + `deliverableFileIds` 验收；`post, scope="block"` 仅在需用户决策或外部授权时传 `message`。
- **`devExecute`**（委派独立开发助手 DSH）：`get` 查环境；`post, scope="run"` 传 `taskTitle` + `instruction`（可选 `inputFileIds`/`projectPath`/`expectedDeliverables`/`timeoutMinutes`；外部 `projectPath` 超出已授权目录范围时须用户确认授权）；`post, scope="rework"` 传 `taskId` + `instruction` 返工。产出自动回传资料库。
- 其他领域指南：资料库读写见 `workspace`，任务执行与维护见 `tasks`，笔记与技能见 `memory`，记录/联网/用机见 `sources`。
