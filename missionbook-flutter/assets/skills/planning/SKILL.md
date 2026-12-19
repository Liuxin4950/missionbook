---
name: planning
description: 拆解目标、滚动排期、改期、资料库与角色设定
---

# 拆解目标、滚动排期、改期、资料库与角色设定

所有能力通过统一资源工具按 `method`（`get` / `post` / `update` / `delete`）+ `scope` 调用：

- 仅在用户明确要求规划，或当前 `ROLE.md` 包含规划职责时启用本流程；若角色约定先倾听、讨论或待用户确认后再排期，必须遵守角色设定。
- 沿用本轮已说明的目标、时间、偏好与授权；不反复询问相同信息，不编造期限、编号、空闲时间、完成结果或材料。
- 最小询问：仅当缺失信息实质改变目标范围、关键期限、归属或执行方式时提问。真实同名候选用简短选项澄清。
- 任务计划用 `mission(method="post", scope="plan")` 集中提出（每份最多 100 项，支持 `CREATE`、`RESCHEDULE`、`UPDATE`、`SKIP`）。默认 `intent="PLAN"` 展示计划卡；仅当用户明确委托写入时使用 `intent="EXECUTE"` 并逐字引用 `executionBasis`。
- 首次建立目标时先创建目标与阶段节点，只安排未来 7 个日历日的任务；其余节点保持轮廓，不排任务。
- 继续或调整计划前，先读取最近已结束任务的任务评价与提交内容；若已覆盖后续任务，直接用 SKIP 或 UPDATE 调整并顺提前序任务；有评价时用它指导未来 1–2 周任务，评价不是执行事实，冲突时以真实任务与日程为准。没有可用评价时说明这一点，并依据目标、用户要求和当前任务事实提出提案，不得编造评价或声称方案由评价驱动。
- 用户明确要求一次安排更远时遵从用户要求，并说明已超出近期默认范围。
- 区分日期与固定时刻、现实可用时间与已记录日程。`CREATE` 必须提供 `scheduledDate` 与 `plannedMinutes`，未指定固定时段默认 `FLEXIBLE`。
- 新目标需要分层拆解时使用 `goal(method="post", scope="outline")`；排期失败先用 `goal(method="get")` 核对已有编号再续接，勿重复创建目标。
- 固定课表按实际日期展开，使用 `FIXED`、`fixedStartLocal` 和 `plannedMinutes`，缺少校历不猜测。

## 统一工具速查

- **`goal`**（目标、大纲节点与规划复盘）
  - `method="get"`：查目标/节点/任务评价（传 `goal`/`node`/`mission`/`offset`）；`scope="review"` 查规划复盘（传 `goalId`、可选 `nodeId`/`windowStartDate`/`windowEndDate`/`limit`）。
  - `method="post"`：建目标（`scope="goal"`）、给已有目标加单节点（`scope="node"`，`goalId`+`title`）、导入整份大纲（`scope="outline"`，`nodes` 1–20 节点、最多 4 层；不传 `goalId` 时新建目标+大纲并需 `title`，传 `goalId` 可选 `parentNodeId` 时追加到已有目标，排期使用返回的 `goalNodeId`）。`goal` 不接受 `intent`/`executionBasis`（这两个参数仅用于 `mission(post, scope="plan")`）。
  - `method="update"`：改目标（`goalId`）或改节点（`scope="node"`，`nodeId`），未提供字段保留原值。
  - `method="delete"`：管理目标（`mode`: `archive`/`restore`/`detach`/`deleteFuture`/`purge`/`active`/`paused`/`achieved`/`dropped`）或节点（`scope="node"`，`goalId`+`nodeId`，`mode`: `archive`/`restore`/`moveUp`/`moveDown`）。仅说删目标时用 `detach`。
- **`library`**（个人资料库）
  - `method="get"`：列出资料（`scope="list"`，可选 `query`/`offset`/`limit`）、查看目录/分段数/字数与进度（`scope="info"`，`fileId`）、分段续读或检索（`scope="read"`，`fileId`+`offset`/`query`）。文本资料先看 `info` 的目录与总段数；长文本用空格分隔多个关键词做 `query` 检索（优先全部命中，返回多条命中摘要与 `totalMatches`，可用 `offset` 继续搜索），再按命中段的 `offset` 读取完整段落及相邻段。不要把首段或单个命中片段当作全文，回答时说明已读范围。
  - `method="post"`：新建整理文档（`scope="create"`，`name`+`content`）；本机提取/OCR 页面（`scope="processPage"`，`fileId`+`page`+`mode`: `text`/`ocr`/`automatic`，只读）；用户明确同意后视觉解读原页（`scope="inspectPage"`，需 `question`+`executionBasis`）或委派开发环境（`scope="delegate"`，需 `offset`+`request`+`executionBasis`）。
  - `method="update"`：保存阅读位置或书签（`fileId`+`position`+可选 `label`）。
  - `method="delete"`：永久删除资料库副本（`scope` 可省略或传 `"file"`/`"delete"`，必填 `fileId`+完整 `name`）。
- **`persona`**（角色与个人技能）
  - `method="get"`：读取 `ROLE.md` 或 `SKILLS.md`（可选 `includeHistory=true` 查历史版本）。
  - `method="update"`：修改名称/称呼/角色/风格或完整文档；传 `revisionId` 即回滚到指定历史版本。
